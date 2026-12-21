import Foundation

/// Was das iPhone der Uhr schickt: Einrichtung, Govee-Zugang und letzter bekannter Zustand.
struct WatchPayload: Codable, Sendable {
    var config: HomeConfig
    var apiKey: String?
    var states: [String: BulbState]

    static let key = "payload"

    init(config: HomeConfig, apiKey: String?, states: [String: BulbState]) {
        self.config = config
        self.apiKey = apiKey
        self.states = states
    }

    init?(context: [String: Any]) {
        guard let data = context[Self.key] as? Data,
              let payload = try? JSONDecoder().decode(WatchPayload.self, from: data) else { return nil }
        self = payload
    }

    var context: [String: Any] {
        guard let data = try? JSONEncoder().encode(self) else { return [:] }
        return [Self.key: data]
    }
}
