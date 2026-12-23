import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingReset = false
    @State private var isReloading = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { RoomsEditor() } label: {
                        LabeledContent("Räume", value: "\(model.config.rooms.count)")
                    }
                    NavigationLink { LampsEditor() } label: {
                        LabeledContent("Lampen", value: "\(model.config.lamps.count)")
                    }
                } footer: {
                    Text("Unter Lampen fasst du mehrere Birnen zu einer Lampe zusammen und ordnest sie einem Raum zu.")
                }

                SiriSection()
                HomeScenesSection()
                LiveWidgetSection()
                HomeAutomationsSection()
                WakeUpSection()
                CoffeeSection()
                PersonalSection()

                SharedFolderSection()

                Section("Govee") {
                    if model.config.isDemo {
                        Text("Du nutzt gerade Beispiellampen.").foregroundStyle(.secondary)
                    } else {
                        Button {
                            Task {
                                isReloading = true
                                await model.reloadBulbs()
                                isReloading = false
                            }
                        } label: {
                            HStack {
                                Text("Neue Birnen suchen")
                                if isReloading { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(isReloading)
                        LocalControlRow()
                        NavigationLink("Govee-Protokoll") { GoveeLogView() }
                    }
                    Button(model.config.isDemo ? "Eigene Lampen verbinden" : "Lumi zurücksetzen", role: model.config.isDemo ? nil : .destructive) {
                        isConfirmingReset = true
                    }
                    .confirmationDialog("Alle Räume, Lampen und der Govee-Zugang werden von diesem iPhone gelöscht.",
                                        isPresented: $isConfirmingReset, titleVisibility: .visible) {
                        Button("Zurücksetzen", role: .destructive) {
                            model.reset()
                            dismiss()
                        }
                    }
                }
            }
            .tint(.accentColor)
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
    }
}

private struct PersonalSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            Picker("Herz geht an", selection: Binding(
                get: { model.config.heartTarget.id },
                set: { id in model.update { $0.heartTargetID = id } }
            )) {
                ForEach(model.config.rooms) { Text($0.name).tag(LightTarget.room($0.id).id) }
                Text("Alle Lampen").tag(LightTarget.all.id)
            }
            Picker("Haustier", selection: Binding(get: { model.config.pet }, set: { pet in model.update { $0.pet = pet } })) {
                ForEach(HomeConfig.Pet.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Toggle("Jahrestag", isOn: Binding(
                get: { model.config.anniversary != nil },
                set: { on in model.update { $0.anniversary = on ? ($0.anniversary ?? .now) : nil } }
            ))
            if let date = model.config.anniversary {
                DatePicker("Datum", selection: Binding(get: { date }, set: { new in model.update { $0.anniversary = new } }),
                           displayedComponents: .date)
            }
        } header: {
            Text("Ihr zwei")
        } footer: {
            Text("Das Herz lässt die Lampe dreimal rosa pulsieren, auch von unterwegs. Am Jahrestag schmücken Herzen eure Zimmer.")
        }
    }
}

private struct WakeUpSection: View {
    @Environment(AppModel.self) private var model
    private static let days = [(2, "Mo"), (3, "Di"), (4, "Mi"), (5, "Do"), (6, "Fr"), (7, "Sa"), (1, "So")]

