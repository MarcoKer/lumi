import AppIntents
import UIKit
import WidgetKit

/// Ein Wunsch, so wie er im Satz steht: „dimmen“, „an und wärmer“.
struct SpokenWish: Hashable {
    var words: String
    var actions: [LightAction]

    init(_ words: String, _ actions: LightAction...) {
        self.words = words
        self.actions = actions
    }

    init(_ action: LightAction) {
        words = action == .dim ? "dimmen" : action == .brightness(100) ? "ganz hell" : action == .brightness(10) ? "ganz dunkel"
            : action == .preset(.daily) ? "normal" : action.title
        actions = [action]
    }

    /// Das Wichtigste zuerst. Siri kennt nur, was hier steht, Synonyme übersieht es oft.
    static let basics = [LightAction.on, .off, .dim, .brighter, .dimmer, .warmer, .cooler].map(SpokenWish.init)

    static let verbs = [
        SpokenWish("anmachen", .on), SpokenWish("einschalten", .on), SpokenWish("ausmachen", .off), SpokenWish("ausschalten", .off),
        SpokenWish("heller machen", .brighter), SpokenWish("dunkler machen", .dimmer),
    ]

    /// Verkettet: „Mach das Licht im Wohnzimmer an und wärmer“.
    static let chains = [
        SpokenWish("an und wärmer", .on, .warmer), SpokenWish("an und warm", .on, .warmWhite), SpokenWish("an und dimmen", .on, .dim),
        SpokenWish("an und dunkler", .on, .dimmer), SpokenWish("an und heller", .on, .brighter), SpokenWish("an und kälter", .on, .cooler),
        SpokenWish("an und gemütlich", .on, .preset(.cozy)),
        SpokenWish("wärmer und dunkler", .warmer, .dimmer), SpokenWish("wärmer und heller", .warmer, .brighter),
        SpokenWish("dunkler und wärmer", .dimmer, .warmer), SpokenWish("kälter und heller", .cooler, .brighter),
    ]
    static let colorChains = NamedColor.allCases.map { SpokenWish("an und \($0.title)", .on, .color($0)) }

    /// Stimmungen und einfache Farben, die sagt man oft auch ohne Raum: „Licht rot“.
    static let looks = PresetScene.allCases.map { SpokenWish(.preset($0)) } + NamedColor.allCases.map { SpokenWish(.color($0)) }

    static let others = LightAction.spoken.filter { action in !(basics + looks).contains { $0.actions == [action] } }.map(SpokenWish.init)

    /// „Auf 30 Prozent“, „um 5 Prozent höher“. Andere Zahlen versteht „Frag Lumi“.
    static let levels = stride(from: 10, through: 100, by: 10).map { SpokenWish("auf \($0) Prozent", .brightness($0)) }
        + [5, 10, 20, 30].flatMap { amount in
            [("höher", amount), ("niedriger", -amount), ("heller", amount), ("dunkler", -amount)].map { word, change in
                SpokenWish("um \(amount) Prozent \(word)", .change(change))
            }
        }

    static let power = [SpokenWish("an", .on), SpokenWish("aus", .off), SpokenWish("ein", .on)]
}

