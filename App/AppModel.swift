import Foundation
import Observation
import UIKit
import WidgetKit

@MainActor
@Observable
final class AppModel {
    private(set) var config: HomeConfig
    private(set) var states: [String: BulbState]
    private(set) var timers: [SleepTimer]
    /// Zuletzt eingeschaltete Stimmung je Raum, damit die Zeichnung dazu passt.
    private(set) var moods: [UUID: LightAction]
    private var timerTask: Task<Void, Never>?
    private var fadeTask: Task<Void, Never>?
    /// Holt laufend den Stand der Lampen im WLAN, solange Lumi offen ist.
    private var liveTask: Task<Void, Never>?
    private(set) var wakeUp: WakeUpAlarm
    /// Stand des Zeitplans für die Steckdose bei der Home-Zentrale.
    private(set) var plugHub: AppleHome.HubState?
    /// Wartet darauf, eine Meldung aus Apple Home zu übernehmen, die gerade vom Ziehen am Regler überholt würde.
    private var homeKitAdoptTask: Task<Void, Never>?
    private(set) var plugProblem: String?
    /// Was beim Probelauf des Aufwachlichts zu beachten ist, etwa Lampen, die gerade offline sind.
    private(set) var trialNote: String?
    /// Läuft gerade ein Abgleich mit der Home-Zentrale, wartet der nächste darauf.
    private var plugSyncTask: Task<Void, Never>?
    /// Ob Lumis Stimmungen als Szenen in Apple Home stehen sollen. Pro iPhone, sonst legen beide dieselben Szenen an.
    private(set) var exportsHomeScenes = UserDefaults.standard.bool(forKey: "exportsHomeScenes")
    /// „Widget live halten“: Lumi bleibt im Hintergrund wach und fragt die Lampen weiter ab. Pro iPhone.
    private(set) var keepsWidgetLive = BackgroundWatch.isEnabled
    /// Szenen, die Lumi zuletzt in Apple Home geschrieben hat, und was dabei schiefging.
    private(set) var homeSceneNames: [String] = []
    private(set) var homeScenesProblem: String?
    private var homeScenesTask: Task<Void, Never>?
    /// Automationen bei der Home-Zentrale: Fernseher, Weggehen, Ankommen. Pro iPhone.
    private(set) var homeAutomations = HomeAutomations.Settings.load()
    private(set) var homeAutomationNames: [String] = []
    private(set) var homeAutomationsProblem: String?
    /// Zählt hoch bei jedem gesendeten Herz, für die Animation.
    private(set) var heartsSent = 0
    var isShowingError = false
    private(set) var errorMessage: String?
    /// Kurzer Hinweis unten, der von selbst verschwindet, etwa wenn Lampen offline sind.
    private(set) var notice: String?
    private(set) var noticeSymbol = "wifi.exclamationmark"
    private var noticeTask: Task<Void, Never>?
    /// Wie viele Birnen gerade lokal im WLAN erreichbar sind.
    private(set) var localBulbs = 0
    private var lastPreview = Date.distantPast
    private var lastBulbReload = Date.distantPast
    private var lastSearch = Date.distantPast
    /// Befehle, deren Ergebnis noch aussteht.
    private var openCommands = 0
    private var widgetTask: Task<Void, Never>?
    private var wakeUpTask: Task<Void, Never>?
    private var controller: LightController?
    var isConfirmingImport = false
    private var pendingSetup: SetupFile?

    private let store = HomeStore.shared
    /// Abgleich mit dem zweiten iPhone über einen gemeinsamen Ordner.
    let sync = HomeSync()

