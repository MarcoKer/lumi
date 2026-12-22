import SwiftUI

/// Legt für eine Stimmung fest, was jede Lampe macht: aus, ein eigenes Licht oder das Vorgesehene.
/// So bleibt beim Filmabend die Deckenlampe aus, während die Dekolampen leuchten, und bei „Essenszeit“ geht nur die eine Lampe an.
struct SceneTuningView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Eine fertige Stimmung (`.preset`) oder eine eigene (`.custom`).
    let mood: LightAction
    let target: LightTarget
    @State private var name = ""

    static let symbols = [
        "sparkles", "fork.knife", "popcorn.fill", "gamecontroller.fill", "party.popper.fill", "wineglass.fill",
        "birthday.cake.fill", "music.note", "book.fill", "cup.and.saucer.fill", "heart.fill", "moon.stars.fill",
    ]

    private struct Group: Identifiable {
        var id: String
        var title: String?
        var lamps: [Lamp]
    }

    private var lamps: [Lamp] { model.config.allLamps(in: target) }

    private var scene: CustomScene? {
        guard case .custom(let id) = mood else { return nil }
        return model.config.scenes.first { $0.id == id }
    }

    /// Für alle Lampen nach Räumen sortiert, sonst eine einzige Liste.
    private var groups: [Group] {
        let config = model.config
        guard config.resolve(target) == .all else { return [Group(id: "one", lamps: lamps)] }
        var groups = config.rooms.compactMap { room -> Group? in
            let own = lamps.filter { $0.roomID == room.id }
            return own.isEmpty ? nil : Group(id: room.id.uuidString, title: room.name, lamps: own)
        }
        let loose = lamps.filter { $0.roomID == nil }
        if !loose.isEmpty { groups.append(Group(id: "none", title: "Ohne Raum", lamps: loose)) }
        return groups
    }

    /// Das vorgesehene Licht jeder Lampe einer fertigen Stimmung, ohne eigene Einstellung so verteilt wie beim Schalten.
    private var planned: [UUID: PresetScene.Look] {
        guard case .preset(let scene) = mood else { return [:] }
        let config = model.config
        let lights = lamps.filter { !config.isPlug($0) }
        let plain = lights.filter { config.tuning(of: $0.id, in: scene) == nil }
        var looks = Dictionary(uniqueKeysWithValues: zip(plain.map(\.id), scene.looks(for: plain, in: config)))
        for lamp in lights where looks[lamp.id] == nil { looks[lamp.id] = scene.looks(for: [lamp], in: config).first }
        return looks
    }

    var body: some View {
        let planned = planned
        NavigationStack {
            List {
                if scene != nil { nameSection }
                ForEach(groups) { group in
                    Section {
                        ForEach(group.lamps) { lamp in
                            LampTuningRow(mood: mood, lamp: lamp, planned: planned[lamp.id])
                        }
                    } header: {
                        if let title = group.title { Text(title) }
                    }
                }
                Section {
                    if case .preset(let scene) = mood {
                        Button("Alle wieder wie vorgesehen", role: .destructive) {
                            model.update { config in
                                for lamp in lamps { config.tune(lamp.id, in: scene, to: nil) }
                            }
                        }
                        .disabled(!model.config.isTuned(scene, for: target))
                    } else if case .custom(let id) = mood {
                        Button("Stimmung löschen", role: .destructive) {
                            dismiss()
                            model.update { $0.scenes.removeAll { $0.id == id } }
                        }
                    }
                } footer: {
                    Text(footer)
                }
            }
            .navigationTitle(model.config.title(of: mood))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button { model.perform(mood, on: target) } label: {
                    Label("Ausprobieren", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal)
                .padding(.bottom, 8)
                .background(.bar)
            }
        }
        .onAppear { name = scene?.name ?? "" }
        .onDisappear(perform: commitName)
    }

    private var footer: String {
        switch mood {
        case .preset(let scene):
            "„Wie vorgesehen“ ist das Licht, das Lumi für „\(scene.title)“ ausgesucht hat. Was du hier festlegst, gilt auch, wenn Siri oder das Widget die Stimmung einschaltet."
        default:
            "„Bleibt so“ heißt, die Stimmung lässt diese Lampe in Ruhe. Du findest sie hier und bei Siri unter ihrem Namen."
        }
    }

    private var nameSection: some View {
        Section("Name und Symbol") {
            TextField("z. B. Essenszeit", text: $name)
                .submitLabel(.done)
                .onSubmit(commitName)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 10) {
                ForEach(Self.symbols, id: \.self) { symbol in
                    let isChosen = scene?.symbol == symbol
                    Button {
                        update { $0.symbol = symbol }
                    } label: {
                        Image(systemName: symbol)
                            .font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .foregroundStyle(isChosen ? Color.white : .primary)
                            .background(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.07)), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func commitName() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard let scene, !trimmed.isEmpty, trimmed != scene.name else { return }
        update { $0.name = trimmed }
    }

    private func update(_ change: (inout CustomScene) -> Void) {
        guard case .custom(let id) = mood else { return }
        model.update { config in
            if let index = config.scenes.firstIndex(where: { $0.id == id }) { change(&config.scenes[index]) }
        }
    }
}

private struct LampTuningRow: View {
    @Environment(AppModel.self) private var model
    let mood: LightAction
    let lamp: Lamp
    /// Was eine fertige Stimmung für diese Lampe vorsieht. Bei eigenen Stimmungen und Steckdosen `nil`.
    let planned: PresetScene.Look?
    @State private var brightness = 50.0

    private enum Choice: Hashable { case planned, off, custom }

    private static let tones: [BulbCommand] =
        [.kelvin(2200), .kelvin(2700), .kelvin(4000), .kelvin(6500)] + NamedColor.allCases.map { .rgb($0.rgb) }

    private var isPlug: Bool { model.config.isPlug(lamp) }
    private var isPreset: Bool { if case .preset = mood { true } else { false } }
    private var look: LampLook? { model.config.look(of: lamp, in: mood) }
    private var choice: Choice { look.map { $0.isOn ? .custom : .off } ?? .planned }
    /// Das Licht, das die Lampe in dieser Stimmung bekommt, fürs Farbfeld.
    private var shown: LampLook? { look ?? planned.map(LampLook.init) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Circle()
                    .fill(shown?.isOn == true && !isPlug
                          ? AnyShapeStyle(LightStyle(rgb: shown?.displayRGB ?? 0xFFFFFF).gradient) : AnyShapeStyle(Color(.systemFill)))
                    .frame(width: 30, height: 30)
                    .overlay {
                        if isPlug { Image(systemName: "poweroutlet.type.f.fill").font(.caption).foregroundStyle(.secondary) }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(lamp.name).font(.headline)
                    Text(description).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Picker("Was \(lamp.name) macht", selection: Binding(get: { choice }, set: choose)) {
                Text(isPreset ? "Wie vorgesehen" : "Bleibt so").tag(Choice.planned)
                Text("Aus").tag(Choice.off)
                Text(isPlug || !isPreset ? "An" : "Eigenes Licht").tag(Choice.custom)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if let look, look.isOn, !isPlug { lightControls(look) }
        }
        .padding(.vertical, 6)
        .onAppear { brightness = Double(look?.brightness ?? planned?.brightness ?? 50) }
        .onChange(of: look?.brightness) { if let value = look?.brightness { brightness = Double(value) } }
    }

    private var description: String {
        guard let shown else { return isPreset ? "Wird nicht geschaltet" : "Bleibt, wie sie gerade ist" }
        guard shown.isOn else { return "Geht aus" }
        if isPlug { return "Geht an" }
        return (choice == .planned ? "Wie vorgesehen: " : "") + "\(Self.name(of: shown.tone)), \(shown.brightness) %"
    }

    @ViewBuilder
    private func lightControls(_ look: LampLook) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.min").foregroundStyle(.secondary)
            Slider(value: $brightness, in: 1...100, step: 1) { editing in
                if !editing { save { $0.brightness = Int(brightness) } }
            }
            .accessibilityLabel("Helligkeit")
            Image(systemName: "sun.max.fill").foregroundStyle(.secondary)
            Text("\(Int(brightness)) %")
                .font(.subheadline.monospacedDigit())
                .frame(width: 46, alignment: .trailing)
        }
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(Self.tones, id: \.self) { tone in
                    let isChosen = tone == look.tone
                    Button { save { $0 = LampLook(.init(tone: tone, brightness: $0.brightness)) } } label: {
                        Circle()
                            .fill(LightStyle(rgb: ColorMath.displayRGB(of: tone)).gradient)
                            .strokeBorder(isChosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.08)), lineWidth: isChosen ? 3 : 1)
                            .frame(width: 38, height: 38)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Self.name(of: tone))
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        Button("Aktuelles Licht übernehmen", systemImage: "wand.and.stars") {
            if let current = LampLook(current: model.states[lamp.bulbIDs.first ?? ""]) { set(current) }
        }
        .font(.subheadline)
        .disabled(!model.summary(of: .lamp(lamp.id)).isOn)
    }

    private func choose(_ choice: Choice) {
        switch choice {
        case .planned: set(nil)
        case .off: set(.off)
        // Fängt mit dem vorgesehenen Licht an, sonst mit dem von jetzt. Das lässt sich dann anpassen.
        case .custom: set(planned.map(LampLook.init) ?? LampLook(current: model.states[lamp.bulbIDs.first ?? ""]) ?? LampLook())
        }
    }

    private func set(_ look: LampLook?) { model.update { $0.set(look, for: lamp, in: mood) } }

    private func save(_ change: (inout LampLook) -> Void) {
        guard var look else { return }
        change(&look)
        set(look)
    }

    static func name(of tone: BulbCommand) -> String {
        switch tone {
        case .kelvin(let value): value < 2500 ? "Kerzenlicht" : value < 3300 ? "Warmweiß" : value < 5000 ? "Weiß" : "Kaltweiß"
        case .rgb(let value) where ColorMath.hueSaturation(value).saturation < 0.15: "Weiß"
        case .rgb(let value): NamedColor.nearest(to: value).title.capitalized(with: Locale(identifier: "de_DE"))
        default: "Licht"
        }
    }
}