/// Siri erlaubt pro Satz nur eine Variable. Deshalb ist „im Wohnzimmer rot“ ein einziger Wert aus Raum und Wunsch.
struct LightCommandEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Lichtbefehl"
    static let defaultQuery = LightCommandQuery()

    /// Ziel, Aktionen und Wortlaut, getrennt durch „|“.
    let id: String
    let title: String
    let commands: [CommandParser.Result]

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: nil, image: .init(systemName: "lightbulb.fill"))
    }

    /// - Parameter place: „im Wohnzimmer“, „Stehlampe“ oder nichts für den Standardraum.
    init(target: LightTarget, place: String?, wish: SpokenWish) {
        id = "\(target.id)|\(wish.actions.map(\.id).joined(separator: "+"))|\(wish.words)|\(place ?? "")"
        title = [place, wish.words].compactMap { $0 }.joined(separator: " ")
        commands = wish.actions.map { .init(target: target, action: $0) }
    }

    init(_ scene: CustomScene) {
        var wish = SpokenWish(.custom(scene.id))
        wish.words = scene.name
        self.init(target: .all, place: nil, wish: wish)
    }

    /// Versteht auch Kennungen aus älteren Versionen, die nur Ziel und eine Aktion enthielten.
    init?(id: String, config: HomeConfig) {
        let parts = id.components(separatedBy: "|")
        guard parts.count >= 2, let target = LightTarget(id: parts[0]) else { return nil }
        let actions = parts[1].split(separator: "+").compactMap { LightAction(id: String($0)) }
        guard let first = actions.first else { return nil }
        let place: String?
        switch target {
        case .automatic: place = nil
        case .all:
            if case .custom(let sceneID) = first {
                guard let scene = config.scenes.first(where: { $0.id == sceneID }) else { return nil }
                self.init(scene)
                return
            }
            place = "alles"
        case .room(let roomID):
            guard let room = config.room(roomID) else { return nil }
            place = room.spokenPlace
        case .lamp(let lampID):
            guard let lamp = config.lamp(lampID) else { return nil }
            place = lamp.name
        }
        var wish = SpokenWish(first)
        wish.actions = actions
        if parts.count >= 3 { wish.words = parts[2] } else if actions.count > 1 { wish.words = actions.map(\.title).joined(separator: " und ") }
        self.init(target: target, place: parts.count >= 4 ? (parts[3].isEmpty ? nil : parts[3]) : place, wish: wish)
    }

    /// iOS lernt höchstens 1000 Sätze pro App. Bei drei Satzmustern bleibt so genug Luft für die übrigen Befehle.
    static let limit = 232

    /// Das Wichtigste zuerst, damit bei vielen Räumen nur seltene Befehle wegfallen. Die versteht „Frag Lumi“ trotzdem.
    /// Jeder Raum kostet gut 50 Plätze, ab drei Räumen wird es eng.
    static func all(in config: HomeConfig) -> [LightCommandEntity] {
        func everywhere(_ wishes: [SpokenWish]) -> [LightCommandEntity] {
            wishes.map { LightCommandEntity(target: .automatic, place: nil, wish: $0) }
        }
        func rooms(_ wishes: [SpokenWish]) -> [LightCommandEntity] {
            wishes.flatMap { wish in config.rooms.map { LightCommandEntity(target: .room($0.id), place: $0.spokenPlace, wish: wish) } }
        }
        let roomNames = Set(config.rooms.map(\.name))
        let power = Array(SpokenWish.basics.prefix(2))

        var result = everywhere(SpokenWish.basics) + rooms(SpokenWish.basics)
        result += power.flatMap { wish in ["alles", "überall"].map { LightCommandEntity(target: .all, place: $0, wish: wish) } }
        result += config.scenes.map(LightCommandEntity.init)
        // Die einzige Lampe im Raum schaltet man über den Raum.
        for lamp in config.lamps where !roomNames.contains(lamp.name) && (lamp.roomID == nil || config.lamps(in: lamp.roomID).count > 1) {
            result += power.map { .init(target: .lamp(lamp.id), place: lamp.name, wish: $0) }
        }
        // „Lumi Wohnzimmer dimmen“, ganz ohne „im“.
        for wish in SpokenWish.basics.prefix(3) { result += config.rooms.map { .init(target: .room($0.id), place: $0.name, wish: wish) } }
        result += rooms(SpokenWish.verbs) + everywhere(SpokenWish.verbs)
        result += rooms(SpokenWish.looks) + everywhere(SpokenWish.looks)
        result += rooms(SpokenWish.chains) + rooms(SpokenWish.others) + rooms(SpokenWish.colorChains)
        result += everywhere(SpokenWish.chains) + everywhere(SpokenWish.others) + everywhere(SpokenWish.colorChains)
        return Array(result.prefix(limit))
    }
}

