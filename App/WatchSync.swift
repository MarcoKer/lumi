import Foundation
import OSLog
import WatchConnectivity

/// Hält die Uhr auf dem Stand des iPhones. iOS liefert immer nur den neuesten Stand aus.
final class WatchSync: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchSync()
    private let log = Logger(subsystem: "lumi", category: "watch")

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func push(store: HomeStore = .shared) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        // `isWatchAppInstalled` meldet manchmal fälschlich nein, iOS lehnt das Senden dann selbst ab.
        guard session.activationState == .activated, session.isPaired else { return }
        // Die Uhr erreicht nur Govee, nichts aus Apple Home.
        let payload = WatchPayload(config: store.loadConfig().withoutHomeKit(), apiKey: KeychainStore.apiKey(), states: store.loadStates())
        do {
            try session.updateApplicationContext(payload.context)
            log.info("An die Uhr gesendet: \(payload.config.lamps.count) Lampen")
        } catch {
            log.error("Senden an die Uhr fehlgeschlagen: \(error.localizedDescription)")
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) { push() }
    func sessionWatchStateDidChange(_ session: WCSession) { push() }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
