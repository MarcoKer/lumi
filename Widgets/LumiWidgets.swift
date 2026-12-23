import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct LumiWidgets: WidgetBundle {
    var body: some Widget {
        RoomsWidget()
        SingleRoomWidget()
        RoomControl()
        SleepTimerActivity()
    }
}

// MARK: - Einschlaf-Timer auf dem Sperrbildschirm

struct SleepTimerActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SleepActivityAttributes.self) { context in
            HStack(spacing: 14) {
                Image(systemName: "moon.zzz.fill")
                    .font(.title2)
                    .foregroundStyle(Color(rgb: 0xFFD98A))
                    .frame(width: 48, height: 48)
                    .background(.white.opacity(0.12), in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.name).font(.headline)
                    Text("Licht geht langsam aus").font(.subheadline).opacity(0.75)
                }
                Spacer(minLength: 0)
                Text(timerInterval: context.state.start...context.state.end, countsDown: true)
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 90)
                Button(intent: StopTimerIntent(targetID: context.attributes.targetID)) {
                    Image(systemName: "xmark").font(.headline)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .tint(.white)
                .accessibilityLabel("Timer stoppen")
            }
            .fontDesign(.rounded)
            .foregroundStyle(.white)
            .padding(16)
            .activityBackgroundTint(Color(rgb: 0x2A2758))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.name, systemImage: "moon.zzz.fill")
                        .font(.headline)
                        .foregroundStyle(Color(rgb: 0xFFD98A))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: context.state.start...context.state.end, countsDown: true)
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .multilineTextAlignment(.trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Button(intent: StopTimerIntent(targetID: context.attributes.targetID)) {
                        Label("Timer stoppen", systemImage: "xmark").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(Color(rgb: 0xFFD98A))
                }
            } compactLeading: {
                Image(systemName: "moon.zzz.fill").foregroundStyle(Color(rgb: 0xFFD98A))
            } compactTrailing: {
                Text(timerInterval: context.state.start...context.state.end, countsDown: true)
                    .monospacedDigit()
                    .frame(maxWidth: 44)
            } minimal: {
                Image(systemName: "moon.zzz.fill").foregroundStyle(Color(rgb: 0xFFD98A))
            }
            .keylineTint(Color(rgb: 0xFFD98A))
        }
    }
}

// MARK: - Kontrollzentrum

struct SelectControlRoomIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Raum wählen"
    @Parameter(title: "Raum") var room: RoomEntity?
}

struct RoomControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "room-control", intent: SelectControlRoomIntent.self) { configuration in
            let room = configuration.room ?? .all
            ControlWidgetButton(action: ToggleRoomIntent(targetID: room.id)) {
                Label(room.name, systemImage: room.symbol)
            }
        }
        .displayName("Raum umschalten")
        .description("Schaltet einen Raum an oder aus.")
        .promptsForUserConfiguration()
    }
}

// MARK: - Daten

struct RoomTile: Identifiable {
    let room: RoomEntity
    let summary: LightSummary
    /// Einschlafen oder Aufwachen läuft gerade.
    let isFading: Bool
    /// Etwas aus Apple Home ist dabei, das nur die App schalten kann.
    let needsApp: Bool
    var id: String { room.id }

    /// Der Knopf muss durch die App laufen: Nur sie hält einen Verlauf an und erreicht Apple Home.
    var runsInApp: Bool { isFading || needsApp }

    init(room: RoomEntity, config: HomeConfig, states: [String: BulbState], fading: Set<String> = []) {
        self.room = room
        let target = LightTarget(id: room.id)
        let lamps = target.map(config.lamps(for:)) ?? []
        summary = LightSummary(lamps: lamps, states: states)
        isFading = lamps.contains { !fading.isDisjoint(with: $0.bulbIDs) }
        needsApp = target.map(config.needsApp(for:)) ?? false
    }
}

enum WidgetData {
    /// Holt den echten Zustand, falls der gespeicherte alt ist, etwa weil das andere iPhone geschaltet hat.
    static func freshTiles() async -> [RoomTile] {
        let store = HomeStore.shared
        let config = store.loadConfig()
        // Apple Home erreicht das Widget nicht, da bleibt der Stand, den die App zuletzt gehört hat.
        let stale = config.goveeBulbs.filter {
            (store.loadStates()[$0.id]?.updatedAt ?? .distantPast).timeIntervalSinceNow < -300
        }
        if !stale.isEmpty, var controller = try? LightController.current() {
            // Zum Abfragen reicht die Cloud, der schnelle Weg bleibt für die App und fürs Schalten frei.
            controller.lan = nil
            _ = try? await controller.refreshStates(of: stale)
        }
        return tiles()
    }

