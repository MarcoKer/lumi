import Foundation
import Observation
import WatchConnectivity

/// Zustand der Watch-App. Die Einrichtung kommt vom iPhone, gesteuert wird direkt über die Govee-Cloud.
@MainActor
@Observable
final class WatchModel: NSObject {
    private(set) var config: HomeConfig
    private(set) var states: [String: BulbState]
    private(set) var heartsSent = 0
    var errorMessage: String?

    private let store = HomeStore.shared

    override init() {
        config = store.loadConfig()
        states = store.loadStates()
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    var isSetUp: Bool { !config.lamps.isEmpty }
    var rooms: [Room] { config.rooms.filter { !config.lamps(in: $0.id).isEmpty } }
    var decor: SceneDecor { SceneDecor.current(config: config) }

    func summary(of target: LightTarget) -> LightSummary {
        LightSummary(lamps: config.lamps(for: target), states: states)
    }

    func refresh() async {
        guard isSetUp, let controller = try? LightController.current() else { return }
        if let fresh = try? await controller.refreshStates(of: config.bulbs) { states = fresh }
    }

    /// Zeigt das Ergebnis sofort und holt bei einem Fehler den letzten echten Stand zurück.
    func perform(_ action: LightAction, on target: LightTarget) {
        do {
            let controller = try LightController.current()
            let plan = try LightPlanner.plan(action, target: target, config: config, states: states)
            guard !plan.steps.isEmpty else { return }
            let delivery = controller.submit(plan)
            states.merge(plan.applied(to: states)) { _, new in new }
            Task {
                do {
                    try await delivery.finish()
                } catch {
                    states = store.loadStates()
                    errorMessage = error.localizedDescription
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggle(_ target: LightTarget) {
        perform(summary(of: target).isOn ? .off : .on, on: target)
    }

    func sendHeart() {
        heartsSent += 1
        let target = config.heartTarget
        let known = states
        Task {
            do {
                try await LightController.current().sendHeart(to: target, known: known)
                states = store.loadStates()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    fileprivate func receive(_ payload: WatchPayload) {
        store.save(payload.config)
        KeychainStore.set(apiKey: payload.apiKey)
        store.merge(states: payload.states)
        config = payload.config
        states = store.loadStates()
    }
}

extension WatchModel: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard let payload = WatchPayload(context: session.receivedApplicationContext) else { return }
        Task { @MainActor in self.receive(payload) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let payload = WatchPayload(context: applicationContext) else { return }
        Task { @MainActor in self.receive(payload) }
    }
}