    var body: some View {
        let alarm = model.wakeUp
        Section {
            Toggle("Aufwachlicht", isOn: Binding(get: { alarm.isOn }, set: { on in model.updateWakeUp { $0.isOn = on } }))
            if alarm.isOn {
                Picker("Weckzeit", selection: Binding(get: { alarm.usesClock }, set: { on in model.updateWakeUp { $0.followsClock = on } })) {
                    Text("Selbst einstellen").tag(false)
                    Text("Wie iPhone-Wecker").tag(true)
                }
            }
            if alarm.isOn, alarm.usesClock {
                LabeledContent("Nächstes Aufwachen", value: alarm.clock == nil ? "Noch nicht verbunden" : alarm.nextWakeText())
                NavigationLink(alarm.clock == nil ? "iPhone-Wecker verbinden" : "Verbindung mit dem Wecker") { ClockLinkHelp() }
            } else if alarm.isOn {
                DatePicker("Hell um", selection: Binding(
                    get: { Calendar.current.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: .now) ?? .now },
                    set: { date in
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                        model.updateWakeUp { $0.hour = parts.hour ?? 7; $0.minute = parts.minute ?? 0 }
                    }
                ), displayedComponents: .hourAndMinute)
                HStack(spacing: 6) {
                    ForEach(Self.days, id: \.0) { day, label in
                        let isOn = alarm.weekdays.contains(day)
                        Button(label) { model.updateWakeUp { $0.weekdays.formSymmetricDifference([day]) } }
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .foregroundStyle(isOn ? .white : .primary)
                            .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary), in: .capsule)
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
            if alarm.isOn {
                Picker("Raum", selection: Binding(
                    get: { model.wakeUpTarget().id },
                    set: { id in model.updateWakeUp { $0.targetID = id } }
                )) {
                    ForEach(model.config.rooms) { Text($0.name).tag(LightTarget.room($0.id).id) }
                    Text("Alle Lampen").tag(LightTarget.all.id)
                }
                Picker("Sonnenaufgang", selection: Binding(get: { alarm.minutes }, set: { m in model.updateWakeUp { $0.minutes = m } })) {
                    ForEach([10, 20, 30, 40], id: \.self) { Text("\($0) Minuten").tag($0) }
                }
                Picker("Hell bis", selection: Binding(get: { alarm.peak }, set: { p in model.updateWakeUp { $0.brightness = p } })) {
                    ForEach([5, 10, 15, 20, 30, 50, 100], id: \.self) { Text("\($0) %").tag($0) }
                }
                TrialRow()
            }
        } header: {
            Text("Aufwachlicht")
        } footer: {
            Text("Wird in kleinen Schritten gleichmäßig hell, in warmem Gelb wie bei „Alltag“. Eine Stehlampe mit Abschnitten macht den Anfang allein und füllt sich von unten nach oben, die anderen Leuchten kommen gegen Ende dazu, Birne für Birne. Schaltest du die Lampe selbst, endet der Verlauf. iOS schickt die Befehle, auch bei gesperrtem iPhone. Lumi dafür nicht im App-Umschalter wegwischen. Lampen aus Apple Home machen nicht mit.")
        }
    }
}

/// Der Probelauf-Knopf zeigt, dass er gedrückt wurde, und zählt dann mit.
private struct TrialRow: View {
    @Environment(AppModel.self) private var model
    @State private var taps = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let end = WakeUpScheduler.trialEnd {
                // Der Verlauf dauert 120 Sekunden, danach bleiben 10 Sekunden Reserve.
                let start = end.addingTimeInterval(-130), finish = end.addingTimeInterval(-10)
                Button {
                    taps += 1
                    model.cancelTrialWakeUp()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        if context.date < start {
                            Label("Probelauf beginnt in \(Int(start.timeIntervalSince(context.date).rounded(.up))) Sekunden", systemImage: "sunrise")
                        } else {
                            Label("Probelauf läuft, noch \(Self.remaining(finish.timeIntervalSince(context.date)))", systemImage: "sunrise.fill")
                        }
                        if let note = model.trialNote { Text(note).font(.footnote) }
                        Text("Tippen zum Abbrechen").font(.footnote).foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.orange)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Probelauf abbrechen")
            } else {
                Button("Probelauf: in 10 Sekunden, 2 Minuten lang") {
                    taps += 1
                    model.trialWakeUp()
                }
            }
        }
        .sensoryFeedback(.impact, trigger: taps)
    }

    private static func remaining(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return total >= 60 ? String(format: "%d:%02d Minuten", total / 60, total % 60) : "\(total) Sekunden"
    }
}

