import SwiftUI

/// Anleitung für den Kurzbefehl, der die Wecker aus der Uhr-App an Lumi weitergibt.
struct ClockLinkHelp: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                if let clock = model.wakeUp.clock {
                    LabeledContent("Nächstes Aufwachen", value: model.wakeUp.nextWakeText())
                    LabeledContent("Zuletzt übernommen") {
                        Text(clock.receivedAt.formatted(Date.FormatStyle(locale: Locale(identifier: "de_DE")).weekday().hour().minute()))
                    }
                } else {
                    Label("Noch nichts vom Wecker empfangen", systemImage: "alarm")
                }
            } footer: {
                Text("Apps dürfen die Wecker der Uhr-App nicht lesen, ein Kurzbefehl schon. Du richtest ihn einmal ein. Danach übernimmt Lumi jede Änderung, sobald du die Uhr-App schließt.")
            }

            Section("1. Auslöser wählen") {
                Text("Tippe in der Kurzbefehle-App auf „+“. Siehst du „Beschreibe einen Kurzbefehl“, tippe oben auf „Bearbeiten“.")
                Text("Tippe unten auf „Automation“ und wähle weiter unten bei „Apps“ den Eintrag „App“.")
                Text("Setz bei „App“ die Uhr ein und ändere „Geöffnet“ in „Geschlossen“.")
            }

            Section("2. Wecker suchen") {
                Text("Such unten nach „Wecker“ und füge die Aktion der Uhr-App hinzu, die deine Wecker sucht.")
                Text("Tippe darin auf „Filter hinzufügen“ und stell „Ist aktiviert“ auf „Ein“.")
            }

            Section("3. An Lumi geben") {
                Text("Such nach „Aufwachlicht“ und füge „Aufwachlicht nach Wecker stellen“ hinzu.")
                Text("Tippe auf „Zeit“, dann auf „Variable auswählen“ und nimm das Ergebnis aus Schritt 2. Tippe es noch mal an und wähle „Zeit“.")
                Text("Mach dasselbe bei „Tage“ und wähle dort „Tage wiederholen“.")
            }

            Section {
                Text("Öffne die Uhr-App und schließ sie wieder. Lumi erscheint kurz und zeigt die nächste Weckzeit. Danach kommt es nur noch nach vorn, wenn du am Wecker etwas geändert hast.")
                Button("Kurzbefehle öffnen", systemImage: "arrow.up.forward.app") {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                }
            } header: {
                Text("4. Ausprobieren")
            } footer: {
                Text("Klingeln an einem Tag mehrere Wecker, zählt der erste. Haben deine Wecker verschiedene Tage, gelten sie für Lumi zusammen. Den Schlafwecker aus Health findet der Kurzbefehl nicht immer. Dein Wecker klingelt wie gewohnt, Lumi macht nur das Licht.\n\nVor iOS 27 legst du das im Bereich „Automation“ der Kurzbefehle-App an: „App“, „Uhr“, „Wird geschlossen“, „Sofort ausführen“.")
            }
        }
        .navigationTitle("iPhone-Wecker")
        .navigationBarTitleDisplayMode(.inline)
    }
}
