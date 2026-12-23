import SwiftUI

/// Zeigt die Lampen aus Apple Home zum Übernehmen, etwa Govee-Birnen, die per Matter dort hängen.
struct HomeLightPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var lights: [AppleHome.Device]?
    @State private var problem: String?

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
                                let isAdded = model.config.homeKitLights.contains { $0.id == light.id }
                                let twins = isAdded ? [] : model.config.twins(of: light.bulb)
                                HStack(spacing: 14) {
                                    Button { model.add(light) } label: {
                                        HStack(spacing: 14) {
                                            BulbBuddy(isOn: isAdded, rgb: ColorMath.displayRGB(kelvin: 2700)).frame(height: 40)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(light.bulb.name)
                                                Text(Self.details(of: light)).font(.caption).foregroundStyle(.secondary)
                                                if !twins.isEmpty {
                                                    Label(Self.twinHint(twins), systemImage: "eye.slash").font(.caption2).foregroundStyle(.orange)
                                                }
                                            }
                                            Spacer()
                                            Image(systemName: isAdded ? "checkmark.circle.fill" : "plus.circle")
                                                .font(.title3)
                                                .foregroundStyle(.tint)
                                        }
                                        .contentShape(.rect)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isAdded)
                                    .accessibilityValue(isAdded ? "Hinzugefügt" : "")
                                    Button("Blinken") { Task { await identify(light) } }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .accessibilityLabel("\(light.bulb.name) blinken lassen")
                                }
                            }
                        } footer: {
                            Text((hasDuplicateNames ? "Mehrere Lampen heißen gleich. Lumi zählt sie durch; mit „Blinken“ siehst du, welche gemeint ist. Eigene Namen in der Home-App helfen Siri und dem zweiten iPhone. " : "")
                                + "Lampen aus Apple Home reagieren sofort und melden Lumi, wenn jemand sie in der Home-App oder per Siri schaltet. Einschlaf-Timer und Aufwachlicht lassen sie aus, dafür müsste Lumi im Hintergrund laufen.")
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

    /// „Auch bei Govee als „Esslampe“, wird dort ausgeblendet“
    static func twinHint(_ twins: [Bulb]) -> String {
        twins.count == 1
            ? "Auch bei Govee als „\(twins[0].name)“, wird dort ausgeblendet"
            : "Bei Govee stehen \(twins.count) Birnen \(twins[0].sku), die werden dann ausgeblendet"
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
