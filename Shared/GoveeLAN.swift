import Darwin
import Foundation

/// Lokale Govee-Steuerung im WLAN (offizielle „LAN Control“-Schnittstelle, UDP).
/// Viel schneller als die Cloud, funktioniert aber nur zu Hause und nur bei Lampen,
/// bei denen in der Govee-App „LAN-Steuerung“ eingeschaltet ist.
///
/// Lampen antworten immer an Port 4002. Deshalb teilen sich alle Anfragen einen Socket, so blockiert weder die Suche
/// noch eine stumme Lampe die Befehle an andere Lampen. App und Widget brauchen denselben Port: Er bleibt nur so lange
/// belegt, wie eine Antwort erwartet wird. Sonst schluckt ein eingefrorenes Widget die Antworten für die App.
final class GoveeLAN: @unchecked Sendable {
    static let shared = GoveeLAN()

    struct Ports: Sendable {
        var scan: UInt16 = 4001
        var reply: UInt16 = 4002
        var control: UInt16 = 4003
    }

    /// Zustand, den eine Lampe selbst meldet.
    struct Status: Equatable, Sendable {
        var isOn: Bool
        var brightness: Int
        var rgb: Int
        var kelvin: Int

        /// Lampen runden Farbe und Weißton leicht.
        func matches(_ command: BulbCommand) -> Bool {
            switch command {
            case .power(let on): isOn == on
            case .brightness(let value): abs(brightness - value) <= 1
            case .kelvin(let value): abs(kelvin - value) <= 100
            case .rgb(let value):
                kelvin == 0 && [16, 8, 0].allSatisfy { abs((rgb >> $0 & 0xFF) - (value >> $0 & 0xFF)) <= 4 }
            case .effect, .segments: true
            }
        }
    }

    /// Hält alles, was unten mit „nur auf `queue`“ markiert ist. Hier darf nichts warten.
    private let queue = DispatchQueue(label: "lumi.lan", qos: .userInitiated)
    private let store: HomeStore
    private let ports: Ports
    private let isInNetwork: @Sendable (String) -> Bool

    // Nur auf `queue`:
    private var socketFD: Int32 = -1
    /// Zählt hoch, wenn der Socket wechselt. Alte Leseschleifen hören dann auf.
    private var socketGeneration = 0
    /// Anfragen, die gerade auf Antworten warten.
    private var listeners = 0
    private var waiting: [String: [UUID: CheckedContinuation<Status?, Never>]] = [:]
    private var found: [String: String] = [:]
    private var lastSendError: Int32 = 0

    private let lock = NSLock()
    /// Geschützt durch `lock`: Lampen, die zuletzt nicht geantwortet haben. So lange geht es über die Cloud.
    private var silentUntil: [String: Date] = [:]
    /// Geschützt durch `lock`: Nur solange Lumi offen ist, klopft es bei stummen Lampen an. `nil` im Widget.
    private var isForeground: Bool?
    /// Geschützt durch `lock`: im Speicher, damit nicht jeder Befehl die Datei liest.
    private var known: [String: String]?

    init(
        store: HomeStore = .shared, ports: Ports = Ports(),
        isInNetwork: @escaping @Sendable (String) -> Bool = GoveeLAN.isInOwnNetwork
    ) {
        self.store = store
        self.ports = ports
        self.isInNetwork = isInNetwork
    }

    deinit { if socketFD >= 0 { close(socketFD) } }

    // MARK: Adressen

    private func addresses() -> [String: String] {
        lock.withLock {
            if let known { return known }
            let stored = store.loadLANAddresses()
            known = stored
            return stored
        }
    }

    /// Einmal gefundene Lampen bleiben bekannt, auch wenn sie bei einer Suche nicht antworten.
    private func remember(_ fresh: [String: String]) {
        let all = addresses().merging(fresh) { _, new in new }
        let isNew = lock.withLock {
            fresh.keys.forEach { silentUntil[$0] = nil }
            defer { known = all }
            return known != all
        }
        if isNew { store.saveLANAddresses(all) }
    }

    /// Adresse, wenn die Lampe bekannt ist, zuletzt geantwortet hat und das iPhone in ihrem WLAN ist.
    private func address(of bulbID: String) -> String? {
        guard let ip = addresses()[bulbID], isInNetwork(ip) else { return nil }
        let isSilent = lock.withLock { (silentUntil[bulbID] ?? .distantPast) > .now }
        return isSilent ? nil : ip
    }

