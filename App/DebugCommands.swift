import Foundation

/// Testkanal: Legt jemand `Library/Caches/debug-commands.json` in den App-Gruppen-Ordner, schickt Lumi beim
/// Nach-vorn-Kommen die Befehle darin einzeln über die Govee-Cloud und protokolliert jede Antwort.
/// So lässt sich an der echten Lampe ausprobieren, welche Befehle sie wirklich umsetzt.
///
/// Jeder Schritt: `{"bulb": "<Name oder ID>", "delay": 2, "power": true, "brightness": 20, "kelvin": 2700,
/// "rgb": 16711680, "segments": [0, 1], "segmentBrightness": 0, "capability": {…roh wie bei Govee…}}`.
/// Mit `segments` gilt `rgb` je Abschnitt, ohne `segments` für die ganze Lampe.
/// Apple Home: `{"home": "list"}` zählt auf, was dort hängt, `{"home": "links"}` Lumis Verknüpfungen dazu, `{"home": "tv"}` Fernseher und Automationen, `{"home": "add", "bulb": "<Name>"}` nimmt eine Lampe
/// in Lumi auf, `{"automations": {"leaveOff": true, "arriveHall": true, "tvFilm": true, "tvOff": true, "tv": "<Name>"}}` schaltet
/// die Automationen wie in den Einstellungen. Eine Birne aus Apple Home bekommt `power`, `brightness`, `kelvin` und `rgb` über HomeKit.
extension Notification.Name {
    /// Der Testkanal hat die Einrichtung direkt im Speicher geändert, die App soll sie neu lesen.
    static let lumiSetupChanged = Notification.Name("lumiSetupChanged")
}

enum DebugCommands {
    static var url: URL { HomeStore.shared.directory.appending(path: "Library/Caches/debug-commands.json") }

