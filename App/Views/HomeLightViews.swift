import SwiftUI

/// Zeigt die Lampen aus Apple Home zum Übernehmen, etwa Govee-Birnen, die per Matter dort hängen.
struct HomeLightPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var lights: [AppleHome.Device]?
    @State private var problem: String?
    /// Welche Govee-Birne zu welcher Lampe aus Apple Home gehört, wenn jemand den Vorschlag ändert. Leer heißt: keine.
    @State private var twinChoices: [String: String] = [:]

    var body: some View {
        NavigationStack {
            Group {
                if let problem {
                    ContentUnavailableView {
                        Label("Kein Zugriff auf Apple Home", systemImage: "house.badge.exclamationmark")
                    } description: {
                        Text(problem)
                    } actions: {
                        Button("Noch mal versuchen") { Task { await load() } }
                    }
                } else if let lights, lights.isEmpty {
                    ContentUnavailableView(
                        "Keine Lampe gefunden", systemImage: "lightbulb.slash",
                        description: Text("Füge sie zuerst in der Home-App von Apple hinzu. Bei Govee-Lampen mit Matter steht der Code in der Govee-App in den Einstellungen der Lampe unter „Matter“.")
                    )
                } else if let lights {
                    let hasDuplicateNames = Set(lights.map(\.bulb.name)).count < lights.count
                    List {
                        Section {
                            ForEach(lights) { light in
                                HomeLightRow(light: light, choice: Binding(
                                    get: { twinChoices[light.id] ?? model.config.twins(of: light.bulb).first?.id },
                                    set: { twinChoices[light.id] = $0 ?? "" }
                                ), identify: { Task { await identify(light) } })
                            }
                        } footer: {
                            Text((hasDuplicateNames ? "Mehrere Lampen heißen gleich. Lumi zählt sie durch; mit „Blinken“ siehst du, welche gemeint ist. Eigene Namen in der Home-App helfen Siri und dem zweiten iPhone. " : "")
                                + "Ist dieselbe Lampe schon über Govee in Lumi, verknüpfe sie: Dann schaltet und hört Lumi sie über Apple Home, Govee bleibt für Aufwachlicht, Abschnitte und Effekte. Eine Lampe nur aus Apple Home reagiert ebenso sofort, macht aber bei Einschlaf-Timer und Aufwachlicht nicht mit.")
                        }
                    }
                } else {
                    ProgressView("Apple Home wird gefragt …")
                }
            }
            .navigationTitle("Lampen aus Apple Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .task { await load() }
        }
    }

    /// „Esszimmer · H14C1 · Farbe, Weißton“
    static func details(of light: AppleHome.Device) -> String {
        var abilities: [String] = []
        if light.bulb.supportsColor { abilities.append("Farbe") }
        if light.bulb.supportsKelvin { abilities.append("Weißton") }
        if abilities.isEmpty, light.bulb.supportsBrightness { abilities.append("Dimmbar") }
        if abilities.isEmpty { abilities.append("Nur an und aus") }
        return ([light.roomName, light.model].compactMap { $0 } + [abilities.joined(separator: ", ")]).joined(separator: " · ")
    }

    private func identify(_ light: AppleHome.Device) async {
        do {
            try await AppleHome.shared.identify(light.bulb)
        } catch {
            model.showNotice(error.localizedDescription)
        }
    }

    private func load() async {
        problem = nil
        lights = nil
        do {
            lights = try await AppleHome.shared.devices(lights: true)
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Eine Lampe aus Apple Home in der Liste: übernehmen, mit einer Govee-Birne verknüpfen oder blinken lassen.
private struct HomeLightRow: View {
    @Environment(AppModel.self) private var model
    let light: AppleHome.Device
    /// Govee-Birne, die dieselbe Lampe ist. `nil`: als eigene Leuchte übernehmen.
    @Binding var choice: String?
    let identify: () -> Void

    var body: some View {
        let config = model.config
        let linked = config.linked(to: light.bulb)
        let isAdded = linked != nil || config.homeKitLights.contains { $0.id == light.id }
        let candidates = config.twins(of: light.bulb)
        let chosen = candidates.first { $0.id == choice } ?? config.goveeOnlyBulbs.first { $0.id == choice }
        HStack(spacing: 14) {
            Button {
                if let chosen { model.link(light, to: chosen) } else { model.add(light) }
            } label: {
                HStack(spacing: 14) {
                    BulbBuddy(isOn: isAdded, rgb: ColorMath.displayRGB(kelvin: 2700)).frame(height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(light.bulb.name)
                        Text(HomeLightPicker.details(of: light)).font(.caption).foregroundStyle(.secondary)
                        if let linked {
                            Label("Verknüpft mit „\(linked.name)“ von Govee", systemImage: "link").font(.caption2).foregroundStyle(.secondary)
                        } else if !isAdded, let chosen {
                            Label("Dieselbe Lampe wie „\(chosen.name)“ bei Govee, wird verknüpft", systemImage: "link")
                                .font(.caption2).foregroundStyle(.orange)
                        } else if !isAdded, !candidates.isEmpty {
                            Label("Bei Govee gibt es \(candidates.count) Birnen \(candidates[0].sku), unten eine wählen", systemImage: "questionmark.circle")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                    Image(systemName: isAdded ? "checkmark.circle.fill" : chosen != nil ? "link.circle" : "plus.circle")
                        .font(.title3)
                        .foregroundStyle(.tint)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isAdded)
            .accessibilityValue(isAdded ? "Hinzugefügt" : chosen != nil ? "Wird mit \(chosen!.name) verknüpft" : "")
            Button("Blinken", action: identify)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("\(light.bulb.name) blinken lassen")
        }
        if !isAdded, !config.goveeOnlyBulbs.isEmpty {
            Picker("Bei Govee", selection: Binding(get: { chosen?.id ?? "" }, set: { choice = $0.isEmpty ? nil : $0 })) {
                Text("Keine, eigene Leuchte").tag("")
                ForEach(candidates + config.goveeOnlyBulbs.filter { bulb in !candidates.contains(bulb) }) { bulb in
                    Text("\(bulb.name) (\(bulb.sku))").tag(bulb.id)
                }
            }
            .font(.caption)
        }
    }
}
