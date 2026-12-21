import Foundation

/// Führt Abläufe streng nacheinander aus, auch wenn sie gleichzeitig angestoßen werden.
actor SerialGate {
    private var last: Task<Void, Never>?

    func run<Value: Sendable>(_ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let previous = last
        let task = Task {
            await previous?.value
            return try await work()
        }
        last = Task { _ = try? await task.value }
        return try await task.value
    }
}

/// Befehle, die iOS später selbst abschickt, auch bei gesperrtem iPhone.
enum BackgroundUpload {
    /// Legt die Schritte als Dateien ab und übergibt sie iOS mit ihrer Startzeit.
    /// - Parameter label: Name des Verlaufs. Jeder Auftrag heißt „Name#Birne“.
    static func enqueue(
        _ steps: [FadeStep], client: GoveeClient, session: URLSession, folder: URL, from start: Date, label: String
    ) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (step, delay) in Fade.spread(steps) {
            var request = try client.controlRequest(step.command, to: step.bulb)
            // Hintergrund-Übertragungen brauchen den Inhalt als Datei.
            let file = folder.appending(path: UUID().uuidString)
            try (request.httpBody ?? Data()).write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
            // Fehlt die Datei, beendet iOS die App, statt einen Fehler zu melden.
            guard FileManager.default.isReadableFile(atPath: file.path(percentEncoded: false)) else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            request.httpBody = nil
            let task = session.uploadTask(with: request, fromFile: file)
            task.earliestBeginDate = start.addingTimeInterval(delay)
            task.taskDescription = "\(label)#\(step.bulb.id)"
            task.resume()
        }
    }

    /// Abgebrochene Aufträge stehen bei iOS noch kurz in der Liste, sie zählen nicht mehr.
    static func open(in session: URLSession) async -> [URLSessionTask] {
        await session.allTasks.filter { $0.state == .running || $0.state == .suspended }
    }
}

extension URLSessionTask {
    /// Name des Verlaufs, zu dem der Auftrag gehört.
    var fadeLabel: String { taskDescription?.components(separatedBy: "#").first ?? "" }
    var fadeBulbID: String? { taskDescription.flatMap { $0.contains("#") ? $0.components(separatedBy: "#").last : nil } }
}
