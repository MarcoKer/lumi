import SwiftUI

/// Zeigt die Steckdosen aus Apple Home zum Übernehmen.
struct PlugPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var plugs: [AppleHome.Device]?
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
                } else if let plugs, plugs.isEmpty {
                    ContentUnavailableView(
                        "Keine Steckdose gefunden", systemImage: "powerplug",
                        description: Text("Füge sie zuerst in der Home-App von Apple hinzu. Den Code dafür findest du auf der Steckdose oder in der Anleitung.")
                    )
                } else if let plugs {
                    List(plugs) { plug in
                        let isAdded = model.config.plugs.contains { $0.id == plug.id }
                        Button { model.add(plug) } label: {
                            HStack(spacing: 14) {
                                PlugBuddy(isOn: isAdded).frame(height: 40)
                                VStack(alignment: .leading) {
                                    Text(plug.bulb.name)
                                    if let room = plug.roomName { Text(room).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                Image(systemName: isAdded ? "checkmark.circle.fill" : "plus.circle")
                                    .font(.title3)
                                    .foregroundStyle(.tint)
                            }
                        }
                        .tint(.primary)
                        .disabled(isAdded)
                        .accessibilityValue(isAdded ? "Hinzugefügt" : "")
                    }
                } else {
                    ProgressView("Apple Home wird gefragt …")
                }
            }
            .navigationTitle("Steckdosen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .task { await load() }
        }
    }

    private func load() async {
        problem = nil
        plugs = nil
        do {
            plugs = try await AppleHome.shared.devices(lights: false)
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Schalter „mit dem Raum schalten“, in der Steckdosenansicht und beim Bearbeiten.
struct PlugOptions: View {
    @Environment(AppModel.self) private var model
    let lamp: Lamp

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Mit dem Raum schalten", isOn: Binding(
                get: { lamp.joinsRoom != false },
                set: { joins in
                    var changed = lamp
                    changed.joinsRoom = joins
                    model.update { $0.save(lamp: changed) }
                }
            ))
            .font(.headline)
            Text("Eingeschaltet geht sie bei „Raum aus“ und „Alles aus“ mit aus. Lass es aus, wenn etwas dranhängt, das immer Strom braucht. Einschlaf-Timer, Aufwachlicht und Herz lassen sie immer in Ruhe.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 28))
    }
}

struct PlugEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var lamp: Lamp

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("z. B. Weihnachtsbaum", text: $lamp.name) }
                Section {
                    Picker("Raum", selection: $lamp.roomID) {
                        Text("Ohne Raum").tag(UUID?.none)
                        ForEach(model.config.rooms) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    Toggle("Mit dem Raum schalten", isOn: Binding(get: { lamp.joinsRoom != false }, set: { lamp.joinsRoom = $0 }))
                } footer: {
                    Text("Eingeschaltet geht sie bei „Raum aus“ und „Alles aus“ mit aus.")
                }
                Section {
                    Button("Aus Lumi entfernen", role: .destructive) {
                        model.update { $0.removeHomeKit(lamp) }
                        dismiss()
                    }
                } footer: {
                    Text("In Apple Home bleibt sie erhalten.")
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
                    .disabled(lamp.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
