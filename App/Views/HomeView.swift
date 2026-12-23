import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var isShowingSettings = false

    private var rooms: [Room] { model.config.rooms.filter { !model.config.lamps(in: $0.id).isEmpty } }

    var body: some View {
        NavigationStack {
            ScrollView {
                // Lazy, damit Karten außerhalb des Bildschirms nicht weiter animiert werden.
                LazyVStack(spacing: 14) {
                    header
                    if !model.config.rooms.isEmpty { SceneRow(target: .automatic).padding(.bottom, 8) }
                    if model.config.rooms.isEmpty { RoomsHint { isShowingSettings = true } }
                    ForEach(rooms) { room in
                        LightCard(name: room.name, symbol: room.symbol, target: .room(room.id))
                    }
                    if !model.unassignedLamps.isEmpty {
                        if !rooms.isEmpty { SectionTitle("Ohne Raum") }
                        LampGrid(lamps: model.unassignedLamps)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
            .background(AmbientBackground(colors: litColors))
            .navigationDestination(for: LightTarget.self) { LightDetailView(target: $0) }
            .refreshable { await model.refreshStates() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Alles aus", systemImage: "power") { model.perform(.off, on: .all) }
                        .disabled(!model.summary(of: .all).isOn)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Herz senden", systemImage: "heart.fill") { model.sendHeart() }
                        .tint(.pink)
                        .accessibilityHint("Lässt \(model.config.name(of: model.config.heartTarget)) dreimal rosa pulsieren")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Einstellungen", systemImage: "gearshape") { isShowingSettings = true }
                }
            }
            .sheet(isPresented: $isShowingSettings) { SettingsView() }
            .overlay { HeartBurst(trigger: model.heartsSent) }
            .sensoryFeedback(.impact(weight: .heavy), trigger: model.heartsSent)
        }
    }

    private var header: some View {
        let count = model.summary(of: .all).lampsOn
        return VStack(alignment: .leading, spacing: 2) {
            Text(greeting).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Text(count == 0 ? "Alles aus" : count == 1 ? "1 Lampe an" : "\(count) Lampen an")
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 6)
    }

    private var greeting: String { SceneDecor.greeting(config: model.config) }

    private var litColors: [Int] {
        rooms.map { model.summary(of: .room($0.id)) }.filter(\.isOn).map(\.displayRGB)
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.title3.bold())
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct RoomsHint: View {
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Leg zuerst deine Räume an").font(.headline)
            Text("Danach schaltest du ganze Räume in der App, im Widget und per Siri.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Räume anlegen", action: action)
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 28))
    }
}

/// Fläche, die in der Farbe des Lichts leuchtet, solange es an ist.
private struct GlowingSurface: ViewModifier {
    let summary: LightSummary

    func body(content: Content) -> some View {
        let style = LightStyle(rgb: summary.displayRGB)
        content
            .foregroundStyle(summary.isOn ? style.foreground : .primary)
            .background {
                RoundedRectangle(cornerRadius: 28)
                    .fill(summary.isOn ? AnyShapeStyle(style.gradient) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)))
                    .shadow(color: summary.isOn ? style.glow.opacity(0.45) : .clear, radius: 18, y: 8)
            }
            .animation(.smooth(duration: 0.3), value: summary)
    }
}

/// Karte für einen Raum: ein kleines Zimmer, das mit dem Licht aufwacht und einschläft.
struct LightCard: View {
    @Environment(AppModel.self) private var model
    let name: String
    let symbol: String
    let target: LightTarget

