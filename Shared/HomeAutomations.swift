import Foundation

/// Automationen, die Lumi bei der Home-Zentrale hinterlegt, damit sie ohne iPhone laufen:
/// Fernseher an nach Sonnenuntergang → Filmabend, Fernseher aus → abends Deckenlicht, nachts Nachtlicht, sonst alles aus,
/// alle weg → alles aus, jemand kommt im Dunkeln → Flur an.
///
/// Hier steht, was passieren soll; anlegen tut es `AppleHome`, das dafür HomeKit braucht.
enum HomeAutomations {
    /// Was eingeschaltet ist. Pro iPhone, sonst legen beide dieselben Automationen an.
    struct Settings: Codable, Equatable, Sendable {
        /// Filmabend im Wohnbereich, wenn der Fernseher nach Sonnenuntergang angeht.
        var tvFilm = false
        /// Der Fernseher in Apple Home.
        var tv: HomeKitLink?
        /// Wenn der Fernseher ausgeht: von Sonnenuntergang bis 22 Uhr geht die Deckenlampe im Wohnbereich normal an, ab
        /// 22 Uhr glimmen Deckenlampe und Flur, der Rest dort geht aus; tagsüber geht alles dort aus.
        var tvOff = false
        /// Alles aus, wenn die letzte Person das Zuhause verlässt.
        var leaveOff = false
        /// Flur an, wenn die erste Person nach Sonnenuntergang nach Hause kommt.
        var arriveHall = false

        var isAnyOn: Bool { tvFilm || tvOff || leaveOff || arriveHall }
        /// Ob ein Fernseher gebraucht wird.
        var needsTV: Bool { tvFilm || tvOff }

        private static let key = "homeAutomationSettings"

        static func load(from defaults: UserDefaults = .standard) -> Settings {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
        }

        func save(to defaults: UserDefaults = .standard) {
            defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
        }
    }

    /// So heißen die Automationen in der Home-App. Der alte Name „Lumi Automation: …“ wird einmal weggeräumt: Die Zentrale
    /// behielt unter ihm einen toten Stand, nachdem Automationen gelöscht und gleich neu angelegt worden waren.
    static let prefix = "Lumi · "
    static let legacyPrefix = "Lumi Automation: "
    static let tvName = prefix + "Fernseher an, Filmabend"
    static let tvOffEveningName = prefix + "Fernseher aus, Deckenlicht"
    static let tvOffNightName = prefix + "Fernseher aus, Nachtlicht"
    static let tvOffDayName = prefix + "Fernseher aus, alles aus"
    static let leaveName = prefix + "Alle weg, alles aus"
    static let arriveName = prefix + "Ankommen im Dunkeln, Flur an"

    /// Der erste Wohnbereich mit Lampen aus Apple Home: dort steht der Fernseher.
    static func livingRoom(config: HomeConfig) -> Room? {
        config.rooms.first { room in
            config.isLivingRoom(room) && config.lights(for: .room(room.id)).contains(where: \.usesHomeKit)
        }
    }

    /// Die Räume, die der Fernseher mitschaltet: der Wohnbereich und daneben Essbereiche und Flur. Wer Wohn- und Esszimmer
    /// in einem Raum hat, will beim Film kein Licht über dem Tisch, und der Flur daneben stört genauso. Schlafzimmer und
    /// Büro bleiben, wie sie sind. `nil`: kein Wohnbereich mit Lampen aus Apple Home.
    static func tvRooms(config: HomeConfig) -> (living: Room, around: [Room])? {
        guard let living = livingRoom(config: config) else { return nil }
        return (living, config.rooms.filter { $0.id != living.id && (config.isDiningRoom($0) || isHall($0)) })
    }

    /// Was beim Fernsehen passiert: Filmabend im Wohnbereich, Essbereiche und Flur gehen aus.
    static func tvSteps(config: HomeConfig) -> [HomeScenes.Step]? {
        guard let (living, around) = tvRooms(config: config),
              let plan = try? LightPlanner.plan(.preset(.film), target: .room(living.id), config: config, states: [:]) else { return nil }
        var steps = HomeScenes.steps(of: plan)
        for room in around {
            for bulb in config.lights(for: .room(room.id)) where bulb.usesHomeKit && !steps.contains(where: { $0.bulb.id == bulb.id }) {
                steps.append(HomeScenes.Step(bulb: bulb, commands: [.power(false)]))
            }
        }
        return steps.isEmpty ? nil : steps
    }

    /// Eine Grenze eines Zeitfensters: eine Uhrzeit oder ein Sonnenstand.
    enum Bound: Hashable, Sendable {
        case time(hour: Int, minute: Int)
        case sunset, sunrise

        var label: String {
            switch self {
            case .time(let hour, let minute): String(format: "%02d:%02d", hour, minute)
            case .sunset: "Sonnenuntergang"
            case .sunrise: "Sonnenaufgang"
            }
        }
    }

    /// Wann eine Automation gilt.
    struct Window: Hashable, Sendable {
        var start: Bound
        var end: Bound
        var label: String { "\(start.label) bis \(end.label)" }
    }