    static func tiles(at date: Date = .now) -> [RoomTile] {
        let store = HomeStore.shared
        let config = store.loadConfig(), states = store.states(at: date)
        guard !config.lamps.isEmpty else { return [] }
        let asleep = store.loadTimers().filter { $0.end > date }.compactMap { LightTarget(id: $0.targetID) }.flatMap(config.backgroundLights(for:))
        let fading = Set(asleep.map(\.id)).union(WakeUpScheduler.bulbIDs(risingAt: date))
        return RoomEntity.available(in: config)
            .map { RoomTile(room: $0, config: config, states: states, fading: fading) }
            .filter { $0.summary.lampCount > 0 }
    }

    /// Jetzt und immer, wenn ein Verlauf beginnt oder endet.
    static func entryDates(from now: Date = .now) -> [Date] {
        let store = HomeStore.shared, alarm = store.loadWakeUp()
        let sunrises = WakeUpScheduler.upcomingStarts(for: alarm, from: now.addingTimeInterval(-Double(alarm.minutes) * 60), days: 2)
        let changes = store.loadTimers().map(\.end) + sunrises.flatMap { [$0, $0.addingTimeInterval(Double(alarm.minutes) * 60 + 5)] }
        return [now] + changes.filter { $0 > now }.sorted()
    }

    static func previewTiles() -> [RoomTile] {
        let config = DemoBackend.config()
        let on = BulbState(isOn: true, brightness: 70, kelvin: 2700, isOnline: true)
        let states = ["demo-1": on, "demo-2": on, "demo-3": on]
        return RoomEntity.available(in: config).map { RoomTile(room: $0, config: config, states: states) }
    }

    /// So oft, wie iOS es erlaubt: Das Budget sind rund 40 bis 70 Aktualisierungen am Tag, oft angeschaute Widgets
    /// bekommen mehr, und iOS streckt den Abstand bei Bedarf selbst. Eine Abfrage kostet ein paar Kilobyte.
    static var nextRefresh: Date { .now.addingTimeInterval(10 * 60) }
}

// MARK: - Widget mit allen Räumen

struct RoomsEntry: TimelineEntry {
    var date = Date.now
    let tiles: [RoomTile]
    /// Raum, der gerade seine Stimmungen zeigt (ID eines `LightTarget`), sonst die Raumkacheln.
    var focus: String?
    var scenes: [SceneChoice] = []
}

/// Eine Stimmung als Knopf im Widget.
struct SceneChoice: Hashable, Identifiable {
    let action: LightAction
    let title: String
    let symbol: String
    /// Lichtfarbe der Stimmung für den Knopf.
    let rgb: Int
    var id: String { action.id }

    /// Eigene Stimmungen zuerst, dann die fertigen.
    static func available(for targetID: String, config: HomeConfig) -> [SceneChoice] {
        guard let target = LightTarget(id: targetID) else { return [] }
        let custom = config.customScenes(for: target).map {
            SceneChoice(action: .custom($0.id), title: $0.name, symbol: $0.symbol, rgb: $0.previewRGBs.first ?? 0xFFFFFF)
        }
        return custom + PresetScene.allCases.map {
            SceneChoice(action: .preset($0), title: $0.title, symbol: $0.symbol, rgb: $0.previewRGBs.first ?? 0xFFFFFF)
        }
    }
}

struct RoomsProvider: TimelineProvider {
    func placeholder(in context: Context) -> RoomsEntry { RoomsEntry(tiles: WidgetData.previewTiles()) }

    func getSnapshot(in context: Context, completion: @escaping (RoomsEntry) -> Void) {
        let tiles = WidgetData.tiles()
        completion(RoomsEntry(tiles: tiles.isEmpty && context.isPreview ? WidgetData.previewTiles() : tiles))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<RoomsEntry>) -> Void) {
        Task {
            let store = HomeStore.shared
            let focus = store.loadWidgetFocus()
            // Wer gerade die Stimmungen aufklappt, soll nicht auf eine Abfrage der Lampen warten.
            if focus == nil { _ = await WidgetData.freshTiles() }
            let scenes = focus.map { SceneChoice.available(for: $0.targetID, config: store.loadConfig()) } ?? []
            // Ein aufgeklappter Raum klappt zu seiner Zeit von selbst wieder zu.
            let dates = (WidgetData.entryDates() + (focus.map { [$0.until] } ?? [])).sorted()
            let entries = dates.map { date in
                let isOpen = focus.map { $0.until > date } ?? false
                return RoomsEntry(date: date, tiles: WidgetData.tiles(at: date), focus: isOpen ? focus?.targetID : nil, scenes: isOpen ? scenes : [])
            }
            completion(Timeline(entries: entries, policy: .after(WidgetData.nextRefresh)))
        }
    }
}

