import SwiftUI

@main
struct LumiApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { url in
                    if url.scheme == "lumi" {
                        Task.detached { await DebugCommands.run(from: url) }
                    } else {
                        model.openSetup(at: url)
                    }
                }
        }
        // iOS weckt Lumi nach einem Sonnenaufgang kurz auf, dann werden die nächsten Tage geplant.
        .backgroundTask(.urlSession(WakeUpScheduler.identifier)) {
            await WakeUpScheduler.reschedule(isForeground: false)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: Task { await model.becameActive() }
            case .background: model.movedToBackground()
            default: break
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if model.isSetUp { HomeView() } else { WelcomeView() }
        }
        .fontDesign(.rounded)
        .overlay(alignment: .bottom) {
            if let notice = model.notice {
                Label(notice, systemImage: model.noticeSymbol)
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.regularMaterial, in: .rect(cornerRadius: 20))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .onTapGesture { model.dismissNotice() }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .animation(.snappy, value: model.notice)
        .alert("Hat nicht geklappt", isPresented: $model.isShowingError, presenting: model.errorMessage) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
        .confirmationDialog(
            "Einrichtung übernehmen?", isPresented: $model.isConfirmingImport, titleVisibility: .visible
        ) {
            Button("Übernehmen") { model.importPendingSetup() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Räume, Lampen und Govee-Zugang aus der Datei ersetzen, was auf diesem iPhone eingestellt ist.")
        }
    }
}
