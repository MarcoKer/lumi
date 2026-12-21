import AppIntents
import WidgetKit

/// Siri erlaubt pro Satz nur eine Variable. Deshalb ist „Wohnzimmer rot“ ein einziger Wert aus Raum und Aktion.
struct LightCommandEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Lichtbefehl"
    static let defaultQuery = LightCommandQuery()

    let id: String
    let title: String
    let synonyms: [String]

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: nil,
            image: .init(systemName: "lightbulb.fill"),
            synonyms: synonyms.map { "\($0)" }
        )
    }

    init(target: LightTarget, name: String?, action: LightAction) {
        id = "\(target.id)|\(action.id)"
        title = [name, action.title].compactMap { $0 }.joined(separator: " ")
        synonyms = action.spokenSynonyms.map { [name, $0].compactMap { $0 }.joined(separator: " ") }
    }

    init(_ scene: CustomScene) {
        id = "\(LightTarget.all.id)|\(LightAction.custom(scene.id).id)"
        title = scene.name
        synonyms = []
    }

    init?(id: String, config: HomeConfig) {
        let parts = id.split(separator: "|").map(String.init)
        guard parts.count == 2, let target = LightTarget(id: parts[0]), let action = LightAction(id: parts[1]) else {
            return nil
        }
        switch target {
        case .automatic: self.init(target: target, name: nil, action: action)
        case .all:
            if case .custom(let sceneID) = action {
                guard let scene = config.scenes.first(where: { $0.id == sceneID }) else { return nil }
                self.init(scene)
            } else {
                self.init(target: target, name: "alles", action: action)
            }
        case .room(let roomID):
            guard let room = config.room(roomID) else { return nil }
            self.init(target: target, name: room.name, action: action)
        case .lamp(let lampID):
            guard let lamp = config.lamp(lampID) else { return nil }
            self.init(target: target, name: lamp.name, action: action)
        }
    }

    var command: CommandParser.Result? {
        let parts = id.split(separator: "|").map(String.init)
        guard parts.count == 2, let target = LightTarget(id: parts[0]), let action = LightAction(id: parts[1]) else {
            return nil
        }
        return .init(target: target, action: action)
    }

    /// iOS lernt höchstens 1000 Sätze pro App. Bei drei Satzmustern bleibt so genug Luft.
    static let limit = 300

    static func all(in config: HomeConfig) -> [LightCommandEntity] {
        var result = LightAction.spoken.map { LightCommandEntity(target: .automatic, name: nil, action: $0) }
        result += [.on, .off].map { LightCommandEntity(target: .all, name: "alles", action: $0) }
        result += config.scenes.map(LightCommandEntity.init)
        for room in config.rooms {
            result += LightAction.spoken.map { .init(target: .room(room.id), name: room.name, action: $0) }
        }
        let roomNames = Set(config.rooms.map(\.name))
        for lamp in config.lamps where !roomNames.contains(lamp.name) {
            result += [.on, .off].map { .init(target: .lamp(lamp.id), name: lamp.name, action: $0) }
        }
        return Array(result.prefix(limit))
    }
}

struct LightCommandQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [LightCommandEntity] {
        let config = HomeStore.shared.loadConfig()
        return identifiers.compactMap { LightCommandEntity(id: $0, config: config) }
    }

    func suggestedEntities() async throws -> [LightCommandEntity] {
        LightCommandEntity.all(in: HomeStore.shared.loadConfig())
    }

    func entities(matching string: String) async throws -> [LightCommandEntity] {
        let config = HomeStore.shared.loadConfig()
        if let hit = CommandParser(config: config).parse(string),
           let entity = LightCommandEntity(id: "\(hit.target.id)|\(hit.action.id)", config: config) {
            return [entity]
        }
        return LightCommandEntity.all(in: config).filter { $0.title.localizedCaseInsensitiveContains(string) }
    }
}

/// „Lumi heller“, „Mach Lumi Wohnzimmer rot“
struct LightCommandIntent: AppIntent {
    static let title: LocalizedStringResource = "Licht steuern"
    static let description = IntentDescription("Schaltet Räume und Lampen, ändert Helligkeit, Weißton oder Farbe.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Befehl", requestValueDialog: "Was soll ich mit dem Licht machen?")
    var command: LightCommandEntity

