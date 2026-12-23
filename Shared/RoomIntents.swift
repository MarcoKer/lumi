import AppIntents
import SwiftUI
import WidgetKit

/// Ein Raum oder „Alle Lampen“, auswählbar im Widget.
struct RoomEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Raum"
    static let defaultQuery = RoomQuery()

    /// ID eines `LightTarget`.
    let id: String
    let name: String
    let symbol: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: symbol))
    }

    static let all = RoomEntity(id: LightTarget.all.id, name: "Alle Lampen", symbol: "house.fill")

    init(id: String, name: String, symbol: String) {
        self.id = id
        self.name = name
        self.symbol = symbol
    }

    init(_ room: Room) {
        self.init(id: LightTarget.room(room.id).id, name: room.name, symbol: room.symbol)
    }

    static func available(in config: HomeConfig) -> [RoomEntity] {
        config.rooms.map(RoomEntity.init) + [.all]
    }
}

struct RoomQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [RoomEntity] {
        RoomEntity.available(in: HomeStore.shared.loadConfig()).filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [RoomEntity] {
        RoomEntity.available(in: HomeStore.shared.loadConfig())
    }

    /// Fürs Widget, damit es sofort etwas zeigt.
    func defaultResult() async -> RoomEntity? {
        RoomEntity.available(in: HomeStore.shared.loadConfig()).first
    }
}

/// Schalter im Widget. Läuft direkt, ohne die App zu öffnen.
/// Bewusst kein `SetValueIntent`: iOS lieferte dessen Wert aus dem Widget leer, der Befehl brach dann ab.
struct SetRoomPowerIntent: AppIntent {
    static let title: LocalizedStringResource = "Raum schalten"
    static let isDiscoverable = false

    @Parameter(title: "Raum") var targetID: String
    @Parameter(title: "An") var turnOn: Bool

    init() {}
    init(targetID: String, turnOn: Bool) {
        self.targetID = targetID
        self.turnOn = turnOn
    }

    func perform() async throws -> some IntentResult {
        guard let target = LightTarget(id: targetID) else { throw LightError.nothingFound }
        defer { WidgetCenter.shared.reloadAllTimelines() }
        let controller = try LightController.current()
        // Die Kachel kann veraltet sein, etwa nach „Hey Siri, alle Lichter aus“, denn Apple Home sagt dem Widget nichts.
        // Also erst den echten Stand holen: Ist der Raum schon so, wie der Tipp ihn haben will, zeigt das Widget nur die
        // Wahrheit, statt das Gegenteil zu schalten.
        // Dabei gleich alle Lampen abfragen, damit nach dem Tipp jede Kachel stimmt, nicht nur die angetippte.
        let store = HomeStore.shared, config = store.loadConfig()
        let lamps = config.lamps(for: target)
        if let states = try? await controller.refreshStates(of: config.bulbs),
           LightSummary(lamps: lamps, states: states).isOn == turnOn {
            return .result()
        }
        try await controller.run(turnOn ? .on : .off, on: target)
        return .result()
    }
}

/// Wie `SetRoomPowerIntent`, läuft aber in der App. Nur sie kann den laufenden Verlauf anhalten,
/// deshalb nimmt das Widget diese Fassung, während Einschlafen oder Aufwachen läuft.
struct InterruptingRoomPowerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Raum schalten"
    static let isDiscoverable = false

    @Parameter(title: "Raum") var targetID: String
    @Parameter(title: "An") var turnOn: Bool

    init() {}
    init(targetID: String, turnOn: Bool) {
        self.targetID = targetID
        self.turnOn = turnOn
    }

    func perform() async throws -> some IntentResult { try await SetRoomPowerIntent(targetID: targetID, turnOn: turnOn).perform() }
}

struct InterruptingRoomActionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Raum einstellen"
    static let isDiscoverable = false

    @Parameter(title: "Raum") var targetID: String
    @Parameter(title: "Aktion") var actionID: String

    init() {}
    init(targetID: String, action: LightAction) {
        self.targetID = targetID
        self.actionID = action.id
    }

    func perform() async throws -> some IntentResult {
        guard let action = LightAction(id: actionID) else { throw LightError.nothingFound }
        return try await RoomActionIntent(targetID: targetID, action: action).perform()
    }
}

