import Foundation
import os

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
            task.taskDescription = "\(label)#\(step.bulb.id)#\(step.command.logName)"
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
    var fadeBulbID: String? {
        guard let parts = taskDescription?.components(separatedBy: "#"), parts.count >= 2 else { return nil }
        return parts[1]
    }
    /// Der Befehl, kurz, fürs Protokoll.
    var fadeCommand: String? {
        guard let parts = taskDescription?.components(separatedBy: "#"), parts.count >= 3 else { return nil }
        return parts[2]
    }
}

extension BulbCommand {
    /// Kurzform fürs Protokoll, etwa „an“, „hell 5“, „farbe 040404“, „abschnitt 0-2 FFA657“.
    var logName: String {
        switch self {
        case .power(let on): on ? "an" : "aus"
        case .brightness(let value): "hell \(value)"
        case .rgb(let value): String(format: "farbe %06X", value)
        case .kelvin(let value): "weiss \(value)"
        case .effect(let effect): "effekt \(effect.name)"
        case .segments(let indices, let rgb): String(format: "abschnitt %@ %06X", indices.map(String.init).joined(separator: ","), rgb)
        }
    }
}

/// Schreibt ins Protokoll, wann iOS die vorbereiteten Befehle wirklich abschickt und was Govee antwortet.
final class BackgroundUploadLog: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = BackgroundUploadLog()

    private struct State {
        var bodies: [Int: Data] = [:]
        var counts: [String: Int] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        state.withLock { $0.bodies[dataTask.taskIdentifier, default: Data()].append(data) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let label = task.fadeLabel
        let (body, count) = state.withLock { state -> (Data?, Int) in
            let body = state.bodies.removeValue(forKey: task.taskIdentifier)
            let count = state.counts[label, default: 0] + 1
            state.counts[label] = count
            return (body, count)
        }
        if (error as? URLError)?.code == .cancelled { return }
        let status = (task.response as? HTTPURLResponse)?.statusCode
        let answer = Self.answer(in: body)
        let isFine = error == nil && status == 200 && answer.code == 200
        // Ein Verlauf sind einige hundert Aufträge: Erfolge nur als Stichprobe, Fehler immer, Probeläufe ganz.
        guard !isFine || count == 1 || count % 25 == 0 || label.hasPrefix("trial-") else { return }
        var text = "Hintergrund \(label.isEmpty ? "?" : label), Auftrag \(count), Birne \(task.fadeBulbID ?? "?"), \(task.fadeCommand ?? "?"): "
        if let error {
            text += "Fehler: \(error.localizedDescription)"
        } else {
            text += "HTTP \(status ?? 0)"
            if let message = answer.message, answer.code != 200 { text += ", Govee: \(message)" }
        }
        if let planned = task.earliestBeginDate {
            text += String(format: ", %.0f s nach Plan", Date.now.timeIntervalSince(planned))
        }
        GoveeLog.note(text)
    }

    private static func answer(in body: Data?) -> (code: Int?, message: String?) {
        guard let body, let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return (nil, nil) }
        return (json["code"] as? Int, json["msg"] as? String)
    }
}