    /// Testschritte per URL, wenn das Kopieren der Datei nicht geht: `lumi://debug?steps=<JSON, URL-kodiert>`,
    /// etwa mit `xcrun devicectl device process launch --payload-url`.
    nonisolated static func run(from url: URL) async {
        guard url.host == "debug",
              let steps = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "steps" })?.value,
              let data = steps.data(using: .utf8) else {
            return GoveeLog.note("Debug: URL ohne Schritte")
        }
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try data.write(to: Self.url)
        } catch {
            return GoveeLog.note("Debug: Schritte nicht ablegbar: \(error.localizedDescription)")
        }
        await runIfPresent()
    }

    nonisolated static func runIfPresent() async {
        guard let data = try? Data(contentsOf: url) else { return }
        try? FileManager.default.removeItem(at: url)
        guard let key = KeychainStore.apiKey() else { return GoveeLog.note("Debug: kein API-Schlüssel") }
        guard let steps = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return GoveeLog.note("Debug: Datei nicht lesbar")
        }
        var config = HomeStore.shared.loadConfig()
        let client = GoveeClient(apiKey: key)
        GoveeLog.note("Debug: \(steps.count) Schritte")
        for (index, step) in steps.enumerated() {
            if let delay = step["delay"] as? Double, delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            if let home = step["home"] as? String {
                await runHome(home, step: step, index: index, config: &config)
                continue
            }
            // Automationen in Apple Home schalten, wie die Schalter in den Einstellungen; fehlende Schlüssel bleiben wie sie sind.
            if let wanted = step["automations"] as? [String: Any] {
                var settings = HomeAutomations.Settings.load()
                if let on = wanted["leaveOff"] as? Bool { settings.leaveOff = on }
                if let on = wanted["arriveHall"] as? Bool { settings.arriveHall = on }
                if let on = wanted["tvFilm"] as? Bool { settings.tvFilm = on }
                if let on = wanted["tvOff"] as? Bool { settings.tvOff = on }
                if settings.needsTV, wanted["tvFilm"] != nil || wanted["tvOff"] != nil || wanted["tv"] != nil {
                    let televisions = (try? await AppleHome.shared.televisions()) ?? []
                    let name = wanted["tv"] as? String
                    if let tv = televisions.first(where: { name == nil || $0.bulb.name == name || $0.bulb.homeKitID == name }) {
                        settings.tv = HomeKitLink(service: tv.bulb.homeKitID, name: tv.bulb.name)
                    } else {
                        settings.tvFilm = false
                        settings.tvOff = false
                        GoveeLog.note("Debug \(index + 1): kein Fernseher in Apple Home\(name.map { " namens „\($0)“" } ?? ""), gefunden: \(televisions.map(\.bulb.name).joined(separator: ", "))")
                    }
                }
                settings.save()
                await MainActor.run { NotificationCenter.default.post(name: .lumiSetupChanged, object: nil) }
                GoveeLog.note("Debug \(index + 1): Automationen Fernseher an \(settings.tvFilm ? "an (\(settings.tv?.name ?? "?"))" : "aus"), Fernseher aus \(settings.tvOff ? "an" : "aus"), Weggehen \(settings.leaveOff ? "an" : "aus"), Ankommen \(settings.arriveHall ? "an" : "aus")")
                continue
            }
            // „Widget live halten“ an- oder abschalten, wie der Schalter in den Einstellungen.
            if let on = step["liveWidget"] as? Bool {
                BackgroundWatch.isEnabled = on
                await MainActor.run { NotificationCenter.default.post(name: .lumiSetupChanged, object: nil) }
                GoveeLog.note("Debug \(index + 1): Widget live halten \(on ? "an" : "aus")")
                continue
            }
            // Szenen und Automationen in Apple Home einmal komplett neu schreiben, etwa nach neuen Verknüpfungen.
            if step["rewriteHome"] as? Bool == true {
                await MainActor.run {
                    AppleHome.forgetWritten()
                    NotificationCenter.default.post(name: .lumiSetupChanged, object: nil)
                }
                GoveeLog.note("Debug \(index + 1): Szenen und Automationen in Apple Home werden neu geschrieben")
                continue
            }
            // Szenen-Export an- oder abschalten, wie der Schalter in den Einstellungen.
            if let on = step["scenes"] as? Bool {
                UserDefaults.standard.set(on, forKey: "exportsHomeScenes")
                await MainActor.run { NotificationCenter.default.post(name: .lumiSetupChanged, object: nil) }
                GoveeLog.note("Debug \(index + 1): Szenen in Apple Home \(on ? "an" : "aus")")
                continue
            }
            if step["trial"] as? Bool == true {
                let alarm = HomeStore.shared.loadWakeUp()
                let target = alarm.targetID.flatMap(LightTarget.init(id:)) ?? config.heartTarget
                do {
                    try await WakeUpScheduler.trial(target: target)
                    GoveeLog.note("Debug \(index + 1): Probelauf für „\(config.name(of: target))“ geplant")
                } catch {
                    GoveeLog.note("Debug \(index + 1): Probelauf nicht geplant → \(error.localizedDescription)")
                }
                continue
            }
            let name = step["bulb"] as? String ?? ""
            // Mit `"homekit": true` darf die Lampe auch nur in Apple Home stehen, ohne in Lumi aufgenommen zu sein.
            let fromHome = step["homekit"] as? Bool == true
                ? try? await AppleHome.shared.devices(lights: true).first { $0.bulb.name == name || $0.bulb.homeKitID == name }?.bulb : nil
            guard let bulb = config.bulbs.first(where: { $0.id == name || $0.name == name }) ?? fromHome else {
                GoveeLog.note("Debug \(index + 1): Lampe „\(name)“ unbekannt")
                continue
            }
            if bulb.isHomeKit || (fromHome != nil) || (bulb.usesHomeKit && step["homekit"] as? Bool == true) {
                await runHomeKit(step, on: bulb, index: index)
                continue
            }
            if step["state"] as? Bool == true {
                if let state = try? await client.state(of: bulb) {
                    GoveeLog.note("Debug \(index + 1) Zustand: an \(state.isOn.map(String.init) ?? "?"), Helligkeit \(state.brightness.map(String.init) ?? "?"), Farbe \(state.rgb.map { String(format: "%06X", $0) } ?? "-"), Kelvin \(state.kelvin.map(String.init) ?? "-")")
                } else {
                    GoveeLog.note("Debug \(index + 1) Zustand: keine Antwort")
                }
            }
            for capability in capabilities(of: step) {
                let text = (try? JSONSerialization.data(withJSONObject: capability)).flatMap { String(data: $0, encoding: .utf8) } ?? "?"
                do {
                    try await client.sendRaw(capability, to: bulb)
                    GoveeLog.note("Debug \(index + 1) ok: \(text)")
                } catch {
                    GoveeLog.note("Debug \(index + 1) Fehler: \(text) → \(error.localizedDescription)")
                }
            }
        }
        GoveeLog.note("Debug: fertig")
        GoveeLog.flush()
    }

    // MARK: Apple Home

    private static func runHome(_ action: String, step: [String: Any], index: Int, config: inout HomeConfig) async {
        switch action {
        case "list":
            do {
                let lights = try await AppleHome.shared.devices(lights: true)
                let plugs = try await AppleHome.shared.devices(lights: false)
                for device in lights + plugs {
                    let bulb = device.bulb
                    GoveeLog.note("Debug \(index + 1) Apple Home: „\(bulb.name)“ \(bulb.isPlug ? "Steckdose" : "Lampe") \(bulb.homeKitID) Raum \(device.roomName ?? "-") Modell \(device.model ?? "-") Helligkeit \(bulb.supportsBrightness) Farbe \(bulb.supportsColor) Kelvin \(bulb.kelvinMin.map(String.init) ?? "-")–\(bulb.kelvinMax.map(String.init) ?? "-")")
                }
            } catch {
                GoveeLog.note("Debug \(index + 1) Apple Home: \(error.localizedDescription)")
            }
        case "add", "link":
            let name = step["bulb"] as? String ?? ""
            do {
                guard let device = try await AppleHome.shared.devices(lights: true).first(where: { $0.bulb.name == name || $0.bulb.homeKitID == name }) else {
                    return GoveeLog.note("Debug \(index + 1) Apple Home: Lampe „\(name)“ nicht gefunden")
                }
                if action == "link" {
                    let govee = step["govee"] as? String ?? ""
                    guard let twin = config.goveeBulbs.first(where: { $0.id == govee || $0.name == govee }) else {
                        return GoveeLog.note("Debug \(index + 1) Apple Home: Govee-Birne „\(govee)“ unbekannt")
                    }
                    config.link(goveeID: twin.id, to: device.bulb)
                    GoveeLog.note("Debug \(index + 1) Apple Home: „\(name)“ mit „\(twin.name)“ verknüpft")
                } else {
                    config.add(light: device.bulb, to: nil)
                    GoveeLog.note("Debug \(index + 1) Apple Home: „\(name)“ aufgenommen, mögliche Zwillinge: \(config.twins(of: device.bulb).map(\.name).joined(separator: ", "))")
                }
                HomeStore.shared.save(config)
                // Sonst schreibt die App gleich ihre ältere Einrichtung aus dem Speicher zurück.
                await MainActor.run { NotificationCenter.default.post(name: .lumiSetupChanged, object: nil) }
            } catch {
                GoveeLog.note("Debug \(index + 1) Apple Home: \(error.localizedDescription)")
            }
        case "links":
            // Lumis Verknüpfungstabelle: jede Birne mit ihrer Lampe, ihrem Raum und ihrem Gegenstück in Apple Home,
            // und ob es das dort gerade noch gibt.
            let present = Set(((try? await AppleHome.shared.devices(lights: true)) ?? []).map(\.bulb.homeKitID)
                + ((try? await AppleHome.shared.devices(lights: false)) ?? []).map(\.bulb.homeKitID))
            for bulb in config.bulbs {
                let lamp = config.lamps.first { $0.bulbIDs.contains(bulb.id) }
                let place = lamp.map { "Lampe „\($0.name)“ in „\(config.room($0.roomID)?.name ?? "ohne Raum")“" } ?? "in keiner Lampe"
                let home: String
                if let link = bulb.homeKitLink {
                    home = "Home „\(link.name)“ \(link.service) \(present.contains(link.service) ? "vorhanden" : "FEHLT in Apple Home")"
                } else {
                    home = "ohne Apple Home"
                }
                GoveeLog.note("Debug \(index + 1) Verknüpfung: \(bulb.isHomeKit ? "Home-Gerät" : "Govee") „\(bulb.name)“ \(bulb.sku) \(bulb.isHomeKit ? "" : bulb.id + " ")\(place), \(home)")
            }
            for line in (try? await AppleHome.shared.sceneSummary()) ?? [] {
                GoveeLog.note("Debug \(index + 1) Szene: \(line)")
            }
        case "match":
            await matchHomeLights(index: index, config: &config)
        case "probe", "probeEnd":
            do {
                if action == "probe" {
                    let name = step["bulb"] as? String ?? ""
                    var bulb = config.bulbs.first { $0.id == name || $0.name == name }
                    if bulb == nil {
                        bulb = try await AppleHome.shared.devices(lights: true).first { $0.bulb.name == name || $0.bulb.homeKitID == name }?.bulb
                    }
                    guard let bulb else { return GoveeLog.note("Debug \(index + 1) Probe: Lampe „\(name)“ unbekannt") }
                    let tv = step["tv"] as? Bool == true ? HomeAutomations.Settings.load().tv : nil
                    // Zeitfenster: "window": evening/night/day, oder "from"/"to" als "HH:MM", "sunset", "sunrise".
                    func bound(_ text: String?) -> HomeAutomations.Bound? {
                        guard let text else { return nil }
                        if text == "sunset" { return .sunset }
                        if text == "sunrise" { return .sunrise }
                        let parts = text.split(separator: ":").compactMap { Int($0) }
                        return parts.count == 2 ? .time(hour: parts[0], minute: parts[1]) : nil
                    }
                    var window: HomeAutomations.Window? = switch step["window"] as? String {
                    case "evening": HomeAutomations.eveningWindow
                    case "night": HomeAutomations.nightWindow
                    case "day": HomeAutomations.dayWindow
                    default: nil
                    }
                    if let from = bound(step["from"] as? String), let to = bound(step["to"] as? String) { window = .init(start: from, end: to) }
                    // "after": "HH:MM" prüft die einfachste Bedingung überhaupt, nur „nach dieser Uhrzeit“.
                    if let after = bound(step["after"] as? String) { window = .init(start: after, end: after) }
                    let probeName = (step["name"] as? String).map { AppleHome.probeName + " " + $0 } ?? AppleHome.probeName
                    try await AppleHome.shared.addProbe(for: bulb, tv: tv, window: window, brightness: step["brightness"] as? Int ?? 50, name: probeName)
                    GoveeLog.note("Debug \(index + 1) Probe: Automation „\(AppleHome.probeName)“ für „\(bulb.name)“ angelegt")
                } else {
                    try await AppleHome.shared.removeProbe()
                    GoveeLog.note("Debug \(index + 1) Probe: entfernt")
                }
            } catch {
                GoveeLog.note("Debug \(index + 1) Probe: \(error.localizedDescription)")
            }
        case "tv":
            do {
                for line in try await AppleHome.shared.televisionReport() { GoveeLog.note("Debug \(index + 1) \(line)") }
            } catch {
                GoveeLog.note("Debug \(index + 1) Fernseher: \(error.localizedDescription)")
            }
        default:
            GoveeLog.note("Debug \(index + 1) Apple Home: „\(action)“ unbekannt")
        }
    }

    /// Ordnet Lampen aus Apple Home ihren Govee-Birnen zu: Kandidaten sind unverknüpfte Govee-Birnen desselben Modells.
    /// Gibt es mehrere, wird die Home-Lampe kurz umgeschaltet, und die Govee-Birne, deren Zustand mitgeht, ist dieselbe.
    /// Danach ist alles wieder wie vorher. Flur-Birnen ohne Govee-Zwilling werden als reine Home-Lampen aufgenommen.
    private static func matchHomeLights(index: Int, config: inout HomeConfig) async {
        let devices: [AppleHome.Device]
        let controller: LightController
        do {
            devices = try await AppleHome.shared.devices(lights: true)
            controller = try LightController.current()
        } catch {
            return GoveeLog.note("Debug \(index + 1) Zuordnung: \(error.localizedDescription)")
        }
        var lines: [String] = []
        for device in devices {
            let light = device.bulb
            let place = "„\(light.name)“ (\(device.roomName ?? "ohne Raum"), \(device.model ?? "?"))"
            if let linked = config.linked(to: light) {
                lines.append("\(place) → „\(linked.name)“ (war schon verknüpft)")
                continue
            }
            let model = device.model ?? ""
            let candidates = config.goveeOnlyBulbs.filter { $0.sku.caseInsensitiveCompare(model) == .orderedSame }
            func roomName(of bulb: Bulb) -> String? { config.lamps.first { $0.bulbIDs.contains(bulb.id) }.flatMap { config.room($0.roomID)?.name } }
            if candidates.isEmpty {
                if config.homeKitLights.contains(where: { $0.homeKitID == light.homeKitID }) {
                    lines.append("\(place) → schon als eigene Lampe in Lumi")
                } else if model.caseInsensitiveCompare("H14C0") == .orderedSame {
                    let hall = config.rooms.first { room in ["flur", "eingang", "diele"].contains { room.name.lowercased().contains($0) } }
                    config.add(light: light, to: hall?.id)
                    lines.append("\(place) → keine Govee-Birne, als eigene Lampe in „\(hall?.name ?? "ohne Raum")“ aufgenommen")
                } else {
                    lines.append("\(place) → keine unverknüpfte Govee-Birne dieses Modells")
                }
                continue
            }
            var match: Bulb?
            var note = ""
            if candidates.count == 1 {
                match = candidates[0]
                note = "einzige Birne dieses Modells"
            } else {
                // Umschalten und schauen, welche Govee-Birne mitgeht.
                do {
                    let before = try await controller.refreshStates(of: candidates)
                    let wasOn = try await AppleHome.shared.state(of: light).isOn ?? false
                    try await AppleHome.shared.send(.power(!wasOn), to: light)
                    try await Task.sleep(for: .seconds(6))
                    let after = try await controller.refreshStates(of: candidates)
                    try await AppleHome.shared.send(.power(wasOn), to: light)
                    let changed = candidates.filter { before[$0.id]?.isOn != after[$0.id]?.isOn && after[$0.id]?.isOn == !wasOn }
                    if changed.count == 1 {
                        match = changed[0]
                        note = "Zustand ging mit"
                    } else if changed.isEmpty {
                        note = "keine Govee-Birne hat sich geändert, Kandidaten: " + candidates.map(\.name).joined(separator: ", ")
                    } else {
                        note = "mehrdeutig, geändert haben sich: " + changed.map(\.name).joined(separator: ", ")
                    }
                } catch {
                    note = "Abgleich nicht möglich: \(error.localizedDescription)"
                }
            }
            if let match {
                let room = roomName(of: match)
                let plausible = device.roomName == nil || room == nil || device.roomName == room
                    || (device.roomName == "Esszimmer" && room == "Wohnzimmer") || (device.roomName == "Eingang" && room == "Flur")
                config.link(goveeID: match.id, to: light)
                lines.append("\(place) → „\(match.name)“ (\(room ?? "ohne Raum")) verknüpft, \(note)\(plausible ? "" : ", Raum passt nicht!")")
            } else {
                lines.append("\(place) → offen: \(note)")
            }
        }
        HomeStore.shared.save(config)
        await MainActor.run { NotificationCenter.default.post(name: .lumiSetupChanged, object: nil) }
        for line in lines { GoveeLog.note("Debug \(index + 1) Zuordnung: \(line)") }
    }

    private static func runHomeKit(_ step: [String: Any], on bulb: Bulb, index: Int) async {
        if step["identify"] as? Bool == true {
            let started = Date.now
            do {
                try await AppleHome.shared.identify(bulb)
                GoveeLog.note("Debug \(index + 1) HomeKit Blinken ok nach \(Int(Date.now.timeIntervalSince(started) * 1000)) ms")
            } catch {
                GoveeLog.note("Debug \(index + 1) HomeKit Blinken Fehler: \(error.localizedDescription)")
            }
        }
        var commands: [BulbCommand] = []
        if let on = step["power"] as? Bool { commands.append(.power(on)) }
        if let value = step["kelvin"] as? Int { commands.append(.kelvin(value)) }
        if let value = step["rgb"] as? Int { commands.append(.rgb(value)) }
        if let value = step["brightness"] as? Int { commands.append(.brightness(value)) }
        for command in commands {
            do {
                try await AppleHome.shared.send(command, to: bulb)
                GoveeLog.note("Debug \(index + 1) HomeKit ok: \(command)")
            } catch {
                GoveeLog.note("Debug \(index + 1) HomeKit Fehler: \(command) → \(error.localizedDescription)")
            }
        }
        if step["state"] as? Bool == true {
            do {
                let state = try await AppleHome.shared.state(of: bulb)
                let raw = try await AppleHome.shared.rawValues(of: bulb)
                GoveeLog.note("Debug \(index + 1) HomeKit Zustand: an \(state.isOn.map(String.init) ?? "?"), Helligkeit \(state.brightness.map(String.init) ?? "?"), Farbe \(state.rgb.map { String(format: "%06X", $0) } ?? "-"), Kelvin \(state.kelvin.map(String.init) ?? "-"), erreichbar \(state.isOnline.map(String.init) ?? "?") | roh: Farbton \(raw.hue.map { String(Int($0)) } ?? "-"), Sättigung \(raw.saturation.map { String(Int($0)) } ?? "-"), Mired \(raw.mired.map(String.init) ?? "-")")
            } catch {
                GoveeLog.note("Debug \(index + 1) HomeKit Zustand: \(error.localizedDescription)")
            }
        }
    }

    private static func capabilities(of step: [String: Any]) -> [[String: Any]] {
        var list: [[String: Any]] = []
        if let on = step["power"] as? Bool {
            list.append(["type": "devices.capabilities.on_off", "instance": "powerSwitch", "value": on ? 1 : 0])
        }
        if let value = step["brightness"] as? Int {
            list.append(["type": "devices.capabilities.range", "instance": "brightness", "value": value])
        }
        if let value = step["kelvin"] as? Int {
            list.append(["type": "devices.capabilities.color_setting", "instance": "colorTemperatureK", "value": value])
        }
        if let segments = step["segments"] as? [Int] {
            if let rgb = step["rgb"] as? Int {
                list.append(["type": "devices.capabilities.segment_color_setting", "instance": "segmentedColorRgb",
                             "value": ["segment": segments, "rgb": rgb]])
            }
            if let brightness = step["segmentBrightness"] as? Int {
                list.append(["type": "devices.capabilities.segment_color_setting", "instance": "segmentedBrightness",
                             "value": ["segment": segments, "brightness": brightness]])
            }
        } else if let rgb = step["rgb"] as? Int {
            list.append(["type": "devices.capabilities.color_setting", "instance": "colorRgb", "value": rgb])
        }
        if let raw = step["capability"] as? [String: Any] { list.append(raw) }
        return list
    }
}
