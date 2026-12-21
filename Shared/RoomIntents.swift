import AppIntents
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
        try await LightController.current().run(turnOn ? .on : .off, on: target)
        return .result()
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
        defer { WidgetCenter.shared.reloadAllTimelines() }
        try await LightController.current().run(action, on: target)
        return .result()
    }
}