    static var parameterSummary: some ParameterSummary { Summary("Licht: \(\.$command)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let command = command.command else { throw LightError.nothingFound }
        return .result(dialog: "\(try await SiriRunner.run(command))")
    }
}

/// „Frag Lumi“, danach ein frei gesprochener Satz.
struct FreeCommandIntent: AppIntent {
    static let title: LocalizedStringResource = "Licht frei ansagen"
    static let description = IntentDescription("Versteht Sätze wie „mach das Schlafzimmer auf 30 Prozent“.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Satz", requestValueDialog: "Was soll ich machen?")
    var sentence: String

    static var parameterSummary: some ParameterSummary { Summary("Licht: \(\.$sentence)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let parser = CommandParser(config: HomeStore.shared.loadConfig())
        guard let command = parser.parse(sentence) else {
            throw $sentence.needsValueError("Das habe ich nicht verstanden. Sag zum Beispiel „Wohnzimmer wärmer“.")
        }
        return .result(dialog: "\(try await SiriRunner.run(command))")
    }
}

/// „Gute Nacht Lumi“
struct GoodNightIntent: AppIntent {
    static let title: LocalizedStringResource = "Gute Nacht"
    static let description = IntentDescription("Schaltet alle Lampen aus.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let answer = try await SiriRunner.run(.init(target: .all, action: .off))
        return .result(dialog: answer == "Alle Lampen sind jetzt aus." ? "Gute Nacht, ihr zwei. Schlaft schön!" : "\(answer)")
    }
}

/// „Schick ein Herz mit Lumi“
struct HeartIntent: AppIntent {
    static let title: LocalizedStringResource = "Herz senden"
    static let description = IntentDescription("Lässt eine Lampe dreimal rosa pulsieren.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let config = HomeStore.shared.loadConfig()
            try await LightController.current().sendHeart(to: config.heartTarget)
            return .result(dialog: "Herz ist unterwegs.")
        } catch let error as LightError {
            return .result(dialog: "\(error.localizedDescription)")
        }
    }
}

private enum SiriRunner {
    static func run(_ command: CommandParser.Result) async throws -> String {
        defer { WidgetCenter.shared.reloadAllTimelines() }
        do {
            if let minutes = command.delayMinutes {
                guard command.action == .off else { return "Einen Timer gibt es nur fürs Ausschalten." }
                let config = HomeStore.shared.loadConfig()
                let bulbs = config.lamps(for: command.target).flatMap(config.bulbs)
                _ = try? await LightController.current().refreshStates(of: bulbs)
                try await SleepScheduler.start(after: Double(minutes) * 60, target: command.target)
                return "\(config.name(of: command.target)): Licht geht in \(minutes) Minuten aus."
            }
            return try await LightController.current().run(command.action, on: command.target)
        } catch let error as LightError {
            // Als Antwort statt als Fehler, sonst sagt Siri nur „Es gab ein Problem mit der App“.
            return error.localizedDescription
        }
    }
}

struct LumiShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .orange

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LightCommandIntent(),
            phrases: [
                "\(.applicationName) \(\.$command)",
                "Mach \(.applicationName) \(\.$command)",
                "Mach \(\.$command) mit \(.applicationName)",
            ],
            shortTitle: "Licht steuern",
            systemImageName: "lightbulb.fill"
        )
        AppShortcut(
            intent: FreeCommandIntent(),
            phrases: [
                "Frag \(.applicationName)",
                "Sag \(.applicationName) Bescheid",
                "Licht ansagen mit \(.applicationName)",
            ],
            shortTitle: "Frei ansagen",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: HeartIntent(),
            phrases: ["Schick ein Herz mit \(.applicationName)", "\(.applicationName) Herz", "Herz senden mit \(.applicationName)"],
            shortTitle: "Herz senden",
            systemImageName: "heart.fill"
        )
        AppShortcut(
            intent: GoodNightIntent(),
            phrases: ["Gute Nacht \(.applicationName)", "\(.applicationName) Gute Nacht"],
            shortTitle: "Gute Nacht",
            systemImageName: "moon.zzz.fill"
        )
    }
}