/// Eigener Typ neben `LightCommandEntity`: So lernt iOS diese Sätze nur mit den Mustern, zu denen sie passen, und das spart Plätze.
struct LevelCommandEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Helligkeit"
    static let defaultQuery = LevelCommandQuery()
    static let limit = 104

    let command: LightCommandEntity
    var id: String { command.id }
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(command.title)", image: .init(systemName: "sun.max.fill")) }

    static func all(in config: HomeConfig) -> [LevelCommandEntity] {
        let commands = SpokenWish.levels.flatMap { wish in
            config.rooms.map { LightCommandEntity(target: .room($0.id), place: $0.spokenPlace, wish: wish) } + [.init(target: .automatic, place: nil, wish: wish)]
        }
        return commands.prefix(limit).map(LevelCommandEntity.init)
    }
}

struct LevelCommandQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [LevelCommandEntity] {
        try await LightCommandQuery().entities(for: identifiers).map(LevelCommandEntity.init)
    }

    func suggestedEntities() async throws -> [LevelCommandEntity] {
        let levels = LevelCommandEntity.all(in: HomeStore.shared.loadConfig())
        GoveeLog.note("Siri lernt Helligkeiten: \(levels.count)")
        return levels
    }

    /// Auch Werte, die nicht in der Liste stehen, etwa „im Wohnzimmer um 7 Prozent höher“.
    func entities(matching string: String) async throws -> [LevelCommandEntity] {
        try await LightCommandQuery().entities(matching: string).map(LevelCommandEntity.init)
    }
}

/// „Schalte das Licht im Wohnzimmer aus“: Dieses Muster passt nur zu an und aus.
struct PowerCommandEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "An oder aus"
    static let defaultQuery = PowerCommandQuery()
    static let limit = 36

    let command: LightCommandEntity
    var id: String { command.id }
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(command.title)", image: .init(systemName: "power")) }

    static func all(in config: HomeConfig) -> [PowerCommandEntity] {
        let commands = SpokenWish.power.flatMap { wish in
            [.init(target: .automatic, place: nil, wish: wish), .init(target: .all, place: "überall", wish: wish)]
                + config.rooms.map { LightCommandEntity(target: .room($0.id), place: $0.spokenPlace, wish: wish) }
        }
        return commands.prefix(limit).map(PowerCommandEntity.init)
    }
}

struct PowerCommandQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [PowerCommandEntity] {
        try await LightCommandQuery().entities(for: identifiers).map(PowerCommandEntity.init)
    }

    func suggestedEntities() async throws -> [PowerCommandEntity] { PowerCommandEntity.all(in: HomeStore.shared.loadConfig()) }

    func entities(matching string: String) async throws -> [PowerCommandEntity] {
        try await LightCommandQuery().entities(matching: string).map(PowerCommandEntity.init)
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
        if case .commands(let hits) = CommandParser(config: config).understand(string), let first = hits.first,
           hits.allSatisfy({ $0.target == first.target && $0.delayMinutes == nil }),
           let entity = LightCommandEntity(id: "\(first.target.id)|\(hits.map(\.action.id).joined(separator: "+"))", config: config) {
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

    init() {}
    init(_ action: LightAction) { command = LightCommandEntity(target: .automatic, place: nil, wish: SpokenWish(action)) }

    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: "\(try await SiriRunner.run(command))") }
}

/// „Mach das Licht im Wohnzimmer auf 30 Prozent“, „… um 5 Prozent höher“
struct SetLevelIntent: AppIntent {
    static let title: LocalizedStringResource = "Helligkeit einstellen"
    static let description = IntentDescription("Stellt die Helligkeit auf einen Wert oder ändert sie um ein paar Prozent.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Helligkeit", requestValueDialog: "Wie hell soll es sein?")
    var level: LevelCommandEntity

    static var parameterSummary: some ParameterSummary { Summary("Licht: \(\.$level)") }

    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: "\(try await SiriRunner.run(level.command))") }
}

/// „Schalte das Licht im Wohnzimmer aus“
struct SwitchLightIntent: AppIntent {
    static let title: LocalizedStringResource = "Licht schalten"
    static let description = IntentDescription("Schaltet das Licht in einem Raum oder überall an oder aus.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Befehl", requestValueDialog: "An oder aus?")
    var power: PowerCommandEntity

