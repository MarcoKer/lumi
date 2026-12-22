import SwiftUI

struct LightDetailView: View {
    @Environment(AppModel.self) private var model
    let target: LightTarget
    @State private var pokedAt: Date?
    @State private var renamedLamp: Lamp?

    private static let swatches: [LightAction] =
        [.warmWhite, .white] + NamedColor.allCases.map(LightAction.color)

    var body: some View {
        let summary = model.summary(of: target)
        let style = LightStyle(rgb: summary.displayRGB)
        ScrollView {
            VStack(spacing: 18) {
                hero(summary, style: style)

                if let plug {
                    PlugOptions(lamp: plug)
                } else {
                    lightControls(summary, style: style)
                }

                if case .room(let roomID) = target {
                    SectionTitle("Lampen")
                    LampGrid(lamps: model.config.lamps(in: roomID))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(AmbientBackground(colors: summary.isOn ? [summary.displayRGB] : []))
        .navigationTitle(model.config.name(of: target))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if case .lamp(let id) = target {
                ToolbarItem(placement: .topBarTrailing) { Button("Umbenennen", systemImage: "pencil") { renamedLamp = model.config.lamp(id) } }
            }
            if plug == nil { ToolbarItem(placement: .topBarTrailing) { TimerMenu(target: target) } }
        }
        .renaming($renamedLamp)
        .task { if plug == nil { await model.loadEffects(for: target) } }
    }

    /// Die Steckdose, wenn das Ziel eine ist.
    private var plug: Lamp? {
        guard case .lamp(let id) = target, let lamp = model.config.lamp(id), model.config.isPlug(lamp) else { return nil }
        return lamp
    }

    @ViewBuilder
    private func lightControls(_ summary: LightSummary, style: LightStyle) -> some View {
        HStack(spacing: 24) {
            BrightnessSlider(
                target: target, axis: .vertical,
                track: .primary.opacity(0.08), fill: AnyShapeStyle(style.gradient)
            )
            .frame(width: 92)
            .overlay(alignment: .bottom) {
                Image(systemName: "sun.max.fill")
                    .font(.title2)
                    .foregroundStyle(summary.isOn ? style.foreground : .secondary)
                    .padding(.bottom, 18)
                    .allowsHitTesting(false)
            }
            ColorWheel(target: target)
        }
        .frame(height: 240)

        KelvinSlider(target: target)

        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 14) {
            ForEach(Self.swatches, id: \.self) { action in
                Button { model.perform(action, on: target) } label: {
                    Circle()
                        .fill(LightStyle(rgb: action.previewRGB).gradient)
                        .strokeBorder(.primary.opacity(0.08))
                        .frame(width: 50, height: 50)
                }
                .buttonStyle(.squish)
                .accessibilityLabel(action.title)
            }
        }

        SectionTitle("Szenen")
        SceneRow(target: target)

        effects(active: summary.effect)
    }

    @ViewBuilder
    private func hero(_ summary: LightSummary, style: LightStyle) -> some View {
        Group {
            if case .room(let id) = target {
                LivingScene(
                    kind: .init(symbol: model.config.room(id)?.symbol ?? ""), isOn: summary.isOn, rgb: summary.displayRGB,
                    pokedAt: pokedAt, scale: 1.45, trailing: nil, decor: SceneDecor.current(config: model.config),
                    mood: model.mood(for: target)
                )
                .frame(height: 186)
                .onTapGesture { pokedAt = .now }
                .sensoryFeedback(.impact(flexibility: .soft), trigger: pokedAt)
            } else {
                Group {
                    if plug == nil {
                        BulbBuddy(isOn: summary.isOn, rgb: summary.displayRGB)
                    } else {
                        PlugBuddy(isOn: summary.isOn)
                    }
                }
                    .frame(height: 120)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .background(summary.isOn ? AnyShapeStyle(style.gradient) : AnyShapeStyle(Color(rgb: 0x2A2758)))
            }
        }
        .overlay(alignment: .topTrailing) {
            PowerButton(name: model.config.name(of: target), target: target).padding(14)
        }
        .overlay(alignment: .topLeading) {
            if let timer = model.timer(for: target) {
                TimerChip(timer: timer).padding(16)
            }
        }
        .clipShape(.rect(cornerRadius: 32))
        .background {
            RoundedRectangle(cornerRadius: 32)
                .fill(summary.isOn ? style.glow : .clear)
                .shadow(color: summary.isOn ? style.glow.opacity(0.4) : .clear, radius: 20, y: 8)
        }
    }

    @ViewBuilder
    private func effects(active: String?) -> some View {
        let names = model.config.effectNames(for: target)
        if !names.isEmpty {
            SectionTitle("Govee-Effekte")
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(names, id: \.self) { name in
                        Button { model.perform(.effect(name), on: target) } label: {
                            Text(name)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 18)
                                .frame(height: 44)
                                .foregroundStyle(active == name ? .white : .primary)
                                .background(
                                    active == name
                                        ? AnyShapeStyle(LinearGradient(colors: [.purple, .pink, .orange], startPoint: .leading, endPoint: .trailing))
                                        : AnyShapeStyle(.primary.opacity(0.07)),
                                    in: .capsule
                                )
                        }
                        .buttonStyle(.squish)
                        .accessibilityAddTraits(active == name ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .padding(.horizontal, -16)
        }
    }
}

struct TimerChip: View {
    let timer: SleepTimer

    var body: some View {
        Label {
            Text(timerInterval: timer.start...timer.end, countsDown: true).monospacedDigit()
        } icon: {
            Image(systemName: "moon.zzz.fill")
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 10)
        .frame(height: 28)
        .foregroundStyle(Color(rgb: 0x2A2758))
        .background(.white.opacity(0.9), in: .capsule)
        .accessibilityLabel("Einschlaf-Timer läuft")
    }
}

private struct TimerMenu: View {
    @Environment(AppModel.self) private var model
    let target: LightTarget
    @State private var isChoosing = false
    /// Merkt sich die zuletzt gewählte eigene Dauer.
    @AppStorage("customTimerMinutes") private var customMinutes = 5

    var body: some View {
        Menu {
            if let timer = model.timer(for: target) {
                Button("Timer stoppen", systemImage: "xmark", role: .destructive) { model.cancelTimer(timer) }
            }
            Section("Langsam dunkler, dann aus") {
                ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                    Button("In \(minutes) Minuten") { model.startTimer(minutes: minutes, for: target) }
                }
                Button("Eigene Dauer …", systemImage: "slider.horizontal.3") { isChoosing = true }
            }
        } label: {
            Label("Einschlaf-Timer", systemImage: model.timer(for: target) == nil ? "moon.zzz" : "moon.zzz.fill")
        }
        .sheet(isPresented: $isChoosing) {
            NavigationStack {
                Picker("Dauer", selection: $customMinutes) {
                    ForEach(1...240, id: \.self) { minutes in
                        Text(minutes == 1 ? "1 Minute" : "\(minutes) Minuten").tag(minutes)
                    }
                }
                .pickerStyle(.wheel)
                .labelsHidden()
                .padding(.horizontal)
                .navigationTitle("Licht aus in")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { isChoosing = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Starten") {
                            model.startTimer(minutes: customMinutes, for: target)
                            isChoosing = false
                        }
                    }
                }
            }
            .presentationDetents([.height(300)])
            .tint(.accentColor)
        }
    }
}