/// Taste im Kontrollzentrum, auf dem Sperrbildschirm oder der Aktionstaste.
struct ToggleRoomIntent: AppIntent {
    static let title: LocalizedStringResource = "Raum umschalten"
    static let isDiscoverable = false

    @Parameter(title: "Raum") var targetID: String

    init() {}
    init(targetID: String) { self.targetID = targetID }

    func perform() async throws -> some IntentResult {
        guard let target = LightTarget(id: targetID) else { throw LightError.nothingFound }
        defer { WidgetCenter.shared.reloadAllTimelines() }
        let store = HomeStore.shared
        let isOn = LightSummary(lamps: store.loadConfig().lamps(for: target), states: store.loadStates()).isOn
        try await LightController.current().run(isOn ? .off : .on, on: target)
        return .result()
    }
}

/// Knopf im Widget für heller, wärmer, Farben und so weiter.
struct RoomActionIntent: AppIntent {
    static let title: LocalizedStringResource = "Raum einstellen"
    static let isDiscoverable = false

    @Parameter(title: "Raum") var targetID: String
    @Parameter(title: "Aktion") var actionID: String

    init() {}
    init(targetID: String, action: LightAction) {
        self.targetID = targetID
        self.actionID = action.id
    }

    func perform() async throws -> some IntentResult {
        guard let target = LightTarget(id: targetID), let action = LightAction(id: actionID) else {
            throw LightError.nothingFound
        }
        // Eine gewählte Stimmung klappt den Raum im Widget wieder zu.
        HomeStore.shared.saveWidgetFocus(nil)
        defer { WidgetCenter.shared.reloadAllTimelines() }
        try await LightController.current().run(action, on: target)
        return .result()
    }
}

/// Der Stern auf einer Raumkachel: Das Räume-Widget zeigt dann die Stimmungen dieses Raums.
struct ShowRoomScenesIntent: AppIntent {
    static let title: LocalizedStringResource = "Stimmungen zeigen"
    static let isDiscoverable = false

    @Parameter(title: "Raum") var targetID: String

    init() {}
    init(targetID: String) { self.targetID = targetID }

    func perform() async throws -> some IntentResult {
        HomeStore.shared.saveWidgetFocus(WidgetFocus(targetID: targetID))
        WidgetCenter.shared.reloadTimelines(ofKind: RoomsWidgetKind.rooms)
        return .result()
    }
}

/// Zurück zu den Räumen.
struct HideRoomScenesIntent: AppIntent {
    static let title: LocalizedStringResource = "Räume zeigen"
    static let isDiscoverable = false

    init() {}

    func perform() async throws -> some IntentResult {
        HomeStore.shared.saveWidgetFocus(nil)
        WidgetCenter.shared.reloadTimelines(ofKind: RoomsWidgetKind.rooms)
        return .result()
    }
}

enum RoomsWidgetKind {
    static let rooms = "rooms"
}

/// Knopf im Widget, der die passende Fassung des Befehls nimmt: direkt im Widget oder in der App, wenn ein Verlauf
/// angehalten werden muss oder etwas aus Apple Home dabei ist.
struct RoomIntentButton<Label: View>: View {
    let targetID: String
    var turnOn = false
    /// Ohne Aktion schaltet der Knopf nur an oder aus.
    var action: LightAction?
    let runsInApp: Bool
    @ViewBuilder let label: Label

    var body: some View {
        switch (action, runsInApp) {
        case (let action?, false): Button(intent: RoomActionIntent(targetID: targetID, action: action)) { label }
        case (let action?, true): Button(intent: InterruptingRoomActionIntent(targetID: targetID, action: action)) { label }
        case (nil, false): Button(intent: SetRoomPowerIntent(targetID: targetID, turnOn: turnOn)) { label }
        case (nil, true): Button(intent: InterruptingRoomPowerIntent(targetID: targetID, turnOn: turnOn)) { label }
        }
    }
}