    init() {
        config = store.loadConfig()
        states = store.loadStates()
        timers = store.loadTimers()
        moods = store.loadMoods()
        wakeUp = store.loadWakeUp()
        WatchSync.shared.start()
        sync.onRemoteChange = { [weak self] config in self?.applyShared(config) }
        // Der Stopp-Knopf auf dem Sperrbildschirm läuft außerhalb der Oberfläche.
        NotificationCenter.default.addObserver(forName: .lumiWakeUpChanged, object: nil, queue: .main) { [weak self] message in
            let text = message.userInfo?["text"] as? String
            MainActor.assumeIsolated {
                self?.wakeUp = HomeStore.shared.loadWakeUp()
                if let text { self?.showNotice(text, symbol: "alarm.fill") }
                Task { await self?.syncPlugSchedule() }
            }
        }
        NotificationCenter.default.addObserver(forName: .lumiTimersChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.timers = HomeStore.shared.loadTimers() }
        }
        // Jemand hat in der Home-App, per Siri oder am Schalter etwas geändert: Regler und Farben gehen mit.
        NotificationCenter.default.addObserver(forName: .lumiHomeKitChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.adoptHomeKitChange() }
        }
        // Der Testkanal hat die Einrichtung im Speicher geändert.
        NotificationCenter.default.addObserver(forName: .lumiSetupChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadSetupFromStore() }
        }
        // In der Home-App umbenannt: Die Birne heißt hier mit, damit das zweite iPhone sie am Namen findet.
        NotificationCenter.default.addObserver(forName: .lumiHomeKitRenamed, object: nil, queue: .main) { [weak self] message in
            guard let id = message.userInfo?["bulbID"] as? String, let name = message.userInfo?["name"] as? String else { return }
            MainActor.assumeIsolated { self?.update { $0.renameHomeKit(bulbID: id, to: name) } }
        }
    }

    /// Übernimmt eine Einrichtung, die am Modell vorbei in den Speicher geschrieben wurde, und schreibt sie weiter.
    private func reloadSetupFromStore() {
        exportsHomeScenes = UserDefaults.standard.bool(forKey: "exportsHomeScenes")
        homeAutomations = HomeAutomations.Settings.load()
        keepsWidgetLive = BackgroundWatch.isEnabled
        let fresh = store.loadConfig()
        if fresh != config {
            update { $0 = fresh }
            Task { await refreshStates(silently: true) }
        } else {
            syncHomeScenes(now: true)
        }
    }

    var isSetUp: Bool { !config.bulbs.isEmpty }
    var unassignedLamps: [Lamp] { config.lamps(in: nil) }

    func summary(of target: LightTarget) -> LightSummary {
        LightSummary(lamps: config.lamps(for: target), states: states)
    }

    /// Was die Zeichnung eines Raums gerade zeigt.
    func mood(for target: LightTarget) -> SceneMood? {
        guard case .room(let id) = target, let action = moods[id] else { return nil }
        return SceneMood(action, config: config)
    }

    /// Bleibt bestehen, damit nicht jeder Reglerschritt Einrichtung und Schlüsselbund neu liest.
    private func currentController() throws -> LightController {
        if let controller { return controller }
        let fresh = try LightController.current()
        controller = fresh
        return fresh
    }

    // MARK: Einrichtung

    func connect(apiKey: String) async {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let bulbs = try await GoveeClient(apiKey: key).bulbs()
            guard !bulbs.isEmpty else {
                return show("Der Key funktioniert, aber in diesem Govee-Konto sind keine WLAN-Lampen.")
            }
            guard KeychainStore.set(apiKey: key) else {
                return show("Der API-Key ließ sich nicht im Schlüsselbund speichern.")
            }
            var fresh = config.isDemo ? HomeConfig() : config
            fresh.merge(bulbs: bulbs)
            update { $0 = fresh }
            await refreshStates()
        } catch {
            show(error)
        }
    }

    func startDemo() {
        update { $0 = DemoBackend.config() }
        Task { await refreshStates() }
    }

    /// Holt die Geräteliste neu, damit neue Birnen und geänderte Fähigkeiten ankommen.
    func reloadBulbs(silently: Bool = false) async {
        do {
            let bulbs = try await currentController().backend.bulbs()
            guard !bulbs.isEmpty else {
                if !silently { show("Govee hat gerade keine Lampen gemeldet. Deine Einrichtung bleibt unverändert.") }
                return
            }
            lastBulbReload = .now
            var merged = config
            merged.merge(bulbs: bulbs)
            if merged != config { update { $0 = merged } }
            if !silently { await refreshStates() }
        } catch {
            if !silently { show(error) }
        }
    }

    func reset() {
        KeychainStore.set(apiKey: nil)
        sync.unlink()
        for timer in timers { cancelTimer(timer) }
        store.reset()
        states = [:]
        moods = [:]
        update { $0 = HomeConfig() }
    }

    /// Einziger Weg, die Einrichtung zu ändern: speichert, sagt Widget und Siri Bescheid und schreibt in den gemeinsamen Ordner.
    func update(_ change: (inout HomeConfig) -> Void) {
        change(&config)
        store.save(config)
        controller = nil
        WatchSync.shared.push()
        WidgetCenter.shared.reloadAllTimelines()
        LumiShortcuts.updateAppShortcutParameters()
        sync.push(config)
        syncHomeScenes()
    }

    // MARK: Szenen in Apple Home

    /// Die Szenen, die Lumi in Apple Home anlegt, solange der Export an ist.
    var wantedHomeScenes: [HomeScenes.Scene] { exportsHomeScenes ? HomeScenes.wanted(config: config) : [] }

    func setKeepsWidgetLive(_ isOn: Bool) {
        keepsWidgetLive = isOn
        BackgroundWatch.isEnabled = isOn
        if !isOn { BackgroundWatch.shared.stop() }
        GoveeLog.note("Widget live halten: \(isOn ? "an" : "aus")")
    }

    func setExportsHomeScenes(_ isOn: Bool) {
        exportsHomeScenes = isOn
        UserDefaults.standard.set(isOn, forKey: "exportsHomeScenes")
        homeScenesProblem = nil
        syncHomeScenes(now: true)
    }

    func setHomeAutomations(_ settings: HomeAutomations.Settings) {
        homeAutomations = settings
        settings.save()
        homeAutomationsProblem = nil
        syncHomeScenes(now: true)
    }

    /// Bringt Szenen und Automationen in Apple Home auf den Stand der Einstellungen. Mehrere Änderungen kurz nacheinander
    /// werden zusammengefasst, und nur wenn etwas an ist oder noch etwas von Lumi dort liegt, sonst fragt iOS grundlos nach Apple Home.
    private func syncHomeScenes(now: Bool = false) {
        let syncsScenes = exportsHomeScenes || AppleHome.hasStoredScenes
        let syncsAutomations = homeAutomations.isAnyOn || AppleHome.hasStoredAutomations
        guard syncsScenes || syncsAutomations else { return }
        // Zwei Abgleiche zugleich legen dieselben Szenen doppelt an („Objekt ist bereits vorhanden“), also nacheinander:
        // Der vorige darf noch zu Ende schreiben, nur sein Warten wird abgebrochen.
        let previous = homeScenesTask
        previous?.cancel()
        homeScenesTask = Task { [weak self] in
            await previous?.value
            if !now { try? await Task.sleep(for: .seconds(1.5)) }
            guard !Task.isCancelled, let self else { return }
            if syncsScenes {
                do {
                    homeSceneNames = try await AppleHome.shared.apply(scenes: wantedHomeScenes)
                    homeScenesProblem = nil
                } catch {
                    homeScenesProblem = error.localizedDescription
                    GoveeLog.note("Apple Home: Szenen nicht geschrieben: \(error.localizedDescription)")
                }
            }
            if syncsAutomations {
                do {
                    homeAutomationNames = try await AppleHome.shared.apply(automations: homeAutomations, config: config)
                    homeAutomationsProblem = nil
                } catch {
                    homeAutomationsProblem = error.localizedDescription
                    GoveeLog.note("Apple Home: Automationen nicht hinterlegt: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: Gemeinsamer Ordner

    /// Übernimmt die Einrichtung vom anderen iPhone, ohne sie gleich wieder zurückzuschreiben.
    private func applyShared(_ shared: HomeConfig) {
        guard shared != config else { return }
        config = shared
        store.save(config)
        controller = nil
        WatchSync.shared.push()
        WidgetCenter.shared.reloadAllTimelines()
        LumiShortcuts.updateAppShortcutParameters()
        showNotice("Einrichtung vom anderen iPhone übernommen", symbol: "arrow.triangle.2.circlepath")
        Task { await refreshStates(silently: true) }
    }

    /// - Returns: Die Einrichtung, die schon im Ordner liegt, damit gefragt werden kann. Ohne eine wird die eigene hineingeschrieben.
    func linkSharedFolder(_ url: URL) async -> SharedHome? {
        do {
            if let existing = try await sync.link(folder: url) { return existing }
            sync.push(config, now: true)
        } catch {
            sync.unlink()
            show(error)
        }
        return nil
    }

    func adoptShared(_ shared: SharedHome) { sync.adopt(shared) }
    func pushSharedNow() { sync.push(config, now: true) }
    func unlinkSharedFolder() { sync.unlink() }

    // MARK: Weitergeben an das zweite iPhone

    var setupFile: SetupFile { SetupFile(apiKey: KeychainStore.apiKey(), config: config) }

    func openSetup(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let setup = try? JSONDecoder().decode(SetupFile.self, from: data) else {
            return show("Diese Datei ist keine Lumi-Einrichtung.")
        }
        pendingSetup = setup
        isConfirmingImport = true
    }

    func importPendingSetup() {
        guard let setup = pendingSetup else { return }
        pendingSetup = nil
        guard KeychainStore.set(apiKey: setup.apiKey) else {
            return show("Der API-Key ließ sich nicht im Schlüsselbund speichern.")
        }
        update { $0 = setup.config }
        Task { await refreshStates() }
    }

    // MARK: Steuern

    func becameActive() async {
        // Vorne fragt die App selbst, der Wachhalter ist nur fürs Hintergrund-Liegen.
        BackgroundWatch.shared.stop()
        GoveeLAN.shared.setForeground(true)
        Task.detached { await DebugCommands.runIfPresent() }
        config = store.loadConfig()
        controller = nil
        store.settleTimers()
        adopt(store.loadStates())
        timers = store.loadTimers()
        moods = store.loadMoods()
        wakeUp = store.loadWakeUp()
        watchTimers()
        LumiShortcuts.updateAppShortcutParameters()
        await sync.resume()
        GoveeLog.note("Lumi-Räume: " + config.rooms.map { "„\($0.name)“ (\(config.lamps(in: $0.id).map(\.name).joined(separator: ", ")))" }.joined(separator: ", "))
        guard isSetUp else { return await WakeUpScheduler.reschedule() }
        await refreshStates(silently: true)
        watchLamps()
        if Date.now.timeIntervalSince(lastBulbReload) > 600 { await reloadBulbs(silently: true) }
        await SleepScheduler.replanFromForeground()
        await WakeUpScheduler.reschedule()
        await syncPlugSchedule()
        syncHomeScenes()
        await searchIfNeeded()
    }

    /// Kurz bevor iOS Lumi anhält: was noch aussteht, gleich erledigen.
    func movedToBackground() {
        GoveeLAN.shared.setForeground(false)
        sync.pause()
        liveTask?.cancel()
        liveTask = nil
        BackgroundWatch.shared.start()
        guard let pending = wakeUpTask else { return }
        pending.cancel()
        wakeUpTask = nil
        finishInBackground { await WakeUpScheduler.reschedule(isForeground: false) }
    }

    func refreshStates(silently: Bool = false) async {
        do {
            let controller = try currentController()
            refreshHomeKit(with: controller)
            adopt(try await controller.refreshStates(of: config.goveeOnlyBulbs))
            countLocalBulbs()
            WatchSync.shared.push()
            reloadWidgets()
        } catch {
            if !silently { show(error) }
        }
    }

    /// Solange Lumi offen ist, fragt sie alle paar Sekunden die Lampen im WLAN. So gehen Regler und Farben mit,
    /// wenn die andere Person gerade schaltet. Die Cloud bleibt außen vor, Govee erlaubt nur wenige Anfragen am Tag.
    private func watchLamps() {
        liveTask?.cancel()
        guard !config.isDemo else { return }
        liveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled, let self else { return }
                await pollLocalStates()
            }
        }
    }

    private func pollLocalStates() async {
        // Nicht, während hier selbst geschaltet oder ein Regler bewegt wird.
        guard openCommands == 0, Date.now.timeIntervalSince(lastPreview) > 1, let controller = try? currentController() else { return }
        let local = config.goveeBulbs.filter(GoveeLAN.shared.canReach)
        guard !local.isEmpty, let fresh = try? await controller.refreshStates(of: local, localOnly: true) else { return }
        adopt(fresh)
    }

    /// Getrennt von den Govee-Lampen, damit die nicht auf Apple Home warten. Danach hört Lumi auf Änderungen von dort.
    private func refreshHomeKit(with controller: LightController) {
        let devices = config.appleHomeBulbs
        guard !devices.isEmpty else { return }
        Task {
            if let fresh = try? await controller.refreshStates(of: devices) {
                adopt(fresh)
                reloadWidgets()
            }
            await AppleHome.shared.watch(devices)
        }
    }

    /// Apple Home hat eine Änderung gemeldet, der Speicher ist schon aktuell. Während hier gezogen oder geschaltet wird,
    /// wartet die Anzeige kurz, sonst springt der Regler zu dem Wert zurück, den die Lampe gerade erst bestätigt.
    private func adoptHomeKitChange() {
        homeKitAdoptTask?.cancel()
        guard openCommands == 0, Date.now.timeIntervalSince(lastPreview) > 1 else {
            homeKitAdoptTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled else { return }
                self?.adoptHomeKitChange()
            }
            return
        }
        adopt(store.loadStates())
        reloadWidgets()
    }

    /// Übernimmt eine Steckdose oder Lampe aus Apple Home als eigene Leuchte.
    func add(_ device: AppleHome.Device) {
        let room = config.rooms.first { $0.name.localizedCaseInsensitiveCompare(device.roomName ?? "") == .orderedSame }
        update { config in
            if device.bulb.isPlug {
                config.add(plug: device.bulb, to: room?.id)
            } else {
                config.add(light: device.bulb, to: room?.id)
            }
        }
        if let controller = try? currentController() { refreshHomeKit(with: controller) }
    }

    /// Dieselbe Lampe gibt es schon bei Govee: Die Govee-Birne bekommt Apple Home dazu und wird dort geschaltet und gehört.
    func link(_ device: AppleHome.Device, to twin: Bulb) {
        update { $0.link(goveeID: twin.id, to: device.bulb) }
        showNotice("„\(twin.name)“ läuft jetzt über Apple Home, Govee bleibt für Aufwachlicht und Abschnitte.", symbol: "link")
        if let controller = try? currentController() { refreshHomeKit(with: controller) }
    }

    func unlink(_ bulb: Bulb) {
        update { $0.unlink(goveeID: bulb.id) }
    }

    /// Zeigt an, was außerhalb der Oberfläche geschaltet wurde, etwa per Satz.
    func syncStates() {
        adopt(store.loadStates())
        timers = store.loadTimers()
        moods = store.loadMoods()
        watchTimers()
    }

    /// Übernimmt gespeicherte Zustände. Was seitdem getippt wurde, ist neuer und bleibt stehen.
    private func adopt(_ fresh: [String: BulbState]) {
        states.merge(fresh) { $1.updatedAt >= $0.updatedAt ? $1 : $0 }
    }

    /// Zeigt das Ergebnis sofort an und holt bei einem Fehler den letzten echten Zustand zurück.
    /// - Parameter onlyLights: Der Einschlaf-Timer lässt Steckdosen in Ruhe, weil er das bei geschlossener App auch muss.
    func perform(_ action: LightAction, on target: LightTarget, onlyLights: Bool = false) {
        do {
            var plan = try LightPlanner.plan(action, target: target, config: config, states: states, resume: store.loadResume())
            if onlyLights { plan.steps.removeAll { $0.bulb.isPlug } }
            guard !plan.steps.isEmpty else { return show("Das können diese Birnen nicht.") }
            // Vor dem `Task` einreihen, damit schnelles Tippen in der richtigen Reihenfolge ankommt.
            let controller = try currentController()
            let delivery = controller.submit(plan)
            states.merge(plan.applied(to: states)) { _, new in new }
            openCommands += 1
            let bulbIDs = Set(plan.steps.map(\.bulb.id))
            store.noteMood(action, for: target, bulbIDs: plan.litBulbIDs, config: config)
            moods = store.loadMoods()
            finishInBackground { [self] in
                async let fading = Fades.interrupt(bulbIDs)
                var failure: (any Error)?
                do { try await delivery.finish() } catch { failure = error }
                openCommands -= 1
                if await fading {
                    await Fades.settle(bulbIDs, with: controller)
                    if openCommands == 0 { adopt(store.loadStates()) }
                }
                if let failure {
                    if openCommands == 0 { states = store.loadStates() }
                    show(failure)
                }
                countLocalBulbs()
                reloadWidgets()
            }
        } catch {
            show(error)
        }
    }

    /// Läuft weiter, wenn Lumi gerade verlassen wird, damit keine Lampe auf halbem Weg stehen bleibt.
    private func finishInBackground(_ work: @escaping @MainActor () async -> Void) {
        let application = UIApplication.shared
        var id = UIBackgroundTaskIdentifier.invalid
        id = application.beginBackgroundTask {
            application.endBackgroundTask(id)
            id = .invalid
        }
        Task {
            await work()
            if id != .invalid { application.endBackgroundTask(id) }
            id = .invalid
        }
    }

    /// Fasst mehrere Änderungen zusammen, das Widget braucht nur den letzten Stand.
    private func reloadWidgets() {
        widgetTask?.cancel()
        widgetTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    // MARK: Szenen und Effekte

    /// Legt eine eigene Stimmung mit dem Licht von jetzt an. Birnen, über die nichts bekannt ist, gelten als aus.
    @discardableResult
    func saveScene(named name: String, symbol: String, for target: LightTarget) -> CustomScene {
        let ids = config.lamps(for: target).flatMap(\.bulbIDs)
        let bulbs = Dictionary(uniqueKeysWithValues: ids.map { ($0, states[$0] ?? BulbState(isOn: false)) })
        let scene = CustomScene(name: name, symbol: symbol, bulbs: bulbs)
        update { $0.scenes.append(scene) }
        return scene
    }

    /// Eigene Szenen, die zu den Lampen im Ziel gehören.
    func scenes(for target: LightTarget) -> [CustomScene] { config.customScenes(for: target) }

    /// Fragt die Effekte je Modell einmal ab. Ohne Antwort bleibt der Bereich einfach unsichtbar.
    func loadEffects(for target: LightTarget) async {
        let bulbs = config.lamps(for: target).flatMap(config.bulbs)
        for sku in Set(bulbs.map(\.sku)) where config.effects[sku] == nil {
            guard let bulb = bulbs.first(where: { $0.sku == sku }),
                  let effects = try? await currentController().backend.effects(of: bulb) else { continue }
            update { $0.effects[sku] = effects }
        }
    }

    // MARK: Herz und Aufwachlicht

    func sendHeart() {
        heartsSent += 1
        do {
            let controller = try currentController()
            let target = config.heartTarget
            let known = states
            finishInBackground { [self] in
                do {
                    try await controller.sendHeart(to: target, known: known)
                    adopt(store.loadStates())
                } catch {
                    show(error)
                }
            }
        } catch {
            show(error)
        }
    }

    func updateWakeUp(_ change: (inout WakeUpAlarm) -> Void) {
        change(&wakeUp)
        store.save(wakeUp)
        // Das Zeitrad meldet jede Zwischenstellung, geplant wird erst, wenn es stillsteht.
        wakeUpTask?.cancel()
        wakeUpTask = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            wakeUpTask = nil
            await WakeUpScheduler.reschedule()
            await syncPlugSchedule()
        }
    }

    /// Bringt den Zeitplan der Steckdose bei der Home-Zentrale auf den Stand von Wecker und Einstellungen.
    /// Nur, wenn eine Steckdose gewählt ist oder noch etwas von Lumi dort liegt, sonst fragt iOS grundlos nach Apple Home.
    func syncPlugSchedule() async {
        // Der Wecker-Kurzbefehl und das Nach-vorn-Kommen melden sich oft gleichzeitig. Zwei Läufe zugleich
        // legen dieselben Automationen doppelt an („Objekt ist bereits vorhanden“), also nacheinander.
        let previous = plugSyncTask
        let task = Task { [weak self] in
            await previous?.value
            await self?.applyPlugSchedule()
        }
        plugSyncTask = task
        await task.value
        if plugSyncTask == task { plugSyncTask = nil }
    }

    private func applyPlugSchedule() async {
        let plan = PlugPlan.make(for: wakeUp, config: config)
        guard plan != nil || AppleHome.hasStoredPlan else { return }
        do {
            plugHub = try await AppleHome.shared.apply(plan)
            plugProblem = nil
        } catch {
            plugProblem = error.localizedDescription
            GoveeLog.note("Home-Zentrale: Zeitplan nicht hinterlegt: \(error.localizedDescription)")
        }
    }

    func wakeUpTarget() -> LightTarget {
        wakeUp.targetID.flatMap(LightTarget.init(id:)) ?? config.heartTarget
    }

    /// Noch ein Tipp auf den Knopf, während der Probelauf läuft: Er endet sofort, die Stehlampe leuchtet wieder ganz.
    func cancelTrialWakeUp() {
        let target = wakeUpTarget()
        let bulbIDs = Set(config.backgroundLights(for: target).map(\.id))
        trialNote = nil
        Task {
            await WakeUpScheduler.cancelTrial()
            if let controller = try? currentController() {
                await Fades.settle(bulbIDs, with: controller)
                await refreshStates(silently: true)
            }
            showNotice("Probelauf abgebrochen.", symbol: "sunrise")
        }
    }

    func trialWakeUp() {
        guard !config.isDemo else { return show("Im Beispielmodus gibt es keine echten Lampen zum Aufwecken.") }
        let target = wakeUpTarget()
        Task {
            do {
                try await WakeUpScheduler.trial(target: target)
                // Sonst passiert zehn Sekunden lang sichtbar nichts, und bei offline Lampen gar nichts.
                let bulbs = config.backgroundLights(for: target)
                let offline = bulbs.filter { states[$0.id]?.isOnline == false }.count
                let place = config.name(of: target)
                let skipped = config.lights(for: target).count - bulbs.count
                if skipped > 0 {
                    trialNote = "\(skipped) Lampen aus Apple Home machen beim Aufwachlicht nicht mit."
                    showNotice("Probelauf: „\(place)“ wird in 10 Sekunden 2 Minuten lang hell, ohne die Lampen aus Apple Home.", symbol: "sunrise")
                } else if offline == bulbs.count {
                    trialNote = "„\(place)“ ist gerade nicht erreichbar, die Befehle kommen so nicht an."
                    showNotice("Probelauf geplant, aber „\(place)“ ist gerade nicht erreichbar. Die Befehle kommen so nicht an.")
                } else if offline > 0 {
                    trialNote = "\(offline) von \(bulbs.count) Lampen in „\(place)“ sind gerade nicht erreichbar."
                    showNotice("Probelauf: „\(place)“ wird in 10 Sekunden 2 Minuten lang hell. \(offline) von \(bulbs.count) Lampen sind gerade nicht erreichbar.", symbol: "sunrise")
                } else {
                    trialNote = nil
                    showNotice("Probelauf: „\(place)“ wird in 10 Sekunden 2 Minuten lang hell.", symbol: "sunrise")
                }
            } catch { show(error) }
        }
    }

    // MARK: Einschlaf-Timer

    func timer(for target: LightTarget) -> SleepTimer? { timers.first { $0.targetID == target.id } }

    func startTimer(minutes: Int, for target: LightTarget) {
        Task {
            do {
                try await SleepScheduler.start(after: Double(minutes) * 60, target: target)
                timers = store.loadTimers()
                watchTimers()
            } catch {
                show(error)
            }
        }
    }

    func cancelTimer(_ timer: SleepTimer) {
        timers.removeAll { $0.id == timer.id }
        guard let target = LightTarget(id: timer.targetID) else { return }
        Task { await SleepScheduler.cancel(target) }
    }

    /// Solange Lumi offen ist, schaltet die App pünktlich selbst aus und wartet nicht auf iOS.
    private func watchTimers() {
        timerTask?.cancel()
        fadeTask?.cancel()
        if !timers.isEmpty {
            // Der Verlauf läuft an der App vorbei, die Anzeige soll trotzdem mitgehen.
            fadeTask = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(20))
                    if !Task.isCancelled { await refreshStates(silently: true) }
                }
            }
        }
        guard let next = timers.min(by: { $0.end < $1.end }) else { return }
        timerTask = Task {
            try? await Task.sleep(for: .seconds(max(0, next.end.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            timers.removeAll { $0.id == next.id }
            await LiveTimer.end(targetID: next.targetID)
            if let target = LightTarget(id: next.targetID), summary(of: target).isOn { perform(.off, on: target, onlyLights: true) }
            watchTimers()
        }
    }

    // MARK: Lokal im WLAN

    func discoverLocal() async {
        lastSearch = .now
        await GoveeLAN.shared.discover()
        countLocalBulbs()
    }

    /// Sucht nur, wenn eine Lampe im WLAN fehlt, und nicht bei jedem Öffnen.
    private func searchIfNeeded() async {
        guard !config.isDemo, localBulbs < config.goveeBulbs.count, Date.now.timeIntervalSince(lastSearch) > 300 else { return }
        await discoverLocal()
    }

    private func countLocalBulbs() {
        let count = config.goveeBulbs.filter(GoveeLAN.shared.canReach).count
        if localBulbs != count { localBulbs = count }
    }

    /// Schickt beim Ziehen eines Reglers laufend Werte an lokal erreichbare Lampen.
    func preview(_ action: LightAction, on target: LightTarget) {
        guard !config.isDemo, Date.now.timeIntervalSince(lastPreview) > 0.1,
              let controller = try? currentController(),
              let plan = try? LightPlanner.plan(action, target: target, config: config, states: states) else { return }
        lastPreview = .now
        controller.preview(plan)
    }

    /// Lässt eine Birne kurz umschalten, um sie im Raum zu finden.
    func identify(_ bulb: Bulb) async {
        let wasOn = states[bulb.id]?.isOn == true
        do {
            let controller = try currentController()
            try await controller.execute(LightPlan(steps: [.init(bulb: bulb, commands: [.power(!wasOn)])]))
            try await Task.sleep(for: .seconds(1.5))
            try await controller.execute(LightPlan(steps: [.init(bulb: bulb, commands: [.power(wasOn)])]))
        } catch {
            show(error)
        }
    }

    private func show(_ error: Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
        switch error as? LightError {
        case .offline, .unreachable, .homeKit: showNotice(error.localizedDescription)
        default: show(error.localizedDescription)
        }
    }

    func showNotice(_ message: String, symbol: String = "wifi.exclamationmark") {
        noticeSymbol = symbol
        notice = message
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }

    func dismissNotice() { notice = nil }

    func show(_ message: String) {
        errorMessage = message
        isShowingError = true
    }
}