struct RoomsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: RoomsWidgetKind.rooms, provider: RoomsProvider()) { entry in
            RoomsWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Räume")
        .description("Jedes Zimmer als Zeichnung, ein Tipp schaltet es. Der Stern zeigt die Stimmungen des Raums. Klein: 4 Räume, mittel: 4, groß: 8.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct RoomsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: RoomsEntry

    private var columns: Int { 2 }
    private var spacing: CGFloat { 8 }
    private var inset: CGFloat { family == .systemSmall ? 10 : 12 }

    private var visible: [RoomTile] {
        let slots = family == .systemLarge ? 8 : 4
        // Reicht der Platz nicht, fällt „Alle Lampen“ am Ende weg, nicht ein Raum.
        return Array(entry.tiles.prefix(slots))
    }

    var body: some View {
        if visible.isEmpty {
            SetupHint()
        } else {
            // Stern und Zurück schieben die Fläche wie eine Karte zur Seite: Die Räume gleiten nach links hinaus,
            // die Stimmungen kommen von rechts herein, zurück genauso umgekehrt.
            ZStack {
                if let focus = entry.focus, let tile = entry.tiles.first(where: { $0.id == focus }) {
                    RoomScenesView(tile: tile, scenes: entry.scenes)
                        .padding(inset)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else {
                    grid
                        .padding(inset)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.45), value: entry.focus)
        }
    }

    /// Die Kacheln teilen sich die ganze Höhe: Bei drei Räumen sind sie doppelt so hoch wie bei acht.
    /// Bleibt in der letzten Reihe eine Kachel allein, wird sie so breit wie zwei.
    private var grid: some View {
        GeometryReader { geometry in
            let cell = Self.cellSize(for: visible.count, columns: columns, in: geometry.size, spacing: spacing)
            let wide = CGSize(width: geometry.size.width, height: cell.height)
            Grid(horizontalSpacing: spacing, verticalSpacing: spacing) {
                ForEach(Array(stride(from: 0, to: visible.count, by: columns)), id: \.self) { start in
                    let row = visible[start..<min(start + columns, visible.count)]
                    GridRow {
                        if row.count == 1, columns == 2, family != .systemSmall {
                            tile(row[row.startIndex], in: wide).gridCellColumns(2)
                        } else {
                            ForEach(row) { tile($0, in: cell) }
                            // Leere Plätze auffüllen, damit alle Kacheln gleich breit bleiben.
                            ForEach(0..<(columns - row.count), id: \.self) { _ in Color.clear }
                        }
                    }
                    .frame(height: cell.height)
                }
            }
        }
    }

    @ViewBuilder
    private func tile(_ tile: RoomTile, in cell: CGSize) -> some View {
        switch family {
        case .systemSmall: RoomTileButton(tile: tile, isCompact: true, showsStatus: false)
        default: RoomCard(tile: tile, scale: Self.sceneScale(for: cell), drop: Self.sceneDrop(for: cell), isRoomy: cell.height >= 100)
        }
    }

    /// Fläche einer Kachel, wenn sich `count` Kacheln in `columns` Spalten die Fläche `size` teilen.
    static func cellSize(for count: Int, columns: Int, in size: CGSize, spacing: CGFloat) -> CGSize {
        let rows = max(1, Int((Double(max(count, 1)) / Double(columns)).rounded(.up)))
        return CGSize(
            width: (size.width - spacing * CGFloat(columns - 1)) / CGFloat(columns),
            height: (size.height - spacing * CGFloat(rows - 1)) / CGFloat(rows)
        )
    }

    /// Das gezeichnete Zimmer ist 210 × 132 Punkte groß; es wächst mit der Kachel, bis Höhe oder Breite es bremsen.
    static func sceneScale(for cell: CGSize) -> CGFloat {
        let byHeight = (cell.height - 6) / 132
        let byWidth = (cell.width - 16) / 210
        return max(0.3, min(byHeight, byWidth, 0.9))
    }

    /// Ist die Kachel höher als die Zeichnung, steht das Zimmer unten und die Wand wächst nach oben.
    static func sceneDrop(for cell: CGSize) -> CGFloat {
        max(0, cell.height - 132 * sceneScale(for: cell) - 3)
    }
}

/// Raumkachel mit Zeichnung: Die Fläche schaltet den Raum, der Stern oben rechts öffnet seine Stimmungen.
struct RoomCard: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    let tile: RoomTile
    let scale: CGFloat
    /// Leerraum über dem Zimmer, wenn die Kachel höher als die Zeichnung ist.
    var drop: CGFloat = 0
    /// Hohe Kachel: größere Schrift und ein größerer Stern.
    var isRoomy = false

    var body: some View {
        if renderingMode == .fullColor {
            let isOn = tile.summary.isOn
            let config = HomeStore.shared.loadConfig()
            let foreground: Color = isOn ? LightStyle(rgb: tile.summary.displayRGB).foreground : .white
            ZStack(alignment: .topTrailing) {
                RoomIntentButton(targetID: tile.room.id, turnOn: !isOn, runsInApp: tile.runsInApp) {
                    RoomScene(
                        kind: .init(symbol: tile.room.symbol), lit: isOn ? 1 : 0, rgb: tile.summary.displayRGB,
                        scale: scale, trailing: 6, drop: drop, decor: SceneDecor.current(config: config), mood: Self.mood(of: tile, config: config)
                    )
                    // In hohen Kacheln steht der Name oben an der freien Wand, in flachen mittig neben dem Zimmer.
                    .overlay(alignment: isRoomy ? .topLeading : .leading) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tile.room.name).font((isRoomy ? Font.subheadline : .caption).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                            Text(status).font(isRoomy ? .caption : .caption2).opacity(0.85).lineLimit(1)
                        }
                        .foregroundStyle(foreground)
                        .padding(.leading, 10)
                        .padding(.top, isRoomy ? 10 : 0)
                        // Der Name darf in die linke Hälfte der Zeichnung ragen, dort ist nur Wand.
                        .padding(.trailing, 210 * scale * 0.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .clipShape(.rect(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tile.room.name)
                .accessibilityValue(status)
                .accessibilityAddTraits(.isToggle)
                // Groß genug zum Treffen, auch wenn die Kachel klein ist.
                Button(intent: ShowRoomScenesIntent(targetID: tile.room.id)) {
                    Image(systemName: "sparkles")
                        .font((isRoomy ? Font.footnote : .caption).weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: isRoomy ? 30 : 26, height: isRoomy ? 30 : 26)
                        .background(.black.opacity(0.3), in: .circle)
                }
                .buttonStyle(.plain)
                .padding(isRoomy ? 6 : 4)
                .accessibilityLabel("Stimmungen für \(tile.room.name)")
            }
        } else {
            // Im getönten Homescreen wäre die Zeichnung nur ein Fleck.
            RoomTileButton(tile: tile)
        }
    }

    private var status: String {
        guard tile.summary.isOn else { return "Aus" }
        return tile.summary.brightness.map { "An, \($0) %" } ?? "An"
    }

    /// Stimmung, die in diesem Raum gerade an ist.
    static func mood(of tile: RoomTile, config: HomeConfig) -> SceneMood? {
        guard case .room(let id)? = LightTarget(id: tile.room.id), let action = HomeStore.shared.loadMoods()[id] else { return nil }
        return SceneMood(action, config: config)
    }
}

/// Die Stimmungen eines Raums als Knöpfe, mit dem Weg zurück zu den Räumen.
struct RoomScenesView: View {
    @Environment(\.widgetFamily) private var family
    let tile: RoomTile
    let scenes: [SceneChoice]

    private var columns: Int { family == .systemSmall ? 2 : 4 }
    private var rows: Int { family == .systemLarge ? 4 : 2 }

    var body: some View {
        let shown = Array(scenes.prefix(columns * rows))
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: tile.room.symbol).font(.caption)
                Text(tile.room.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Button(intent: HideRoomScenesIntent()) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .padding(6)
                        .background(.fill.tertiary, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Zurück zu den Räumen")
            }
            .fontDesign(.rounded)
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(Array(stride(from: 0, to: shown.count, by: columns)), id: \.self) { start in
                    GridRow {
                        ForEach(shown[start..<min(start + columns, shown.count)]) { scene(_: $0) }
                        ForEach(0..<(start + columns - min(start + columns, shown.count)), id: \.self) { _ in Color.clear }
                    }
                }
            }
        }
    }

    private func scene(_ choice: SceneChoice) -> some View {
        let style = LightStyle(rgb: choice.rgb)
        return RoomIntentButton(targetID: tile.id, action: choice.action, runsInApp: tile.runsInApp) {
            VStack(spacing: 3) {
                Image(systemName: choice.symbol).font(family == .systemSmall ? .caption : .body)
                Text(choice.title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6).allowsTightening(true)
            }
            .fontDesign(.rounded)
            .foregroundStyle(style.foreground)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 3)
            .background(style.gradient, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(tile.room.name) \(choice.title)")
    }
}

/// Die ganze Kachel ist der Schalter, damit man sie leicht trifft.
struct RoomTileButton: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    let tile: RoomTile
    /// Symbol über dem Namen statt daneben, für drei Spalten oder das kleine Widget.
    var isCompact = false
    var showsStatus = true

    var body: some View {
        let isOn = tile.summary.isOn
        let style = LightStyle(rgb: tile.summary.displayRGB)
        let isGlowing = isOn && renderingMode == .fullColor
        RoomIntentButton(targetID: tile.room.id, turnOn: !isOn, runsInApp: tile.runsInApp) {
            Group {
                if isCompact {
                    VStack(alignment: .leading, spacing: 0) {
                        Image(systemName: tile.room.symbol)
                            .font(showsStatus ? .subheadline : .body)
                            .opacity(isOn ? 1 : 0.5)
                        Spacer(minLength: 0)
                        // Feste Größe, sonst schrumpft jede Kachel unterschiedlich stark.
                        Text(tile.room.name)
                            .font(showsStatus ? .caption.weight(.semibold) : .caption2.weight(.semibold))
                            .lineLimit(1)
                            .allowsTightening(true)
                        if showsStatus {
                            Text(status).font(.caption2).opacity(0.8).lineLimit(1)
                        }
                    }
                    // Mit Statuszeile knapper, sonst ragen zwei Reihen über den Rand des mittleren Widgets.
                    .padding(.horizontal, 10)
                    .padding(.vertical, showsStatus ? 7 : 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: tile.room.symbol)
                            .font(.title3)
                            .frame(width: 28)
                            .opacity(isOn ? 1 : 0.5)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(tile.room.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text(status)
                                .font(.caption)
                                .opacity(0.8)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .fontDesign(.rounded)
            .foregroundStyle(isGlowing ? style.foreground : .primary)
            .background(isGlowing ? AnyShapeStyle(style.gradient) : AnyShapeStyle(.fill.tertiary),
                        in: .rect(cornerRadius: isCompact ? 14 : 18))
            .widgetAccentable(isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tile.room.name)
        .accessibilityValue(status)
        .accessibilityAddTraits(.isToggle)
    }

    private var status: String {
        guard tile.summary.isOn else { return "Aus" }
        return tile.summary.brightness.map { "An, \($0) %" } ?? "An"
    }
}

/// Das gezeichnete Zimmer als großer Schalter.
struct RoomSceneButton: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    let tile: RoomTile
    let layout: Layout

    enum Layout { case small, wide, tall }

    /// Stimmung, die in diesem Raum gerade an ist.
    private func mood(config: HomeConfig) -> SceneMood? {
        guard case .room(let id)? = LightTarget(id: tile.room.id), let action = HomeStore.shared.loadMoods()[id] else { return nil }
        return SceneMood(action, config: config)
    }

    var body: some View {
        if renderingMode == .fullColor {
            let isOn = tile.summary.isOn
            let config = HomeStore.shared.loadConfig()
            RoomIntentButton(targetID: tile.room.id, turnOn: !isOn, runsInApp: tile.runsInApp) {
                RoomScene(
                    kind: .init(symbol: tile.room.symbol), lit: isOn ? 1 : 0, rgb: tile.summary.displayRGB,
                    scale: layout == .tall ? 0.78 : layout == .wide ? 0.6 : 0.68,
                    trailing: layout == .wide ? 16 : nil, drop: layout == .tall ? 24 : 0,
                    decor: SceneDecor.current(config: config),
                    mood: mood(config: config)
                )
                .overlay(alignment: layout == .wide ? .leading : .bottomLeading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(tile.room.name).font(layout == .small ? .caption.bold() : .headline).lineLimit(1)
                        if layout != .small { Text(isOn ? "An" : "Aus").font(.caption).opacity(0.8) }
                    }
                    .fontDesign(.rounded)
                    .foregroundStyle(isOn ? LightStyle(rgb: tile.summary.displayRGB).foreground : .white)
                    .padding(.horizontal, layout == .small ? 10 : 14)
                    .padding(.bottom, layout == .small ? 3 : layout == .tall ? 8 : 0)
                }
                .clipShape(.rect(cornerRadius: 18))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tile.room.name)
            .accessibilityValue(isOn ? "An" : "Aus")
            .accessibilityAddTraits(.isToggle)
        } else {
            // Im getönten Homescreen wäre die Zeichnung nur ein Fleck.
            RoomTileButton(tile: tile)
        }
    }
}

struct SetupHint: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "lightbulb").font(.title2)
            Text("Öffne Lumi und verbinde deine Lampen.")
                .font(.footnote)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .padding()
    }
}

