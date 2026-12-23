import Foundation

/// Lumis Stimmungen als Szenen in Apple Home, damit Siri „Wohnzimmer Filmabend“ ohne „Lumi“ versteht und
/// Home-Automationen (etwa wenn der Fernseher angeht) sie schalten können.
///
/// Hier wird nur ausgerechnet, welche Szenen es geben soll und was jede Lampe darin macht. Anlegen und Abgleichen
/// übernimmt `AppleHome`, das dafür HomeKit braucht.
enum HomeScenes {
    /// Eine Szene, so wie sie in der Home-App stehen soll.
    struct Scene: Hashable, Sendable {
        /// Der Name ist der Siri-Satz: „Wohnzimmer Filmabend“, „Essenszeit“.
        var name: String
        var steps: [Step]

        /// Kurze Kennung, um unveränderte Szenen nicht noch einmal zu schreiben.
        var signature: String {
            name + "|" + steps.map { "\($0.bulb.id)=\($0.commands)" }.joined(separator: ";")
        }
    }

    /// Was eine Birne aus Apple Home in der Szene bekommt.
    struct Step: Hashable, Sendable {
        var bulb: Bulb
        var commands: [BulbCommand]
    }

    /// Die fertigen Stimmungen, die zu Szenen werden. Nicht alle acht, sonst quillt die Home-App über.
    static let presets: [PresetScene] = [.daily, .cozy, .film, .dinner, .romance, .night]

    /// Je Raum mit Lampen aus Apple Home eine Szene pro Stimmung, jede Stimmung einmal ohne Raum fürs ganze Zuhause,
    /// dazu alle eigenen Stimmungen.
    /// Lampen, die Apple Home nicht kennt, fehlen in der Szene; eine Szene ganz ohne solche Lampen entfällt.
    /// Essenszeit gibt es nur für Essbereiche, sobald es welche gibt.
    static func wanted(config: HomeConfig, presets: [PresetScene] = presets) -> [Scene] {
        var scenes: [Scene] = []
        for room in config.rooms {
            let target = LightTarget.room(room.id)
            guard config.lights(for: target).contains(where: \.usesHomeKit) else { continue }
            for preset in presets where preset.stage(in: config).map({ $0.contains(room) }) ?? true || preset == .film {
                guard let plan = try? LightPlanner.plan(.preset(preset), target: target, config: config, states: [:]) else { continue }
                let steps = Self.steps(of: plan)
                if !steps.isEmpty { scenes.append(Scene(name: "\(room.name) \(preset.title)", steps: steps)) }
            }
        }
        // Ohne Raum gilt die Stimmung fürs ganze Zuhause: „Hey Siri, Essenszeit“ deckt den Tisch und lässt den Rest aus,
        // „Nachtlicht“ dimmt überall.
        for preset in presets where !scenes.isEmpty {
            guard let plan = try? LightPlanner.plan(.preset(preset), target: .all, config: config, states: [:]) else { continue }
            let steps = Self.steps(of: plan)
            if !steps.isEmpty, !scenes.contains(where: { $0.name == preset.title }) { scenes.append(Scene(name: preset.title, steps: steps)) }
        }
        for custom in config.scenes {
            guard let plan = try? LightPlanner.plan(.custom(custom.id), target: .all, config: config, states: [:]) else { continue }
            let steps = Self.steps(of: plan)
            let name = custom.name.trimmingCharacters(in: .whitespaces)
            if !steps.isEmpty, !name.isEmpty, !scenes.contains(where: { $0.name == name }) { scenes.append(Scene(name: name, steps: steps)) }
        }
        return scenes
    }

    private static func steps(of plan: LightPlan) -> [Step] {
        plan.steps.filter { $0.bulb.usesHomeKit && !$0.bulb.isPlug }.compactMap { step in
            let commands = step.commands.filter(HomeKitLight.handles)
            return commands.isEmpty ? nil : Step(bulb: step.bulb, commands: commands)
        }
    }
}
