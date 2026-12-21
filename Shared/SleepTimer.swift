import Foundation

struct SleepTimer: Codable, Hashable, Identifiable, Sendable {
    /// ID eines `LightTarget`.
    var targetID: String
    var start: Date
    var end: Date

    var id: String { targetID }
}