// MARK: - Widget für einen Raum

struct SelectRoomIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Raum wählen"
    @Parameter(title: "Raum") var room: RoomEntity?
}

struct SingleRoomEntry: TimelineEntry {
    var date = Date.now
    let tile: RoomTile?
}

struct SingleRoomProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SingleRoomEntry {
        SingleRoomEntry(tile: WidgetData.previewTiles().first)
    }

    func snapshot(for configuration: SelectRoomIntent, in context: Context) async -> SingleRoomEntry {
        let entry = entry(for: configuration, in: WidgetData.tiles())
        return entry.tile == nil && context.isPreview ? placeholder(in: context) : entry
    }

    func timeline(for configuration: SelectRoomIntent, in context: Context) async -> Timeline<SingleRoomEntry> {
        _ = await WidgetData.freshTiles()
        let entries = WidgetData.entryDates().map { entry(for: configuration, in: WidgetData.tiles(at: $0), date: $0) }
        return Timeline(entries: entries, policy: .after(WidgetData.nextRefresh))
    }

    private func entry(for configuration: SelectRoomIntent, in tiles: [RoomTile], date: Date = .now) -> SingleRoomEntry {
        SingleRoomEntry(date: date, tile: tiles.first { $0.id == configuration.room?.id } ?? tiles.first)
    }
}

