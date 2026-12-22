import SwiftUI

/// Waagerecht scrollende Reihe mit Lichtstimmungen, eigene zuerst.
struct SceneRow: View {
    @Environment(AppModel.self) private var model
    let target: LightTarget
    @State private var isNaming = false
    @State private var name = ""
    /// Stimmung, deren Lampen gerade einzeln eingestellt werden.
    @State private var editedMood: LightAction?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(model.scenes(for: target)) { scene in
                    tile(scene.name, symbol: scene.symbol, colors: scene.previewRGBs, action: .custom(scene.id))
                        .contextMenu {
                            Button("Lampen einzeln einstellen", systemImage: "slider.horizontal.3") { editedMood = .custom(scene.id) }
                            Button("Stimmung löschen", systemImage: "trash", role: .destructive) {
                                model.update { $0.scenes.removeAll { $0.id == scene.id } }
                            }
                        }
                }
                ForEach(PresetScene.allCases) { scene in
                    tile(scene.title, symbol: scene.symbol, colors: scene.previewRGBs, action: .preset(scene),
                         isTuned: model.config.isTuned(scene, for: target))
                        .contextMenu {
                            Button("Lampen einzeln einstellen", systemImage: "slider.horizontal.3") { editedMood = .preset(scene) }
                        }
                }
                Button { isNaming = true } label: {
                    VStack(alignment: .leading) {
                        Image(systemName: "plus").font(.title3.weight(.semibold))
                        Spacer()
                        Text("Eigene Stimmung").font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .sceneTile()
                    .background(.primary.opacity(0.07), in: .rect(cornerRadius: 22))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Legt eine eigene Stimmung an, bei der du jede Lampe einzeln einstellst")
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .padding(.horizontal, -16)
        .sheet(item: $editedMood) { SceneTuningView(mood: $0, target: target) }
        .alert("Eigene Stimmung", isPresented: $isNaming) {
            TextField("z. B. Essenszeit", text: $name)
            Button("Weiter") {
                let trimmed = name.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    let scene = model.saveScene(named: trimmed, symbol: "sparkles", for: target)
                    editedMood = .custom(scene.id)
                }
                name = ""
            }
            Button("Abbrechen", role: .cancel) { name = "" }
        } message: {
            Text("Lumi übernimmt das Licht von jetzt. Danach stellst du jede Lampe einzeln ein. Den Namen versteht auch Siri.")
        }
    }

    /// - Parameter isTuned: Zeigt an, dass Lampen hier bei dieser Stimmung etwas Eigenes machen.
    private func tile(_ title: String, symbol: String, colors: [Int], action: LightAction, isTuned: Bool = false) -> some View {
        let styles = colors.map { LightStyle(rgb: $0) }
        let foreground = styles.first?.foreground ?? .white
        return Button { model.perform(action, on: target) } label: {
            VStack(alignment: .leading) {
                Image(systemName: symbol).font(.title3)
                Spacer()
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .sceneTile()
            .foregroundStyle(foreground)
            .background(
                LinearGradient(colors: styles.map(\.glow) + (styles.count == 1 ? [styles[0].glow.opacity(0.75)] : []),
                               startPoint: .bottomLeading, endPoint: .topTrailing),
                in: .rect(cornerRadius: 22)
            )
            .overlay(alignment: .topTrailing) {
                if isTuned {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption2.weight(.bold))
                        .padding(12)
                        .accessibilityLabel("Lampen einzeln eingestellt")
                }
            }
            .contentShape(.contextMenuPreview, .rect(cornerRadius: 22))
        }
        .buttonStyle(.squish)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: model.summary(of: target).displayRGB)
    }
}

private extension View {
    func sceneTile() -> some View {
        padding(14).frame(width: 128, height: 92, alignment: .leading).contentShape(.rect(cornerRadius: 22))
    }
}

/// Gibt beim Drücken weich nach.
struct SquishButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.5), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == SquishButtonStyle {
    static var squish: SquishButtonStyle { SquishButtonStyle() }
}