    /// „Fernseher aus“ in drei Stufen: von Sonnenuntergang bis 22 Uhr Deckenlicht, von 22 bis 6 Uhr Nachtlicht, von 6 Uhr
    /// bis Sonnenuntergang alles aus. Die Nacht endet zu einer festen Uhrzeit, weil Apple Home eine Spanne von einer Uhrzeit
    /// bis zum Sonnenaufgang nicht über Mitternacht hinweg versteht.
    static let eveningWindow = Window(start: .sunset, end: .time(hour: 22, minute: 0))
    static let nightWindow = Window(start: .time(hour: 22, minute: 0), end: .time(hour: 6, minute: 0))
    static let dayWindow = Window(start: .time(hour: 6, minute: 0), end: .sunset)

    /// Das Zeitfenster einer „Fernseher aus“-Automation.
    static func window(of name: String) -> Window? {
        switch name {
        case tvOffEveningName: eveningWindow
        case tvOffNightName: nightWindow
        case tvOffDayName: dayWindow
        default: nil
        }
    }

    /// Fernseher aus am Abend: Die Deckenlampe im Wohnbereich geht normal an, mit Lumis Alltagswerten, alles andere dort,
    /// im Essbereich und im Flur geht aus.
    static func tvOffEveningSteps(config: HomeConfig) -> [HomeScenes.Step]? {
        guard let (living, around) = tvRooms(config: config),
              let plan = try? LightPlanner.plan(.preset(.daily), target: .room(living.id), config: config, states: [:]) else { return nil }
        let ceilings = Set(config.lamps(for: .room(living.id)).filter(config.isCeilingLight).flatMap(config.bulbs).map(\.id))
        var steps = HomeScenes.steps(of: plan).filter { ceilings.contains($0.bulb.id) }
        for room in [living] + around {
            for bulb in config.lights(for: .room(room.id)) where bulb.usesHomeKit && !steps.contains(where: { $0.bulb.id == bulb.id }) {
                steps.append(HomeScenes.Step(bulb: bulb, commands: [.power(false)]))
            }
        }
        return steps.isEmpty ? nil : steps
    }

    /// Fernseher aus in der Nacht: Die Deckenlampe im Wohnbereich und der Flur glimmen warm, damit niemand im Dunkeln
    /// steht, alles andere dort und im Essbereich geht aus.
    static func tvOffNightSteps(config: HomeConfig) -> [HomeScenes.Step]? {
        guard let (living, around) = tvRooms(config: config) else { return nil }
        var steps: [HomeScenes.Step] = []
        for lamp in config.lamps(for: .room(living.id)) {
            let glows = config.isCeilingLight(lamp)
            for bulb in config.bulbs(of: lamp) where bulb.usesHomeKit && !bulb.isPlug {
                steps.append(HomeScenes.Step(bulb: bulb, commands: glows ? glow(bulb) : [.power(false)]))
            }
        }
        for room in around {
            let glows = isHall(room)
            for bulb in config.lights(for: .room(room.id)) where bulb.usesHomeKit && !steps.contains(where: { $0.bulb.id == bulb.id }) {
                steps.append(HomeScenes.Step(bulb: bulb, commands: glows ? glow(bulb) : [.power(false)]))
            }
        }
        return steps.isEmpty ? nil : steps
    }

    /// Fernseher aus am Tag, bis zum Sonnenuntergang: Wohnbereich, Essbereiche und Flur gehen aus.
    static func tvOffDaySteps(config: HomeConfig) -> [HomeScenes.Step]? {
        guard let (living, around) = tvRooms(config: config) else { return nil }
        let steps = ([living] + around).flatMap { config.lights(for: .room($0.id)) }.filter(\.usesHomeKit)
            .map { HomeScenes.Step(bulb: $0, commands: [.power(false)]) }
        return steps.isEmpty ? nil : steps
    }

    /// Schwaches warmes Licht, gerade hell genug, um den Weg zu finden.
    private static func glow(_ bulb: Bulb) -> [BulbCommand] {
        var commands: [BulbCommand] = [.power(true)]
        if bulb.supportsKelvin { commands.append(.kelvin(bulb.clampKelvin(2700))) }
        if bulb.supportsBrightness { commands.append(.brightness(15)) }
        return commands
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
        case tvName, tvOffEveningName, tvOffNightName, tvOffDayName:
            let wanted = name == tvName ? settings.tvFilm : settings.tvOff
            let steps = switch name {
            case tvName: tvSteps(config: config)
            case tvOffEveningName: tvOffEveningSteps(config: config)
            case tvOffNightName: tvOffNightSteps(config: config)
            default: tvOffDaySteps(config: config)
            }
            guard wanted, let tv = settings.tv, let steps else { return nil }
            return [tv.service, tv.name, window(of: name)?.label, steps.map { "\($0.bulb.id)=\($0.commands)" }.joined(separator: ";")]
                .compactMap { $0 }.joined(separator: "|")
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

    static let names = [tvName, tvOffEveningName, tvOffNightName, tvOffDayName, leaveName, arriveName]
}

extension HomeAutomations.Settings {
    /// Ältere Einstellungen kennen neuere Schalter noch nicht; die bleiben dann aus, statt dass alles verloren geht.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tvFilm = try values.decodeIfPresent(Bool.self, forKey: .tvFilm) ?? false
        tv = try values.decodeIfPresent(HomeKitLink.self, forKey: .tv)
        tvOff = try values.decodeIfPresent(Bool.self, forKey: .tvOff) ?? false
        leaveOff = try values.decodeIfPresent(Bool.self, forKey: .leaveOff) ?? false
        arriveHall = try values.decodeIfPresent(Bool.self, forKey: .arriveHall) ?? false
    }
}