struct SingleRoomWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "room", intent: SelectRoomIntent.self, provider: SingleRoomProvider()) { entry in
            SingleRoomView(tile: entry.tile)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Ein Raum")
        .description("Schalten, dimmen und Farbe ändern für einen Raum deiner Wahl.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

struct SingleRoomView: View {
    @Environment(\.widgetFamily) private var family
    let tile: RoomTile?

    private static let colors: [LightAction] = [
        .warmWhite, .white, .color(.rot), .color(.orange), .color(.gruen), .color(.blau), .color(.lila),
    ]

    var body: some View {
        if let tile {
            VStack(spacing: 8) {
                RoomSceneButton(tile: tile, layout: family == .systemMedium ? .wide : .small)
                HStack(spacing: 8) {
                    button(.dimmer, symbol: "sun.min.fill", tile: tile)
                    button(.brighter, symbol: "sun.max.fill", tile: tile)
                    if family == .systemMedium {
                        button(.warmer, symbol: "flame.fill", tile: tile)
                        button(.cooler, symbol: "snowflake", tile: tile)
                    }
                }
                .frame(height: family == .systemMedium ? 28 : 38)
                if family == .systemMedium {
                    HStack(spacing: 8) {
                        ForEach(Self.colors, id: \.self) { swatch($0, tile: tile) }
                    }
                    .frame(height: 24)
                }
            }
            .padding(12)
        } else {
            SetupHint()
        }
    }

    private func button(_ action: LightAction, symbol: String, tile: RoomTile) -> some View {
        RoomIntentButton(targetID: tile.id, action: action, runsInApp: tile.runsInApp) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.fill.tertiary, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(tile.room.name) \(action.title)")
    }

    private func swatch(_ action: LightAction, tile: RoomTile) -> some View {
        RoomIntentButton(targetID: tile.id, action: action, runsInApp: tile.runsInApp) {
            Capsule()
                .fill(LightStyle(rgb: action.previewRGB).gradient)
                .strokeBorder(.primary.opacity(0.08))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(tile.room.name) \(action.title)")
    }
}
