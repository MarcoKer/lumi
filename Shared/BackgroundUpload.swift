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
    /// Legt den Befehl als Datei ab und übergibt ihn iOS mit Startzeit.
    static func enqueue(
        _ command: BulbCommand, to bulb: Bulb, client: GoveeClient, session: URLSession,
        folder: URL, at date: Date, label: String
    ) throws {
        var request = try client.controlRequest(command, to: bulb)
        // Hintergrund-Übertragungen brauchen den Inhalt als Datei.
        let file = folder.appending(path: UUID().uuidString)
        try (request.httpBody ?? Data()).write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
        // Fehlt die Datei, beendet iOS die App, statt einen Fehler zu melden.
        guard FileManager.default.isReadableFile(atPath: file.path(percentEncoded: false)) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        request.httpBody = nil
        let task = session.uploadTask(with: request, fromFile: file)
        task.earliestBeginDate = date
        task.taskDescription = label
        task.resume()
    }
}