    func canReach(_ bulb: Bulb) -> Bool { address(of: bulb.id) != nil }

    func setForeground(_ isForeground: Bool) { lock.withLock { self.isForeground = isForeground } }

    /// Merkt sich eine stumme Lampe und klopft weiter an. Sobald sie antwortet, geht es wieder lokal.
    private func markSilent(_ bulbID: String, ip: String) {
        lock.withLock { silentUntil[bulbID] = .now.addingTimeInterval(20) }
        Task { [weak self] in
            for _ in 0..<9 {
                try? await Task.sleep(for: .seconds(2))
                guard let self, lock.withLock({ isForeground == true && silentUntil[bulbID] != nil }) else { return }
                _ = await ask(ip)
            }
        }
    }

    // MARK: Suchen

    /// Sucht alle Lampen im eigenen WLAN. Ohne Multicast-Berechtigung von Apple
    /// geht die Suchanfrage einzeln an jede Adresse im Netz, in kleinen Gruppen, damit unterwegs weniger verloren geht.
    /// - Returns: IDs der Lampen, die geantwortet haben.
    @discardableResult
    func discover(rounds: Int = 3) async -> Set<String> {
        let ips = Array(addresses().values)
        let hosts = ips + Self.localHosts().filter { !ips.contains($0) }
        let started = Date.now
        queue.sync {
            found = [:]
            listeners += 1
        }
        // Wird Lumi verlassen, endet die Suche, damit der Port fürs Widget frei ist.
        for _ in 0..<rounds where lock.withLock({ isForeground != false }) {
            for start in stride(from: 0, to: hosts.count, by: 16) {
                queue.async { [self] in
                    for host in hosts[start..<min(start + 16, hosts.count)] {
                        transmit(Self.scanRequest, to: host, port: ports.scan)
                    }
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        let result = queue.sync {
            stopListening()
            return found
        }
        remember(result)
        GoveeLog.note("LAN-Suche: \(hosts.count) Adressen, \(result.count) Lampen antworten, \(addresses().count) bekannt, \(Self.milliseconds(since: started)) ms")
        return Set(result.keys)
    }

    // MARK: Steuern

    /// Schickt Befehle direkt an die Lampe.
    /// - Parameter verify: Fragt danach nach dem Zustand und wiederholt, was unterwegs verloren ging.
    /// - Returns: Ob die Lampe geantwortet hat, ohne `verify` ob sie erreichbar sein sollte.
    func send(_ commands: [BulbCommand], to bulb: Bulb, verify: Bool) async -> Bool {
        guard let ip = address(of: bulb.id) else { return false }
        let messages = commands.compactMap(Self.message)
        guard messages.count == commands.count else { return false }
        guard !messages.isEmpty else { return true }

        guard verify else {
            await transmit(messages, to: ip)
            return true
        }
        // Über alle Versuche hinweg zuhören, damit auch eine langsame Antwort noch zählt.
        queue.sync { listeners += 1 }
        defer { queue.sync { stopListening() } }
        var hasAnswered = false
        for attempt in 0..<3 {
            await transmit(messages, to: ip)
            if let status = await ask(ip) {
                if commands.allSatisfy(status.matches) { return true }
                // Manche Lampen melden kurz noch den alten Stand.
                try? await Task.sleep(for: .milliseconds(80))
                if let status = await ask(ip), commands.allSatisfy(status.matches) { return true }
                hasAnswered = true
            }
            if hasAnswered, attempt >= 1 { break }
        }
        if hasAnswered { return true }
        noteSilence(of: bulb, ip: ip)
        return false
    }

    /// Fragt die Lampe direkt nach ihrem Zustand.
    func state(of bulb: Bulb) async -> BulbState? {
        guard let ip = address(of: bulb.id) else { return nil }
        queue.sync { listeners += 1 }
        defer { queue.sync { stopListening() } }
        for _ in 0..<2 {
            guard let status = await ask(ip) else { continue }
            return BulbState(
                isOn: status.isOn, brightness: status.brightness,
                rgb: status.kelvin > 0 ? nil : status.rgb, kelvin: status.kelvin > 0 ? status.kelvin : nil,
                isOnline: true, updatedAt: .now
            )
        }
        noteSilence(of: bulb, ip: ip)
        return nil
    }

    private func noteSilence(of bulb: Bulb, ip: String) {
        let code = queue.sync { lastSendError }
        let reason = code == 0 ? "" : " (\(String(cString: strerror(code))))"
        GoveeLog.note("LAN: „\(bulb.name)“ antwortet nicht\(reason), weiter über die Cloud")
        markSilent(bulb.id, ip: ip)
    }

    /// Mehrere Befehle an dieselbe Lampe mit kleinem Abstand, sonst gehen welche verloren.
    private func transmit(_ messages: [Data], to ip: String) async {
        for (index, message) in messages.enumerated() {
            if index > 0 { try? await Task.sleep(for: .milliseconds(30)) }
            // Erst weiter, wenn das Paket wirklich raus ist, sonst könnten sich Befehle überholen.
            await withCheckedContinuation { continuation in
                queue.async { [self] in
                    transmit(message, to: ip, port: ports.control)
                    continuation.resume()
                }
            }
        }
    }

    private func ask(_ ip: String, wait: TimeInterval = 0.25) async -> Status? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let id = UUID()
                listeners += 1
                waiting[ip, default: [:]][id] = continuation
                transmit(Self.statusRequest, to: ip, port: ports.control)
                queue.asyncAfter(deadline: .now() + wait) { [self] in
                    guard let continuation = waiting[ip]?.removeValue(forKey: id) else { return }
                    stopListening()
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    // MARK: Nachrichten

    private static let scanRequest = json(["msg": ["cmd": "scan", "data": ["account_topic": "reserve"]]])
    private static let statusRequest = json(["msg": ["cmd": "devStatus", "data": [String: Any]()]])

    static func message(for command: BulbCommand) -> Data? {
        switch command {
        case .power(let on):
            return json(["msg": ["cmd": "turn", "data": ["value": on ? 1 : 0]]])
        case .brightness(let value):
            return json(["msg": ["cmd": "brightness", "data": ["value": value]]])
        case .rgb(let value):
            let color = ["r": value >> 16 & 0xFF, "g": value >> 8 & 0xFF, "b": value & 0xFF]
            return json(["msg": ["cmd": "colorwc", "data": ["color": color, "colorTemInKelvin": 0]]])
        case .kelvin(let value):
            return json(["msg": ["cmd": "colorwc", "data": ["color": ["r": 0, "g": 0, "b": 0], "colorTemInKelvin": value]]])
        case .effect, .segments:
            return nil
        }
    }

    private static func json(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    static func status(from payload: [String: Any]) -> Status? {
        guard let power = payload["onOff"] as? Int else { return nil }
        let color = payload["color"] as? [String: Int] ?? [:]
        return Status(
            isOn: power == 1, brightness: payload["brightness"] as? Int ?? 100,
            rgb: (color["r"] ?? 0) << 16 | (color["g"] ?? 0) << 8 | (color["b"] ?? 0),
            kelvin: payload["colorTemInKelvin"] as? Int ?? 0
        )
    }

    /// Nur auf `queue`.
    private func receive(_ data: Data, from ip: String) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = (object["msg"] as? [String: Any])?["data"] as? [String: Any] else { return }
        if let device = payload["device"] as? String {
            found[device] = (payload["ip"] as? String) ?? ip
        } else if let status = Self.status(from: payload) {
            lock.withLock {
                for (id, address) in known ?? [:] where address == ip { silentUntil[id] = nil }
            }
            for continuation in (waiting.removeValue(forKey: ip) ?? [:]).values {
                stopListening()
                continuation.resume(returning: status)
            }
        }
    }

    // MARK: Netz

    private static func milliseconds(since date: Date) -> Int { Int(Date.now.timeIntervalSince(date) * 1000) }

    /// Eigene Adresse und Netzmaske im WLAN.
    private static func wifi() -> (own: UInt32, mask: UInt32)? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let address = entry.ifa_addr, let netmask = entry.ifa_netmask,
                  address.pointee.sa_family == UInt8(AF_INET), String(cString: entry.ifa_name) == "en0" else { continue }
            let own = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = netmask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            return (own, mask)
        }
        return nil
    }

    /// Unterwegs oder in einem anderen WLAN geht es ohne Warten direkt in die Cloud.
    static func isInOwnNetwork(_ ip: String) -> Bool {
        var target = in_addr()
        guard inet_pton(AF_INET, ip, &target) == 1, let wifi = wifi() else { return false }
        return UInt32(bigEndian: target.s_addr) & wifi.mask == wifi.own & wifi.mask
    }

    /// Alle Adressen im eigenen WLAN (höchstens die 254 eines /24-Netzes).
    static func localHosts() -> [String] {
        guard let wifi = wifi() else { return [] }
        let mask = max(wifi.mask, 0xFFFF_FF00)
        guard mask < 0xFFFF_FFFE else { return [] }
        let network = wifi.own & mask
        return (1..<(~mask)).map { network | $0 }.filter { $0 != wifi.own }.map { host in
            "\(host >> 24 & 0xFF).\(host >> 16 & 0xFF).\(host >> 8 & 0xFF).\(host & 0xFF)"
        }
    }

    // MARK: Socket, nur auf `queue`

    private func transmit(_ data: Data, to ip: String, port: UInt16) {
        defer { if listeners == 0 { closeSocket() } }
        guard openSocket() else { return }
        var code = Self.send(data, to: ip, port: port, over: socketFD)
        // Nach einer Pause im Hintergrund nimmt iOS der App den Socket weg.
        if ![0, EHOSTUNREACH, EHOSTDOWN, ENETUNREACH, ENETDOWN, ENOBUFS, EAGAIN].contains(code) {
            closeSocket()
            guard openSocket() else { return }
            code = Self.send(data, to: ip, port: port, over: socketFD)
        }
        lastSendError = code
    }

    private static func send(_ data: Data, to ip: String, port: UInt16, over socket: Int32) -> Int32 {
        var target = sockaddr_in()
        target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = in_port_t(port).bigEndian
        guard inet_pton(AF_INET, ip, &target.sin_addr) == 1 else { return EHOSTUNREACH }
        let sent = data.withUnsafeBytes { bytes in
            withUnsafePointer(to: &target) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(socket, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        return sent < 0 ? errno : 0
    }

    private func openSocket() -> Bool {
        if socketFD >= 0 { return true }
        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard descriptor >= 0 else { return false }
        var on: Int32 = 1
        for option in [SO_REUSEADDR, SO_REUSEPORT, SO_NOSIGPIPE] {
            setsockopt(descriptor, SOL_SOCKET, option, &on, socklen_t(MemoryLayout<Int32>.size))
        }
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)

        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = in_port_t(ports.reply).bigEndian
        local.sin_addr.s_addr = INADDR_ANY
        let isBound = withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
        guard isBound else {
            lastSendError = errno
            close(descriptor)
            return false
        }

        socketFD = descriptor
        socketGeneration += 1
        pollReplies(generation: socketGeneration)
        return true
    }

    private func closeSocket() {
        guard socketFD >= 0 else { return }
        close(socketFD)
        socketFD = -1
        socketGeneration += 1
    }

    /// Schaut alle paar Millisekunden nach Antworten, nur solange der Socket offen ist.
    /// Bewusst keine `DispatchSource`: Damit ging gemessen etwa jede fünfte erste Antwort verloren,
    /// wenn gerade eine Suche begann, und der Befehl brauchte 250 ms länger.
    private func pollReplies(generation: Int) {
        guard generation == socketGeneration, socketFD >= 0 else { return }
        readReplies(from: socketFD)
        queue.asyncAfter(deadline: .now() + .milliseconds(4)) { [weak self] in self?.pollReplies(generation: generation) }
    }

    /// Gibt den Port frei, sobald niemand mehr auf Antworten wartet.
    private func stopListening() {
        listeners -= 1
        if listeners == 0 { closeSocket() }
    }

    private func readReplies(from descriptor: Int32) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            var from = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(descriptor, &buffer, buffer.count, 0, $0, &length) }
            }
            guard count > 0 else {
                // Ein toter Socket meldet sich sonst endlos.
                if count == 0 || ![EAGAIN, EINTR, ECONNREFUSED].contains(errno), descriptor == socketFD { closeSocket() }
                return
            }
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &from.sin_addr, &text, socklen_t(INET_ADDRSTRLEN))
            let ip = text.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            receive(Data(buffer[0..<count]), from: ip)
            // Wartet niemand mehr, ist der Socket jetzt zu.
            guard descriptor == socketFD else { return }
        }
    }
}
