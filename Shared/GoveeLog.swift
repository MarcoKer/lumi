import Foundation

/// Protokoll der letzten Govee-Anfragen und -Antworten zur Fehlersuche. Der API-Key wird nie mitgeschrieben.
/// Geschrieben wird angehängt und auf einer eigenen Warteschlange, damit nichts auf Befehle wartet.
enum GoveeLog {
    private static let queue = DispatchQueue(label: "lumi.govee-log", qos: .utility)
    private static let maxBytes: UInt64 = 600_000

    static var url: URL {
        HomeStore.shared.directory.appending(path: "Library/Caches/govee-log.txt")
    }

    static func record(_ request: URLRequest, status: Int?, response: Data?, error: String? = nil, since started: Date) {
        let path = request.url?.path() ?? "?"
        let body = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let limit = path.hasSuffix("user/devices") ? 120_000 : 4_000
        let answer = response.flatMap { String(data: $0.prefix(limit), encoding: .utf8) } ?? ""
        append("""
        ── \(stamp) \(request.httpMethod ?? "") \(path) \(Int(Date.now.timeIntervalSince(started) * 1000)) ms
        → \(body)
        ← \(status.map(String.init) ?? "-") \(error ?? "") \(answer)

        """)
    }

    static func note(_ text: String) {
        append("── \(stamp) \(text)\n\n")
    }

    /// Uhrzeit und ob App oder Widget geschrieben hat.
    private static var stamp: String {
        let source = Bundle.main.bundlePath.hasSuffix(".appex") ? "[Widget]" : "[App]"
        return "\(Date.now.formatted(.iso8601)) \(source)"
    }

    /// Wartet, bis alles geschrieben ist. iOS hält die App nach einem Siri-Befehl sofort wieder an.
    static func flush() { queue.sync {} }

    static func read() -> String {
        queue.sync { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
    }

    private static func append(_ text: String) {
        let url = url
        queue.async {
            let files = FileManager.default
            if !files.fileExists(atPath: url.path()) {
                try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                files.createFile(atPath: url.path(), contents: nil)
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            try? handle.write(contentsOf: Data(text.utf8))
            // Selten: wird die Datei zu groß, bleibt nur die neuere Hälfte.
            if size > maxBytes, let data = try? Data(contentsOf: url) {
                try? data.suffix(Int(maxBytes / 2)).write(to: url, options: .atomic)
            }
        }
    }
}
