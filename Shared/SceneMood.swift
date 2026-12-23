import Foundation

/// Was die Zeichnung eines Zimmers zur eingeschalteten Stimmung zeigt.
enum SceneMood: Hashable, Sendable {
    case film, cozy, read, focus, romance, sunset, night
    /// Eigene Stimmung: ihr Symbol hängt als Bild an der Wand.
    case custom(symbol: String)

    /// „Alltag“ zeigt nichts Besonderes.
    init?(_ action: LightAction, config: HomeConfig) {
        switch action {
        case .preset(.daily): return nil
        case .preset(.film): self = .film
        case .preset(.cozy): self = .cozy
        case .preset(.read): self = .read
        case .preset(.focus): self = .focus
        case .preset(.romance): self = .romance
        case .preset(.sunset): self = .sunset
        case .preset(.night): self = .night
        case .preset(.dinner): self = .custom(symbol: "fork.knife")
        case .custom(let id):
            guard let scene = config.scenes.first(where: { $0.id == id }) else { return nil }
            self = .custom(symbol: scene.symbol)
        default: return nil
        }
    }

    /// Bild an der Wand. Beim Film hängt dort stattdessen der Fernseher.
    var symbol: String? {
        switch self {
        case .film: nil
        case .cozy: "cup.and.saucer.fill"
        case .read: "book.fill"
        case .focus: "laptopcomputer"
        case .romance: "heart.fill"
        case .sunset: "sun.horizon.fill"
        case .night: "moon.stars.fill"
        case .custom(let symbol): symbol
        }
    }
}
