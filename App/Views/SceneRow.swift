import SwiftUI

/// Waagerecht scrollende Reihe mit Lichtstimmungen, eigene zuerst.
struct SceneRow: View {
    @Environment(AppModel.self) private var model
    let target: LightTarget
    @State private var isNaming = false
    @State private var name = ""

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(model.scenes(for: target)) { scene in
                    tile(scene.name, symbol: scene.symbol, colors: scene.previewRGBs, action: .custom(scene.id))
                        .contextMenu {
                            Button("Szene löschen", systemImage: "trash", role: .destructive) {
                                model.update { $0.scenes.removeAll { $0.id == scene.id } }
                            }
                        }
                }
                ForEach(PresetScene.allCases, id: \.self) { scene in
                    tile(scene.title, symbol: scene.symbol, colors: scene.previewRGBs, action: .preset(scene))
                }
                Button { isNaming = true } label: {
                    VStack(alignment: .leading) {
                        Image(systemName: "plus").font(.title3.weight(.semibold))
                        Spacer()
                        Text("Licht sichern").font(.subheadline.weight(.semibold))
                    }
                    .sceneTile()
                    .background(.primary.opacity(0.07), in: .rect(cornerRadius: 22))
                }
                .buttonStyle(.plain)
                .disabled(!model.summary(of: target).isOn)
                .accessibilityHint("Speichert das aktuelle Licht als eigene Szene")
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .padding(.horizontal, -16)
        .alert("Aktuelles Licht sichern", isPresented: $isNaming) {
            TextField("z. B. Spieleabend", text: $name)
            Button("Sichern") {
                let trimmed = name.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { model.saveScene(named: trimmed, symbol: "sparkles", for: target) }
                name = ""
            }
            Button("Abbrechen", role: .cancel) { name = "" }
        } message: {
            Text("Unter diesem Namen findest du die Szene hier und bei Siri.")
        }
    }

    private func tile(_ title: String, symbol: String, colors: [Int], action: LightAction) -> some View {
        let styles = colors.map { LightStyle(rgb: $0) }
        let foreground = styles.first?.foreground ?? .white
        return Button { model.perform(action, on: target) } label: {
            VStack(alignment: .leading) {
                Image(systemName: symbol).font(.title3)
                Spacer()
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .sceneTile()
            .foregroundStyle(foreground)
            .background(
                LinearGradient(colors: styles.map(\.glow) + (styles.count == 1 ? [styles[0].glow.opacity(0.75)] : []),
                               startPoint: .bottomLeading, endPoint: .topTrailing),
                in: .rect(cornerRadius: 22)
            )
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
