import SwiftUI

@main
struct LumiWatchApp: App {
    @State private var model = WatchModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environment(model)
                .fontDesign(.rounded)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard phase == .active else { return }
            Task { await model.refresh() }
        }
    }
}

struct WatchHomeView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Group {
                if model.isSetUp {
                    ScrollView {
                        VStack(spacing: 8) {
                            HStack(spacing: 8) {
                                Button { model.sendHeart() } label: {
                                    Label("Herz", systemImage: "heart.fill")
                                }
                                .tint(.pink)
                                Button { model.perform(.off, on: .all) } label: {
                                    Label("Alles aus", systemImage: "power")
                                }
                                .disabled(!model.summary(of: .all).isOn)
                            }
                            .labelStyle(.iconOnly)
                            .font(.title3)
                            ForEach(model.rooms) { room in
                                RoomTile(name: room.name, kind: .init(symbol: room.symbol), target: .room(room.id))
                            }
                            ForEach(model.config.lamps(in: nil)) { lamp in
                                RoomTile(name: lamp.name, kind: .plant, target: .lamp(lamp.id))
                            }
                        }
                    }
                    .navigationDestination(for: LightTarget.self) { WatchDetailView(target: $0) }
                } else {
                    ContentUnavailableView(
                        "Öffne Lumi auf dem iPhone", systemImage: "iphone",
                        description: Text("Räume und Lampen kommen dann von selbst auf die Uhr.")
                    )
                }
            }
            .navigationTitle("Lumi")
            .sensoryFeedback(.success, trigger: model.heartsSent)
            .alert("Hat nicht geklappt", isPresented: Binding(
                get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
        }
    }
}

/// Raum als kleines Zimmer. Tippen schaltet, die drei Punkte öffnen Helligkeit und Farbe.
private struct RoomTile: View {
    @Environment(WatchModel.self) private var model
    let name: String
    let kind: RoomScene.Kind
    let target: LightTarget

    var body: some View {
        let summary = model.summary(of: target)
        let foreground = summary.isOn ? LightStyle(rgb: summary.displayRGB).foreground : .white
        RoomScene(kind: kind, lit: summary.isOn ? 1 : 0, rgb: summary.displayRGB, scale: 0.6, trailing: nil, decor: model.decor)
            .animation(.easeInOut(duration: 0.5), value: summary.isOn)
            .frame(height: 98)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(status(summary)).font(.system(size: 12)).opacity(0.8)
                }
                .foregroundStyle(foreground)
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            }
            .overlay(alignment: .topTrailing) {
                NavigationLink(value: target) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 30, height: 30)
                        .foregroundStyle(foreground)
                        .background(foreground.opacity(0.18), in: .circle)
                }
                .buttonStyle(.plain)
                .padding(6)
                .accessibilityLabel("\(name) einstellen")
            }
            .clipShape(.rect(cornerRadius: 18))
            .contentShape(.rect)
            .onTapGesture { model.toggle(target) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(name)
            .accessibilityValue(status(summary))
            .accessibilityAddTraits(.isToggle)
            .accessibilityAction { model.toggle(target) }
    }

    private func status(_ summary: LightSummary) -> String {
        guard summary.isOn else { return "Aus" }
        return summary.brightness.map { "An, \($0) %" } ?? "An"
    }
}