    var body: some View {
        let summary = model.summary(of: target)
        let style = LightStyle(rgb: summary.displayRGB)
        let foreground = summary.isOn ? style.foreground : .white
        VStack(spacing: 0) {
            NavigationLink(value: target) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.title3.bold()).lineLimit(2)
                    Text(summary.statusText).font(.subheadline).opacity(0.8)
                    if let timer = model.timer(for: target) {
                        TimerChip(timer: timer).padding(.top, 6)
                    }
                }
                .frame(maxWidth: 140, maxHeight: .infinity, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Öffnet Farbe, Szenen und einzelne Lampen")
            .frame(height: 132)
            if summary.isOn {
                BrightnessSlider(target: target, track: style.foreground.opacity(0.14), fill: AnyShapeStyle(.white.opacity(0.92)))
                    .frame(height: 36)
                    .overlay(alignment: .leading) {
                        Image(systemName: "sun.max.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color(rgb: 0x1C1410).opacity(0.55))
                            .padding(.leading, 12)
                            .allowsHitTesting(false)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            }
        }
        .foregroundStyle(foreground)
        .background {
            LivingScene(kind: .init(symbol: symbol), isOn: summary.isOn, rgb: summary.displayRGB,
                        decor: SceneDecor.current(config: model.config), mood: model.mood(for: target))
        }
        .overlay(alignment: .topTrailing) { PowerButton(name: name, target: target).padding(14) }
        .clipShape(.rect(cornerRadius: 30))
        // Schatten an einer festen Form dahinter, sonst rechnet iOS ihn bei jedem Bild der Zeichnung neu.
        .background {
            RoundedRectangle(cornerRadius: 30)
                .fill(summary.isOn ? style.glow : .clear)
                .shadow(color: summary.isOn ? style.glow.opacity(0.4) : .clear, radius: 18, y: 8)
        }
        .animation(.smooth(duration: 0.4), value: summary.isOn)
    }
}

struct LampGrid: View {
    @Environment(AppModel.self) private var model
    let lamps: [Lamp]
    @State private var renamedLamp: Lamp?

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14) {
            ForEach(lamps) { lamp in
                let target = LightTarget.lamp(lamp.id)
                let summary = model.summary(of: target)
                let isPlug = model.config.isPlug(lamp)
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        if isPlug {
                            PlugBuddy(isOn: summary.isOn).frame(height: 46)
                        } else {
                            HStack(spacing: -12) {
                                ForEach(0..<min(lamp.bulbIDs.count, 3), id: \.self) { _ in
                                    BulbBuddy(isOn: summary.isOn, rgb: summary.displayRGB).frame(height: 46)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        PowerButton(name: lamp.name, target: target, offColor: .secondary)
                    }
                    NavigationLink(value: target) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(lamp.name).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                            Text(summary.statusText).font(.subheadline).opacity(0.8).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(isPlug ? "Öffnet die Steckdose" : "Öffnet Farbe und Helligkeit")
                }
                .padding(16)
                .modifier(GlowingSurface(summary: summary))
                .contentShape(.contextMenuPreview, .rect(cornerRadius: 28))
                .contextMenu { Button("Umbenennen", systemImage: "pencil") { renamedLamp = lamp } }
            }
        }
        .renaming($renamedLamp)
    }
}

extension View {
    /// Fragt nach einem neuen Namen, sobald `lamp` gesetzt ist.
    func renaming(_ lamp: Binding<Lamp?>) -> some View { modifier(RenameAlert(lamp: lamp)) }
}

private struct RenameAlert: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var lamp: Lamp?
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: lamp) { if let lamp { name = lamp.name } }
            .alert("Umbenennen", isPresented: Binding { lamp != nil } set: { if !$0 { lamp = nil } }, presenting: lamp) { lamp in
                TextField("z. B. Deckenlampe", text: $name)
                Button("Abbrechen", role: .cancel) {}
                Button("Sichern") { model.update { $0.rename(lampID: lamp.id, to: name) } }
            } message: { lamp in
                Text("So heißt sie dann in Lumi und bei Siri. In \(model.config.isHomeKit(lamp) ? "Apple Home" : "der Govee-App") bleibt der Name gleich.")
            }
    }
}

private extension LightSummary {
    var statusText: String {
        if offlineBulbs > 0 {
            return lampCount == 1 && offlineBulbs == 1 ? "Nicht erreichbar" : "\(offlineBulbs) nicht erreichbar"
        }
        guard isOn else { return "Aus" }
        let level = brightness.map { ", \($0) %" } ?? ""
        return (lampCount > 1 && lampsOn < lampCount ? "\(lampsOn) von \(lampCount) an" : "An") + level
    }
}

/// Herzen steigen über den ganzen Bildschirm, wenn eins verschickt wird.
struct HeartBurst: View {
    let trigger: Int
    @State private var startedAt: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: startedAt == nil)) { timeline in
            Canvas { context, size in
                guard let startedAt else { return }
                let elapsed = timeline.date.timeIntervalSince(startedAt)
                for index in 0..<16 {
                    let i = Double(index)
                    let progress = (elapsed - i * 0.06) / 1.9
                    guard progress > 0, progress < 1 else { continue }
                    let x = size.width * (0.1 + (i * 0.37).truncatingRemainder(dividingBy: 0.8)) + sin(progress * 6 + i) * 18
                    let y = size.height * (1 - progress * 0.95)
                    let s = 10 + (i.truncatingRemainder(dividingBy: 3)) * 5
                    var heart = Path()
                    heart.move(to: CGPoint(x: x, y: y + s * 0.9))
                    heart.addCurve(to: CGPoint(x: x, y: y - s * 0.35), control1: CGPoint(x: x - s * 1.5, y: y - s * 0.1), control2: CGPoint(x: x - s * 0.7, y: y - s * 1.2))
                    heart.addCurve(to: CGPoint(x: x, y: y + s * 0.9), control1: CGPoint(x: x + s * 0.7, y: y - s * 1.2), control2: CGPoint(x: x + s * 1.5, y: y - s * 0.1))
                    let color = [Color(rgb: 0xFF4D73), Color(rgb: 0xFF8FA8), .white][index % 3]
                    context.fill(heart, with: .color(color.opacity(1 - progress)))
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
        .onChange(of: trigger) {
            guard !reduceMotion else { return }
            startedAt = .now
            Task {
                try? await Task.sleep(for: .seconds(2.8))
                startedAt = nil
            }
        }
        .accessibilityHidden(true)
    }
}
