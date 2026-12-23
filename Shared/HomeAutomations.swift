import Foundation

/// Automationen, die Lumi bei der Home-Zentrale hinterlegt, damit sie ohne iPhone laufen:
/// Fernseher an nach Sonnenuntergang → Filmabend, alle weg → alles aus, jemand kommt im Dunkeln → Flur an.
///
/// Hier steht, was passieren soll; anlegen tut es `AppleHome`, das dafür HomeKit braucht.
enum HomeAutomations {
    /// Was eingeschaltet ist. Pro iPhone, sonst legen beide dieselben Automationen an.
    struct Settings: Codable, Equatable, Sendable {
        /// Filmabend im Wohnbereich, wenn der Fernseher nach Sonnenuntergang angeht.
        var tvFilm = false
        /// Der Fernseher in Apple Home.
        var tv: HomeKitLink?
        /// Alles aus, wenn die letzte Person das Zuhause verlässt.
        var leaveOff = false
        /// Flur an, wenn die erste Person nach Sonnenuntergang nach Hause kommt.
        var arriveHall = false

        var isAnyOn: Bool { tvFilm || leaveOff || arriveHall }

        private static let key = "homeAutomationSettings"

        static func load(from defaults: UserDefaults = .standard) -> Settings {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
        }

        func save(to defaults: UserDefaults = .standard) {
            defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
        }
    }

    /// So heißen die Automationen in der Home-App.
    static let prefix = "Lumi Automation: "
    static let tvName = prefix + "Fernseher an, Filmabend"
    static let leaveName = prefix + "Alle weg, alles aus"
    static let arriveName = prefix + "Ankommen im Dunkeln, Flur an"

    /// Der erste Wohnbereich mit Lampen aus Apple Home: dort steht der Fernseher.
    static func livingRoom(config: HomeConfig) -> Room? {
        config.rooms.first { room in
            config.isLivingRoom(room) && config.lights(for: .room(room.id)).contains(where: \.usesHomeKit)
        }
    }

    /// Was beim Fernsehen passiert: Filmabend im Wohnbereich, Essbereiche und Flur gehen aus. Wer Wohn- und Esszimmer in
    /// einem Raum hat, will beim Film kein Licht über dem Tisch, und der Flur daneben stört genauso. Schlafzimmer und Büro
    /// bleiben, wie sie sind. `nil`: kein Wohnbereich mit Lampen aus Apple Home.
    static func tvSteps(config: HomeConfig) -> [HomeScenes.Step]? {
        guard let living = livingRoom(config: config),
              let plan = try? LightPlanner.plan(.preset(.film), target: .room(living.id), config: config, states: [:]) else { return nil }
        var steps = HomeScenes.steps(of: plan)
        for room in config.rooms where room.id != living.id && (config.isDiningRoom(room) || isHall(room)) {
            for bulb in config.lights(for: .room(room.id)) where bulb.usesHomeKit && !steps.contains(where: { $0.bulb.id == bulb.id }) {
                steps.append(HomeScenes.Step(bulb: bulb, commands: [.power(false)]))
            }
        }
        return steps.isEmpty ? nil : steps
    }

    /// Was beim Verlassen ausgeht: alles aus Apple Home, das mit dem Raum schaltet. Steckdosen bleiben, solange sie nicht
    /// ausdrücklich mitschalten sollen, dort hängt oft etwas, das Strom braucht.
    static func leaveSteps(config: HomeConfig) -> [HomeScenes.Step] {
        config.lamps(for: .all).flatMap(config.bulbs).filter(\.usesHomeKit).map { HomeScenes.Step(bulb: $0, commands: [.power(false)]) }
    }

    /// Flur, Diele oder Eingangsbereich.
    static func isHall(_ room: Room) -> Bool {
        let name = room.name.lowercased(with: Locale(identifier: "de_DE"))
        return room.symbol == "door.left.hand.closed" || name.contains("flur") || name.contains("diele") || name.contains("eingang")
            || name.contains("hall")
    }

    /// Der erste Flur oder Eingangsbereich.
    static func hallRoom(config: HomeConfig) -> Room? { config.rooms.first(where: isHall) }

    /// Warmes Licht im Flur, wenn jemand nach Hause kommt. `nil`: kein Flur oder dort nichts aus Apple Home.
    static func hallSteps(config: HomeConfig) -> [HomeScenes.Step]? {
        guard let hall = hallRoom(config: config) else { return nil }
        let steps = config.lights(for: .room(hall.id)).filter(\.usesHomeKit).map { bulb in
            var commands: [BulbCommand] = [.power(true)]
            if bulb.supportsKelvin { commands.append(.kelvin(bulb.clampKelvin(2700))) }
            if bulb.supportsBrightness { commands.append(.brightness(60)) }
            return HomeScenes.Step(bulb: bulb, commands: commands)
        }
        return steps.isEmpty ? nil : steps
    }

    /// Kurze Kennung je Automation, um Unverändertes nicht noch einmal zu schreiben.
    static func signature(of name: String, settings: Settings, config: HomeConfig) -> String? {
        switch name {
        case tvName:
            guard settings.tvFilm, let tv = settings.tv, let steps = tvSteps(config: config) else { return nil }
            return "\(tv.service)|\(tv.name)|" + steps.map { "\($0.bulb.id)=\($0.commands)" }.joined(separator: ";")
        case leaveName:
            guard settings.leaveOff else { return nil }
            let steps = leaveSteps(config: config)
            return steps.isEmpty ? nil : steps.map { "\($0.bulb.id)" }.joined(separator: ",")
        case arriveName:
            guard settings.arriveHall, let steps = hallSteps(config: config) else { return nil }
            return steps.map { "\($0.bulb.id)=\($0.commands)" }.joined(separator: ";")
        default:
            return nil
        }
    }

    static let names = [tvName, leaveName, arriveName]
}