    static var parameterSummary: some ParameterSummary { Summary("Licht: \(\.$power)") }

    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: "\(try await SiriRunner.run(power.command))") }
}

/// Ein Raum, wie Siri ihn hört. Getrennt vom Widget: Dort darf der erste Raum als Standard einspringen,
/// hier hätte Siri damit bei einem Raum, den es noch nicht kennt, still im falschen Zimmer geschaltet.
struct SpokenRoomEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Raum"
    static let defaultQuery = SpokenRoomQuery()

    /// ID eines `LightTarget`.
    let id: String
    let name: String
    let symbol: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", image: .init(systemName: symbol)) }

    init(_ room: RoomEntity) {
        id = room.id
        name = room.name
        symbol = room.symbol
    }

    static func available(in config: HomeConfig) -> [SpokenRoomEntity] { RoomEntity.available(in: config).map(SpokenRoomEntity.init) }

    /// Der Raum in einer Antwort wie „Büro“, „im Büro“ oder „das Bürolicht“.
    static func matching(_ text: String, in config: HomeConfig) -> [SpokenRoomEntity] {
        guard case .commands(let hits) = CommandParser(config: config).understand("\(text) an") else { return [] }
        let ids = Set(hits.map(\.target.id))
        return available(in: config).filter { ids.contains($0.id) }
    }
}

/// Bewusst ohne `defaultResult`: Ohne sicheren Treffer soll Siri nachfragen.
struct SpokenRoomQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SpokenRoomEntity] {
        SpokenRoomEntity.available(in: HomeStore.shared.loadConfig()).filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [SpokenRoomEntity] {
        let rooms = SpokenRoomEntity.available(in: HomeStore.shared.loadConfig())
        GoveeLog.note("Siri lernt Räume: " + rooms.map(\.name).joined(separator: ", "))
        return rooms
    }

    func entities(matching string: String) async throws -> [SpokenRoomEntity] {
        let hits = SpokenRoomEntity.matching(string, in: HomeStore.shared.loadConfig())
        GoveeLog.note("Siri sucht Raum „\(string)“: \(hits.isEmpty ? "nichts" : hits.map(\.name).joined(separator: ", "))")
        return hits
    }
}

/// „Dimm das Licht im Wohnzimmer“, hier steht der Befehl vor dem Raum.
struct DimRoomIntent: AppIntent {
    static let title: LocalizedStringResource = "Raum dimmen"
    static let description = IntentDescription("Macht das Licht in einem Raum deutlich dunkler.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Raum", requestValueDialog: "In welchem Raum?")
    var room: SpokenRoomEntity

