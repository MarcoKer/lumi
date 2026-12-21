import AppIntents
import SwiftUI

/// Sätze ohne Siri ausprobieren, dazu Wege ohne App-Namen.
struct SpeechHelp: View {
    @Environment(AppModel.self) private var model
    @State private var sentence = ""
    @State private var answer: String?
    @State private var isWorking = false

    private let examples = [
        "Wohnzimmer an und wärmer", "Wohnzimmer dimmen", "Wohnzimmer auf 30 Prozent", "Wohnzimmer um 5 Prozent höher", "Mach es viel heller", "Wohnzimmer rot und Küche aus", "Alles aus außer Schlafzimmer",
        "Mir ist zu hell", "Wohnzimmer etwas bläulicher", "Farbe kräftiger", "Mach es gemütlich", "In einer Viertelstunde aus", "Was ist noch an?",
    ]

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("z. B. Wohnzimmer etwas dunkler", text: $sentence)
                        .onSubmit { run(sentence) }
                        .submitLabel(.go)
                    if isWorking { ProgressView() }
                }
                if let answer { Label(answer, systemImage: "bubble.left.fill").foregroundStyle(.secondary) }
            } header: {
                Text("Ausprobieren")
            } footer: {
                Text("Schaltet eure Lampen wirklich. Genauso versteht dich Lumi nach „Hey Siri, frag Lumi“.")
            }

            Section("Zum Beispiel") {
                ForEach(examples, id: \.self) { example in
                    Button("„\(example)“") {
                        sentence = example
                        run(example)
                    }
                    .tint(.primary)
                }
            }

            Section("Fragt Siri „Lumi oder Home“?") {
                Text("Das entscheidet Siri, keine App kann es festlegen. Sag dann „Lumi“ statt „Licht“, zum Beispiel „Lumi, Wohnzimmer dimmen“. Benutzt du Apple Home gar nicht, kannst du das Zuhause in der Home-App auch entfernen.")
            }

            Section {
                Text("1. Öffne in der Govee-App die Einstellungen der Lampe und such dort nach „Matter“. Du bekommst einen Code.")
                Text("2. Tippe in der Home-App von Apple auf „+“ und „Gerät hinzufügen“ und gib den Code ein.")
                Text("3. Leg die Lampe in einen Raum. Dann reicht „Hey Siri, Wohnzimmer rot“.")
            } header: {
                Text("Ohne „Licht“ und „Lumi“: Apple Home")
            } footer: {
                Text("Geht mit Lampen, die Matter können. Lumi steuert sie danach weiter wie bisher.\n\nHeißt ein Raum in Apple Home genauso wie in Lumi, nimmt Siri Sätze mit diesem Raum selbst an und sagt, dass dort kein Licht ist. Füge die Lampe dort hinzu oder lösche den Raum in der Home-App, wenn er leer ist.")
            }

            Section {
                Text("Leg in der Kurzbefehle-App die Aktion „Licht frei ansagen“ mit dem Satz „Wohnzimmer rot“ an und nenn den Kurzbefehl genauso.")
                ShortcutsLink().shortcutsLinkStyle(.automaticOutline)
            } header: {
                Text("Oder ein eigener Kurzbefehl")
            }
        }
        .navigationTitle("Sprachsteuerung")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func run(_ sentence: String) {
        guard !sentence.isEmpty, !isWorking else { return }
        isWorking = true
        Task {
            do {
                answer = try await SiriRunner.answer(sentence) ?? "Das habe ich nicht verstanden."
            } catch {
                answer = error.localizedDescription
            }
            isWorking = false
            model.syncStates()
        }
    }
}
