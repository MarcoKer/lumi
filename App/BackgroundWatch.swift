import AVFoundation
import Foundation
import WidgetKit

/// Hält Lumi im Hintergrund wach, damit das Widget auch nach Siri- oder Home-Befehlen stimmt.
///
/// Apple sagt einem Widget nichts von Änderungen in Apple Home, und eine eingefrorene App kann niemanden fragen.
/// Eine stumme Tonspur gilt für iOS aber als laufende Wiedergabe: Die App bleibt wach und fragt die Lampen bei Govee
/// weiter ab, im WLAN alle 10 Sekunden, über die Cloud alle 3 Minuten (zehn Cloud-Lampen sind so rund 4800 Anfragen am Tag,
/// Govee erlaubt 10 000). Ändert sich
/// etwas, wird das Widget neu gezeichnet; während so einer Sitzung zählt das nicht gegen Apples Widget-Budget.
/// Kostet Akku, deshalb ein Schalter in den Einstellungen, pro iPhone. Apple Home bleibt im Hintergrund gesperrt.
@MainActor
final class BackgroundWatch {
    static let shared = BackgroundWatch()
    nonisolated static let key = "keepsWidgetLive"

    nonisolated static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// WLAN-Lampen so oft, Cloud-Lampen nur alle drei Minuten.
    static let localInterval: Duration = .seconds(10)
    static let cloudInterval: TimeInterval = 180

    private var player: AVAudioPlayer?
    private var loop: Task<Void, Never>?
    private var interruptionObserver: NSObjectProtocol?
    private(set) var isRunning = false

    /// Startet Tonspur und Abfrageschleife; für die Zeit, in der die App im Hintergrund liegt.
    func start() {
        guard Self.isEnabled, !isRunning else { return }
        do {
            try startSilence()
        } catch {
            GoveeLog.note("Wachhalter: Tonspur startet nicht: \(error.localizedDescription)")
            return
        }
        isRunning = true
        // Sonst stellt das WLAN seine Suche ein, sobald die App im Hintergrund ist.
        GoveeLAN.shared.setForeground(true)
        GoveeLog.note("Wachhalter: an, WLAN alle \(Self.localInterval.components.seconds) s, Cloud alle \(Int(Self.cloudInterval)) s")
        loop = Task { [weak self] in
            var lastCloud = Date.distantPast
            var round = 0
            while !Task.isCancelled {
                let cloudDue = Date.now.timeIntervalSince(lastCloud) >= Self.cloudInterval
                if cloudDue { lastCloud = .now }
                await self?.poll(cloud: cloudDue, round: round)
                round += 1
                try? await Task.sleep(for: Self.localInterval)
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        loop?.cancel()
        loop = nil
        player?.stop()
        player = nil
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        interruptionObserver = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        GoveeLog.note("Wachhalter: aus")
    }

    /// Fragt die Lampen bei Govee ab und zeichnet das Widget neu, wenn sich etwas geändert hat.
    private func poll(cloud: Bool, round: Int) async {
        let store = HomeStore.shared
        let config = store.loadConfig()
        // Bewusst nicht der Weg der App über Apple Home: Das ist im Hintergrund gesperrt, Govee antwortet weiter.
        guard !config.isDemo, let key = KeychainStore.apiKey() else { return }
        let controller = LightController(store: store, backend: GoveeClient(apiKey: key), lan: .shared, queue: .shared)
        let before = store.loadStates()
        let bulbs = config.goveeBulbs
        let local = bulbs.filter { GoveeLAN.shared.canReach($0) }
        let remote = bulbs.filter { !GoveeLAN.shared.canReach($0) }
        var after = before
        if !local.isEmpty, let states = try? await controller.refreshStates(of: local, localOnly: true) { after = states }
        if cloud, !remote.isEmpty, let states = try? await controller.refreshStates(of: remote) { after = states }
        let changed = bulbs.filter { Self.differs(before[$0.id], after[$0.id]) }
        if !changed.isEmpty {
            WidgetCenter.shared.reloadAllTimelines()
            GoveeLog.note("Wachhalter: \(changed.map(\.name).joined(separator: ", ")) geändert, Widget neu")
        } else if round % 30 == 0 {
            GoveeLog.note("Wachhalter: Runde \(round), \(local.count) im WLAN, \(remote.count) über die Cloud, nichts geändert")
        }
    }

    /// Was das Widget zeigt: an, Helligkeit, Farbe, Weißton, erreichbar.
    static func differs(_ a: BulbState?, _ b: BulbState?) -> Bool {
        guard let a, let b else { return (a == nil) != (b == nil) }
        return a.isOn != b.isOn || a.brightness != b.brightness || a.rgb != b.rgb || a.kelvin != b.kelvin || a.isOnline != b.isOnline
    }

    // MARK: Stumme Tonspur

    private func startSilence() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true)
        let player = try AVAudioPlayer(contentsOf: try Self.silenceFile())
        player.numberOfLoops = -1
        player.volume = 0.01
        player.prepareToPlay()
        guard player.play() else { throw LightError.homeKit("Die stumme Tonspur spielt nicht.") }
        self.player = player
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            MainActor.assumeIsolated { self?.player?.play() }
        }
    }

    /// Eine Sekunde Stille als WAV, 8 kHz mono, 16 Bit: 16 KB im Cache.
    static func silenceFile() throws -> URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "stille.wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let sampleRate: UInt32 = 8000, samples = Int(sampleRate), dataSize = UInt32(samples * 2)
        var data = Data()
        func put(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func put16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); put(36 + dataSize); data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); put(16); put16(1); put16(1); put(sampleRate); put(sampleRate * 2); put16(2); put16(16)
        data.append(contentsOf: Array("data".utf8)); put(dataSize)
        data.append(Data(count: Int(dataSize)))
        try data.write(to: url, options: .atomic)
        return url
    }
}
