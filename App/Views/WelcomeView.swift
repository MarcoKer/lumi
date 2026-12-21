import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var apiKey = ""
    @State private var isConnecting = false
    @State private var isPickingFile = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        LivingScene(kind: .living, isOn: true, rgb: ColorMath.displayRGB(kelvin: 2700), scale: 1.3, trailing: nil,
                                    decor: SceneDecor.current(config: HomeConfig()))
                            .frame(height: 166)
                            .clipShape(.rect(cornerRadius: 28))
                        Text("Willkommen bei Lumi").font(.title.bold())
                        Text("Euer Licht, Raum für Raum.").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .listRowBackground(Color.clear)
                }

                Section {
                    SecureField("API-Key", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task {
                            isConnecting = true
                            await model.connect(apiKey: apiKey)
                            isConnecting = false
                        }
                    } label: {
                        HStack {
                            Text("Lampen verbinden")
                            if isConnecting { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(apiKey.isEmpty || isConnecting)
                } header: {
                    Text("Govee-Konto")
                } footer: {
                    Text("Den Key beantragst du kostenlos in der Govee-Home-App, in den Einstellungen unter „Apply for API Key“.")
                }

                Section {
                    Button("Einrichtung öffnen") { isPickingFile = true }
                } footer: {
                    Text("Läuft Lumi schon auf einem anderen iPhone? Schick die Einrichtung dort per AirDrop hierher.")
                }

                Section {
                    Button("Ohne Lampen ausprobieren") { model.startDemo() }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AmbientBackground(colors: [0xFF9A3D]))
            .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.lumiSetup]) { result in
                if case .success(let url) = result { model.openSetup(at: url) }
            }
        }
    }
}
