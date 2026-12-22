import SwiftUI

/// Einstellungen fürs zweite iPhone: Einrichtung weitergeben und über einen gemeinsamen Ordner abgleichen.
struct SharedFolderSection: View {
    @Environment(AppModel.self) private var model
    @State private var isPicking = false
    @State private var existing: SharedHome?
    @State private var isAskingAboutExisting = false

    var body: some View {
        Section {
            ShareLink(item: model.setupFile, preview: SharePreview("Lumi-Einrichtung")) {
                Label("Einrichtung weitergeben", systemImage: "square.and.arrow.up")
            }
            if let name = model.sync.folderName {
                LabeledContent("Gemeinsamer Ordner", value: name)
                if let problem = model.sync.problem {
                    Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                } else if let date = model.sync.lastSync {
                    Text("Zuletzt abgeglichen \(date.formatted(date: .omitted, time: .shortened))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button("Ordner trennen", role: .destructive) { model.unlinkSharedFolder() }
            } else {
                Button { isPicking = true } label: {
                    Label("Gemeinsamen Ordner wählen", systemImage: "folder.badge.person.crop")
                }
            }
            // Die Auswahl hängt an dieser Zeile, weil sie immer da ist. An einer Section zeigt iOS sie nicht.
            NavigationLink("So richtet ihr den Ordner ein") { SharedFolderHelp() }
                .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder]) { result in
                    guard case .success(let url) = result else { return }
                    Task {
                        if let found = await model.linkSharedFolder(url) {
                            existing = found
                            isAskingAboutExisting = true
                        }
                    }
                }
                .confirmationDialog("Im Ordner liegt schon eine Einrichtung", isPresented: $isAskingAboutExisting, titleVisibility: .visible,
                                    presenting: existing) { shared in
                    Button("Übernehmen") { model.adoptShared(shared) }
                    Button("Mit meiner ersetzen", role: .destructive) { model.pushSharedNow() }
                    Button("Abbrechen", role: .cancel) { model.unlinkSharedFolder() }
                } message: { shared in
                    Text("Stand \(shared.updatedAt.formatted(date: .abbreviated, time: .shortened)), \(shared.config.rooms.count) Räume und \(shared.config.lamps.count) Lampen. Übernehmen ersetzt, was auf diesem iPhone eingestellt ist.")
                }
        } header: {
            Text("Zweites iPhone")
        } footer: {
            Text("Die Datei zum Weitergeben enthält deinen Govee-Zugang, schick sie am besten per AirDrop. Mit einem gemeinsamen iCloud-Drive-Ordner bleiben danach Räume, Namen und Stimmungen auf beiden iPhones gleich.")
        }
    }
}

private struct SharedFolderHelp: View {
    var body: some View {
        List {
            Section {
                Text("Ihr legt in iCloud Drive einen Ordner an, den ihr beide seht. Lumi speichert dort eine kleine Datei mit Räumen, Lampennamen und Stimmungen. Ändert eine von euch etwas, übernimmt das andere iPhone es, sobald Lumi dort offen ist.")
            }
            Section("Einmal einrichten") {
                step(1, "In der App „Dateien“ unter iCloud Drive einen neuen Ordner anlegen, zum Beispiel „Lumi“.")
                step(2, "Den Ordner gedrückt halten, „Teilen“ wählen und oben „Zusammenarbeiten“ statt „Kopie senden“. Bei den Optionen „Änderungen erlauben“ lassen und die Einladung per Nachricht schicken.")
                step(3, "Die andere Person nimmt die Einladung an. Der Ordner erscheint bei ihr in „Dateien“ unter „Geteilt“.")
                step(4, "In Lumi auf beiden iPhones „Gemeinsamen Ordner wählen“ und diesen Ordner antippen. Das zweite iPhone übernimmt dann die Einrichtung aus dem Ordner.")
            }
            Section("Gut zu wissen") {
                Text("Der Govee-Zugang liegt nicht in der Datei. Das zweite iPhone bekommt ihn einmal über „Einrichtung weitergeben“.")
                Text("Ändern beide gleichzeitig etwas, gilt die neuere Änderung.")
                Text("Lumi liest den Ordner beim Öffnen und solange die App offen ist. Im Hintergrund wartet die Änderung, bis Lumi das nächste Mal aufgeht.")
            }
        }
        .navigationTitle("Gemeinsamer Ordner")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.bold())
                .frame(width: 26, height: 26)
                .background(.tint.opacity(0.15), in: .circle)
            Text(text)
        }
    }
}
