import SwiftUI

/// Helligkeit mit der Digital Crown, darunter Farben und Szenen.
struct WatchDetailView: View {
    @Environment(WatchModel.self) private var model
    let target: LightTarget
    @State private var crown = 50.0
    @State private var isTurning = false
    @State private var commit: Task<Void, Never>?
    /// Solange die Ansicht den Wert selbst setzt, wird nichts gesendet.
    @State private var isSyncing = true

    private static let swatches: [LightAction] =
        [.warmWhite, .white, .color(.rot), .color(.orange), .color(.gelb), .color(.gruen), .color(.blau), .color(.lila)]

    var body: some View {
        let summary = model.summary(of: target)
        let style = LightStyle(rgb: summary.displayRGB)
        let level = isTurning ? crown : Double(summary.isOn ? summary.brightness ?? 100 : 0)
        ScrollView {
            VStack(spacing: 12) {
                ZStack {
                    Circle().stroke(.white.opacity(0.15), lineWidth: 10)
                    Circle()
                        .trim(from: 0, to: level / 100)
                        .stroke(style.gradient, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text(level > 0 ? "\(Int(level)) %" : "Aus")
                            .font(.system(size: 26, weight: .bold))
                            .contentTransition(.numericText())
                        Text("Krone drehen").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 112, height: 112)
                .focusable()
                .digitalCrownRotation(
                    $crown, from: 1, through: 100, by: 1, sensitivity: .medium,
                    isContinuous: false, isHapticFeedbackEnabled: true
                )
                .onChange(of: crown) { _, value in
                    guard !isSyncing else { return }
                    isTurning = true
                    // Erst senden, wenn die Krone kurz stillsteht.
                    commit?.cancel()
                    commit = Task {
                        try? await Task.sleep(for: .milliseconds(500))
                        guard !Task.isCancelled else { return }
                        model.perform(.brightness(Int(value)), on: target)
                        isTurning = false
                    }
                }
                .onAppear {
                    crown = Double(max(1, summary.brightness ?? 50))
                    Task {
                        try? await Task.sleep(for: .milliseconds(150))
                        isSyncing = false
                    }
                }
                .accessibilityLabel("Helligkeit")
                .accessibilityValue(level > 0 ? "\(Int(level)) Prozent" : "Aus")

                Button(summary.isOn ? "Ausschalten" : "Einschalten", systemImage: "power") { model.toggle(target) }
                    .tint(summary.isOn ? .gray : .orange)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 8) {
                    ForEach(Self.swatches, id: \.self) { action in
                        Button { model.perform(action, on: target) } label: {
                            Circle().fill(LightStyle(rgb: action.previewRGB).gradient).frame(width: 34, height: 34)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(action.title)
                    }
                }

                ForEach(PresetScene.allCases, id: \.self) { scene in
                    Button { model.perform(.preset(scene), on: target) } label: {
                        Label(scene.title, systemImage: scene.symbol)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .tint(Color(rgb: scene.previewRGBs[0]))
                }
            }
        }
        .navigationTitle(model.config.name(of: target))
    }
}