/// Lumi bleibt im Hintergrund wach, damit das Widget auch nach Siri- oder Home-Befehlen stimmt.
private struct LiveWidgetSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            Toggle("Widget live halten (mehr Akku)", isOn: Binding(get: { model.keepsWidgetLive }, set: { model.setKeepsWidgetLive($0) }))
        } header: {
            Text("Widget")
        } footer: {
            Text("Lumi bleibt im Hintergrund wach wie eine Musik-App (stumme Tonspur) und fragt die Lampen weiter ab: im WLAN alle 10 Sekunden, über die Cloud alle 3 Minuten. Das Widget stimmt dann auch nach Siri- oder Home-Befehlen binnen Sekunden. Kostet grob 5 bis 10 Prozent Akku am Tag. Apple Home ist im Hintergrund gesperrt, gefragt werden die Lampen bei Govee; Lampen, die dort offline sind, bleiben aus. Nach einem Neustart des iPhones einmal Lumi öffnen.")
        }
    }
}

/// Lumis Stimmungen als Szenen in Apple Home, damit Siri sie ohne „Lumi“ versteht.
private struct HomeScenesSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let hasHomeLamps = model.config.lights.contains(where: \.usesHomeKit)
        if hasHomeLamps || model.exportsHomeScenes {
            Section {
                Toggle("Stimmungen als Szenen in Apple Home", isOn: Binding(get: { model.exportsHomeScenes }, set: { model.setExportsHomeScenes($0) }))
                if model.exportsHomeScenes {
                    let names = model.homeSceneNames.isEmpty ? model.wantedHomeScenes.map(\.name) : model.homeSceneNames
                    if let problem = model.homeScenesProblem {
                        Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                    } else if names.isEmpty {
                        Text("Noch keine Szene: Erst Lampen aus Apple Home in Räume legen.").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text(names.map { "„Hey Siri, \($0)“" }.joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Szenen in Apple Home")
            } footer: {
                Text("Legt für jeden Raum mit Lampen aus Apple Home die Szenen Alltag, Gemütlich, Filmabend, Romantisch und Nachtlicht in der Home-App an, dazu eure eigenen Stimmungen, und hält sie aktuell. Siri versteht sie dann ohne „Lumi“, und Home-Automationen können sie schalten, etwa wenn der Fernseher angeht. Govee-Effekte und Stehlampen-Abschnitte gibt es dort nicht. Nur auf einem iPhone einschalten.")
            }
        }
    }
}

private struct SiriSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let room = model.config.rooms.first?.name ?? "Wohnzimmer"
        Section {
            Text("„Hey Siri, Licht aus“")
            Text("„Hey Siri, Licht im \(room) aus“")
            Text("„Hey Siri, mach das Licht im \(room) an und wärmer“")
            Text("„Hey Siri, Licht im \(room) dimmen“")
            Text("„Hey Siri, frag Lumi“, dann frei sprechen")
            NavigationLink("Sätze ausprobieren und Tipps") { SpeechHelp() }
            Picker("Ohne Raum gilt", selection: Binding(
                get: { model.config.siriRoomID },
                set: { id in model.update { $0.siriRoomID = id } }
            )) {
                Text("Alle Lampen").tag(UUID?.none)
                ForEach(model.config.rooms) { Text($0.name).tag(UUID?.some($0.id)) }
            }
        } header: {
            Text("Siri")
        } footer: {
            Text("Statt „Licht“ geht auch „Lumi“. Eins davon muss als eigenes Wort im Satz stehen, damit Siri weiß, welche App gemeint ist. „\(room)licht“ reicht dafür nicht. Ohne Raum ändern Farbe und Helligkeit nur Lampen, die gerade an sind.")
        }
    }
}

struct RoomsEditor: View {
    @Environment(AppModel.self) private var model
    @State private var editedRoom: Room?