    static var parameterSummary: some ParameterSummary { Summary("\(\.$room) dimmen") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let target = LightTarget(id: room.id) else { throw LightError.nothingFound }
        GoveeLog.note("Siri: „\(room.name) dimmen“")
        return .result(dialog: "\(try await SiriRunner.run(.init(target: target, action: .dim)))")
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
        guard let answer = try await SiriRunner.answer(sentence) else {
            throw $sentence.needsValueError("Das habe ich nicht verstanden. Sag es bitte noch mal anders.")
        }
        return .result(dialog: "\(answer)")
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

enum SiriRunner {
    /// Versteht einen frei gesprochenen Satz und führt ihn aus.
    /// - Returns: Antwort für Siri, `nil` wenn der Satz nichts mit Licht zu tun hat.
    static func answer(_ sentence: String) async throws -> String? {
        try await finishing { try await understandAndRun(sentence) }
    }

    /// Läuft zu Ende, auch wenn Siri vorher geschlossen wird. Sonst bliebe ein Teil der Lampen an.
    private static func finishing<Value: Sendable>(_ work: @Sendable () async throws -> Value) async throws -> Value {
        let id = await MainActor.run { UIApplication.shared.beginBackgroundTask() }
        defer {
            GoveeLog.flush()
            Task { @MainActor in UIApplication.shared.endBackgroundTask(id) }
        }
        return try await work()
    }

    private static func understandAndRun(_ sentence: String) async throws -> String? {
        let config = HomeStore.shared.loadConfig()
        var meaning = CommandParser(config: config).understand(sentence)
        if meaning == nil { meaning = await WishInterpreter.interpret(sentence, config: config).map(CommandParser.Meaning.commands) }
        GoveeLog.note("Siri frei: „\(sentence)“ → \(meaning.map { "\($0)" } ?? "nicht verstanden")")
        switch meaning {
        case nil: return nil
        case .status(let target): return try await LightController.current().status(of: target)
        case .commands(let commands):
            return try await execute(commands)
        }
    }

    static func run(_ command: LightCommandEntity) async throws -> String {
        guard !command.commands.isEmpty else { throw LightError.nothingFound }
        GoveeLog.note("Siri: „\(command.title)“")
        return try await run(command.commands)
    }

    static func run(_ commands: [CommandParser.Result]) async throws -> String {
        try await finishing { try await execute(commands) }
    }

    private static func execute(_ commands: [CommandParser.Result]) async throws -> String {
        let commands = CommandParser.settled(commands)
        var answers: [String] = []
        for command in commands { answers.append(try await execute(command)) }
        // Mehrere Wünsche für denselben Raum oder viele Räume nicht einzeln vorlesen.
        let isOnePlace = Set(commands.map(\.target)).count == 1
        return answers.count > 3 || (answers.count > 1 && isOnePlace) ? "Erledigt." : answers.joined(separator: " ")
    }

    static func run(_ command: CommandParser.Result) async throws -> String {
        try await finishing { try await execute(command) }
    }

    private static func execute(_ command: CommandParser.Result) async throws -> String {
        defer { WidgetCenter.shared.reloadAllTimelines() }
        do {
            if let minutes = command.delayMinutes {
                guard command.action == .off else { return "Einen Timer gibt es nur fürs Ausschalten." }
                let config = HomeStore.shared.loadConfig()
                let bulbs = config.lamps(for: command.target).flatMap(config.bulbs)
                _ = try? await LightController.current().refreshStates(of: bulbs)
                try await SleepScheduler.start(after: Double(minutes) * 60, target: command.target, isForeground: await Fades.isAppOpen())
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
            // „Licht“ gilt als zweiter Name der App (INAlternativeAppNames), deshalb klingen die Sätze ganz normal:
            // „Mach das Licht im Wohnzimmer an und wärmer“, „Licht im Wohnzimmer dimmen“, „Licht aus“.
            phrases: [
                "\(.applicationName) \(\.$command)",
                "Mach \(.applicationName) \(\.$command)",
                "Mach das \(.applicationName) \(\.$command)",
            ],
            shortTitle: "Licht steuern",
            systemImageName: "lightbulb.fill"
        )
        AppShortcut(
            intent: SetLevelIntent(),
            phrases: ["Mach das \(.applicationName) \(\.$level)", "\(.applicationName) \(\.$level)"],
            shortTitle: "Helligkeit",
            systemImageName: "sun.max.fill"
        )
        AppShortcut(
            intent: SwitchLightIntent(),
            phrases: ["Schalte das \(.applicationName) \(\.$power)"],
            shortTitle: "An und aus",
            systemImageName: "power"
        )
        AppShortcut(
            intent: DimRoomIntent(),
            phrases: [
                "Dimm das \(.applicationName) im \(\.$room)",
                "Dimm das \(.applicationName) in der \(\.$room)",
                "Dimm \(\.$room) mit \(.applicationName)",
            ],
            shortTitle: "Raum dimmen",
            systemImageName: "light.min"
        )
        AppShortcut(
            intent: LightCommandIntent(.dim),
            phrases: ["Dimm das \(.applicationName)", "Dimm \(.applicationName)", "\(.applicationName) dimmen"],
            shortTitle: "Dimmen",
            systemImageName: "sun.min.fill"
        )
        AppShortcut(
            intent: FreeCommandIntent(),
            phrases: [
                "Frag \(.applicationName)",
                "Sag \(.applicationName) Bescheid",
                "Sprich mit \(.applicationName)",
                "Hey \(.applicationName)",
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