    var body: some View {
        List {
            Section {
                ForEach(model.config.rooms) { room in
                    Button { editedRoom = room } label: {
                        HStack {
                            Label(room.name, systemImage: room.symbol)
                            Spacer()
                            Text("\(model.config.lamps(in: room.id).count) Lampen").foregroundStyle(.secondary)
                        }
                    }
                    .tint(.primary)
                }
                .onDelete { offsets in
                    let ids = offsets.map { model.config.rooms[$0].id }
                    model.update { config in ids.forEach { config.delete(roomID: $0) } }
                }
                .onMove { from, to in model.update { $0.rooms.move(fromOffsets: from, toOffset: to) } }
                Button("Raum hinzufügen", systemImage: "plus") { editedRoom = Room(name: "") }
            } footer: {
                Text("Die Reihenfolge gilt auch im Widget. Klein und mittel zeigen die ersten vier Räume, das große acht.")
            }
        }
        .navigationTitle("Räume")
        .toolbar { EditButton() }
        .sheet(item: $editedRoom) { RoomEditor(room: $0) }
    }
}

private struct RoomEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var room: Room
    @State private var lampIDs: Set<UUID> = []

    private static let symbols = [
        "sofa.fill", "bed.double.fill", "fork.knife", "shower.fill", "desktopcomputer",
        "door.left.hand.closed", "figure.and.child.holdinghands", "washer.fill", "tree.fill", "lightbulb.fill",
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("z. B. Wohnzimmer", text: $room.name) }
                Section("Symbol") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 12) {
                        ForEach(Self.symbols, id: \.self) { symbol in
                            Button { room.symbol = symbol } label: {
                                Image(systemName: symbol)
                                    .frame(width: 44, height: 44)
                                    .foregroundStyle(room.symbol == symbol ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                                    .background(room.symbol == symbol ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary), in: .circle)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(room.symbol == symbol ? .isSelected : [])
                        }
                    }
                }
                Section("Lampen in diesem Raum") {
                    ForEach(model.config.lamps) { lamp in
                        CheckRow(isOn: lampIDs.contains(lamp.id)) { lampIDs.formSymmetricDifference([lamp.id]) } label: {
                            Text(lamp.name)
                            if let other = model.config.room(lamp.roomID), other.id != room.id {
                                Text("Jetzt in \(other.name)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                let others = model.config.rooms.filter { $0.id != room.id }
                if !others.isEmpty {
                    Section {
                        Picker("Im selben Zimmer wie", selection: Binding(
                            get: { room.sharesSpaceWith ?? model.config.partnerRoom(of: room.id)?.id },
                            set: { room.sharesSpaceWith = $0 }
                        )) {
                            Text("Kein anderer Raum").tag(UUID?.none)
                            ForEach(others) { Text($0.name).tag(UUID?.some($0.id)) }
                        }
                    } header: {
                        Text("Offener Raum")
                    } footer: {
                        Text("Für Ess- und Wohnbereich in einem Zimmer. Beim Filmabend geht das Licht nebenan aus, bei Essenszeit bleibt die Decke nebenan dunkel und die übrigen Lampen dort glimmen warm.")
                    }
                }
            }
            .navigationTitle(room.name.isEmpty ? "Neuer Raum" : room.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern", action: save).disabled(room.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { lampIDs = Set(model.config.lamps(in: room.id).map(\.id)) }
        }
    }

    private func save() {
        room.name = room.name.trimmingCharacters(in: .whitespaces)
        model.update { config in
            if let index = config.rooms.firstIndex(where: { $0.id == room.id }) {
                config.rooms[index] = room
            } else {
                config.rooms.append(room)
            }
            for index in config.lamps.indices {
                if lampIDs.contains(config.lamps[index].id) {
                    config.lamps[index].roomID = room.id
                } else if config.lamps[index].roomID == room.id {
                    config.lamps[index].roomID = nil
                }
            }
        }
        dismiss()
    }
}

struct LampsEditor: View {
    @Environment(AppModel.self) private var model
    @State private var editedLamp: Lamp?
    @State private var isAddingPlug = false
    @State private var isAddingLight = false

    var body: some View {
        List {
            Section {
                ForEach(model.config.lamps) { lamp in
                    Button { editedLamp = lamp } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(lamp.name)
                                Text(model.config.room(lamp.roomID)?.name ?? "Ohne Raum")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(Self.kind(of: lamp, in: model.config)).foregroundStyle(.secondary)
                        }
                    }
                    .tint(.primary)
                }
            } footer: {
                Text("Tippe eine Lampe an, um sie umzubenennen oder weitere Birnen dazuzunehmen.")
            }
            Section {
                Button("Lampe aus Apple Home", systemImage: "lightbulb.led.fill") { isAddingLight = true }
                Button("Steckdose aus Apple Home", systemImage: "powerplug.fill") { isAddingPlug = true }
            } footer: {
                Text("Für Lampen und Steckdosen, die du schon in der Home-App von Apple hast, etwa Govee-Birnen mit Matter. Sie reagieren sofort, und Lumi sieht, was die Home-App oder Siri schaltet. Im Widget schaltet Lumi sie über die App, weil Apple HomeKit dort nicht zulässt.")
            }
            if !model.config.hiddenBulbs.isEmpty {
                Section {
                    ForEach(model.config.hiddenBulbs) { bulb in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(bulb.name)
                                Text(bulb.sku).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Wieder zeigen") { model.update { $0.unhide(bulb) } }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                } header: {
                    Text("Ausgeblendete Govee-Birnen")
                } footer: {
                    Text("Dieselben Birnen laufen über Apple Home. Hier tauchen sie nicht doppelt auf.")
                }
            }
        }
        .navigationTitle("Lampen")
        .sheet(item: $editedLamp) { lamp in
            if model.config.isPlug(lamp) { PlugEditor(lamp: lamp) } else { LampEditor(lamp: lamp) }
        }
        .sheet(isPresented: $isAddingPlug) { PlugPicker() }
        .sheet(isPresented: $isAddingLight) { HomeLightPicker() }
    }

    /// „Steckdose“, „1 Birne · Apple Home“, „2 Birnen · Govee + Apple Home“
    static func kind(of lamp: Lamp, in config: HomeConfig) -> String {
        if config.isPlug(lamp) { return "Steckdose" }
        let count = lamp.bulbIDs.count == 1 ? "1 Birne" : "\(lamp.bulbIDs.count) Birnen"
        if config.isHomeKit(lamp) { return "\(count) · Apple Home" }
        return config.bulbs(of: lamp).contains { $0.homeKit != nil } ? "\(count) · Govee + Apple Home" : count
    }
}

private struct LampEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var lamp: Lamp

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("z. B. Deckenlampe", text: $lamp.name) }
                Section {
                    Picker("Raum", selection: $lamp.roomID) {
                        Text("Ohne Raum").tag(UUID?.none)
                        ForEach(model.config.rooms) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                }
                if let reported = model.config.bulbs(of: lamp).compactMap(\.segments).max() {
                    Section {
                        Stepper("Abschnitte: \(lamp.segments ?? reported)", value: Binding(
                            get: { lamp.segments ?? reported },
                            set: { lamp.segments = $0 == reported ? nil : $0 }
                        ), in: 2...reported)
                    } footer: {
                        Text("Govee meldet \(reported) einzeln schaltbare Abschnitte, oft hat die Lampe weniger. Beim Aufwachlicht geht ein Abschnitt nach dem anderen an, von unten nach oben; zählt beim Probelauf nach, wie viele es wirklich sind.")
                    }
                }
                Section {
                    ForEach(model.config.lights) { bulb in
                        HStack {
                            CheckRow(isOn: lamp.bulbIDs.contains(bulb.id)) { toggle(bulb) } label: {
                                Text(bulb.name)
                                if let other = owner(of: bulb) {
                                    Text("Jetzt in \(other.name)").font(.caption).foregroundStyle(.secondary)
                                } else if bulb.isHomeKit {
                                    Text("Apple Home").font(.caption).foregroundStyle(.secondary)
                                } else if let link = bulb.homeKit {
                                    Text("Govee, in Apple Home „\(link.name)“").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Button("Blinken") { Task { await model.identify(bulb) } }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .accessibilityLabel("\(bulb.name) blinken lassen")
                        }
                    }
                } header: {
                    Text("Birnen in dieser Lampe")
                } footer: {
                    Text("„Blinken“ schaltet die Birne kurz um, damit du siehst, welche es ist.")
                }
                if model.config.isHomeKit(lamp) {
                    Section {
                        Button("Aus Lumi entfernen", role: .destructive) {
                            model.update { $0.removeHomeKit(lamp) }
                            dismiss()
                        }
                    } footer: {
                        Text("In Apple Home bleibt die Lampe erhalten.")
                    }
                } else if lamp.bulbIDs.allSatisfy({ id in model.config.goveeBulbs.contains { $0.id == id } }) {
                    let linked = model.config.bulbs(of: lamp).filter { $0.homeKit != nil }
                    if !linked.isEmpty {
                        Section {
                            ForEach(linked) { bulb in
                                Button("Verknüpfung mit Apple Home lösen: \(bulb.name)") { model.unlink(bulb) }
                            }
                        } footer: {
                            Text("Verknüpft schaltet und hört Lumi die Birne über Apple Home, Govee bleibt für Aufwachlicht, Abschnitte und Effekte. Gelöst läuft wieder alles über Govee.")
                        }
                    }
                    if !model.config.homeKitLights.isEmpty {
                        Section {
                            Button("Bei Govee ausblenden") {
                                model.update { $0.hide(bulbIDs: lamp.bulbIDs) }
                                dismiss()
                            }
                        } footer: {
                            Text("Wenn du dieselbe Birne als eigene Lampe aus Apple Home hast. Unter „Ausgeblendete Govee-Birnen“ holst du sie zurück.")
                        }
                    }
                }
            }
            .navigationTitle(lamp.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        lamp.name = lamp.name.trimmingCharacters(in: .whitespaces)
                        model.update { $0.save(lamp: lamp) }
                        dismiss()
                    }
                    .disabled(lamp.name.trimmingCharacters(in: .whitespaces).isEmpty || lamp.bulbIDs.isEmpty)
                }
            }
        }
    }

    /// Andere Lampe mit mehreren Birnen, aus der diese Birne herausgelöst würde.
    private func owner(of bulb: Bulb) -> Lamp? {
        model.config.lamps.first { $0.id != lamp.id && $0.bulbIDs.count > 1 && $0.bulbIDs.contains(bulb.id) }
    }

    private func toggle(_ bulb: Bulb) {
        if lamp.bulbIDs.contains(bulb.id) {
            lamp.bulbIDs.removeAll { $0 == bulb.id }
        } else {
            lamp.bulbIDs.append(bulb.id)
        }
    }
}

private struct CheckRow<Label: View>: View {
    let isOn: Bool
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading) { label }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Die letzten Anfragen an Govee und deren Antworten, ohne API-Key.
private struct GoveeLogView: View {
    @State private var text = GoveeLog.read()

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "Noch nichts aufgezeichnet." : text)
                .font(.caption2.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle("Govee-Protokoll")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: text)
            Button("Neu laden", systemImage: "arrow.clockwise") { text = GoveeLog.read() }
        }
    }
}

/// Zeigt, wie viele Lampen lokal im WLAN erreichbar sind, und sucht neu.
private struct LocalControlRow: View {
    @Environment(AppModel.self) private var model
    @State private var isSearching = false

    var body: some View {
        Button {
            Task {
                isSearching = true
                await model.discoverLocal()
                isSearching = false
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Schnell im WLAN: \(model.localBulbs) von \(model.config.goveeBulbs.count)")
                    if isSearching { Spacer(); ProgressView() }
                }
                Text("Lokal reagieren Lampen sofort statt nach 2 bis 3 Sekunden. Dafür in der Govee-App bei jeder Lampe „LAN-Steuerung“ einschalten, dann hier tippen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .tint(.primary)
        .disabled(isSearching)
    }
}
