import Foundation
import Observation
import UIKit

/// Was in der gemeinsamen Datei steht: die Einrichtung ohne Govee-Zugang, dazu wer sie wann geschrieben hat.
struct SharedHome: Codable, Equatable {
    static let fileName = "Lumi-Einrichtung.lumihome"

    var config: HomeConfig
    var updatedAt: Date
    var deviceID: String

    /// Ob diese Fassung vom anderen iPhone kommt und neuer ist als das, was dieses iPhone zuletzt geschrieben oder übernommen hat.
    func isNews(for deviceID: String, since last: Date) -> Bool {
        self.deviceID != deviceID && updatedAt > last
    }
}

/// Gleicht die Einrichtung über eine Datei in einem gemeinsamen iCloud-Drive-Ordner ab.
/// Jedes iPhone schreibt hinein, was es ändert, und übernimmt, was das andere geschrieben hat. Die neueste Fassung gewinnt.
@MainActor
@Observable
final class HomeSync {
    /// Name des gewählten Ordners, `nil` ohne Abgleich.
    private(set) var folderName: String?
    private(set) var lastSync: Date?
    private(set) var problem: String?
    /// Wird mit der Einrichtung vom anderen iPhone aufgerufen.
    var onRemoteChange: ((HomeConfig) -> Void)?

    private static let bookmarkKey = "sharedFolderBookmark"
    private static let lastWrittenKey = "sharedFolderLastWritten"
    private static let deviceKey = "sharedFolderDevice"

    /// Erkennt die eigenen Einträge in der Datei wieder.
    static let deviceID: String = {
        let defaults = UserDefaults.standard
        if let id = defaults.string(forKey: deviceKey) { return id }
        let id = UUID().uuidString
        defaults.set(id, forKey: deviceKey)
        return id
    }()

    private var folderURL: URL?
    private var document: SharedHomeDocument?
    private var pushTask: Task<Void, Never>?
    private var checkTask: Task<Void, Never>?
    private var conflictObserver: (any NSObjectProtocol)?

    /// Zeitstempel dessen, was dieses iPhone zuletzt geschrieben oder übernommen hat.
    private var lastWritten: Date {
        get { UserDefaults.standard.object(forKey: Self.lastWrittenKey) as? Date ?? .distantPast }
        set { UserDefaults.standard.set(newValue, forKey: Self.lastWrittenKey) }
    }

    var isLinked: Bool { UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil }

    // MARK: Ordner wählen

    /// Merkt sich den Ordner und schaut nach, ob dort schon eine Einrichtung liegt. Die wird nicht gleich übernommen.
    func link(folder url: URL) async throws -> SharedHome? {
        unlink()
        guard url.startAccessingSecurityScopedResource() else { throw SyncError.noAccess }
        let bookmark = try url.bookmarkData()
        UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
        folderURL = url
        folderName = Self.name(of: url)
        problem = nil
        let existing = try await openDocument()
        startChecking()
        return existing
    }

    /// Nimmt die Einrichtung aus dem Ordner an.
    func adopt(_ shared: SharedHome) {
        lastWritten = shared.updatedAt
        lastSync = .now
        onRemoteChange?(shared.config)
    }

    func unlink() {
        pushTask?.cancel()
        checkTask?.cancel()
        if let conflictObserver { NotificationCenter.default.removeObserver(conflictObserver) }
        conflictObserver = nil
        document?.close()
        document = nil
        folderURL?.stopAccessingSecurityScopedResource()
        folderURL = nil
        folderName = nil
        lastSync = nil
        problem = nil
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.lastWrittenKey)
    }

    // MARK: Laufender Abgleich

    /// Beim Öffnen der App: Ordner wiederfinden, Datei lesen, Neues übernehmen.
    func resume() async {
        guard isLinked else { return }
        if document == nil {
            do {
                try restoreFolder()
                if let shared = try await openDocument() { consider(shared) }
            } catch {
                problem = error.localizedDescription
            }
        } else {
            await reload()
        }
        startChecking()
    }

    /// Alle 10 Sekunden nachsehen, falls iCloud eine Änderung nicht von selbst meldet.
    private func startChecking() {
        checkTask?.cancel()
        checkTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                await self?.reload()
            }
        }
    }

    func pause() {
        checkTask?.cancel()
        checkTask = nil
    }

    /// Schreibt die Einrichtung nach einer kurzen Pause, damit nicht jeder Reglerschritt eine Datei erzeugt.
    func push(_ config: HomeConfig, now: Bool = false) {
        guard isLinked else { return }
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            if !now { try? await Task.sleep(for: .seconds(1.5)) }
            guard !Task.isCancelled, let self else { return }
            await write(config)
        }
    }

    // MARK: Innereien

    private func restoreFolder() throws {
        guard let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { throw SyncError.noAccess }
        var isStale = false
        let url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &isStale)
        guard url.startAccessingSecurityScopedResource() else { throw SyncError.noAccess }
        if isStale, let fresh = try? url.bookmarkData() { UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey) }
        folderURL = url
        folderName = Self.name(of: url)
    }

    /// Der oberste Ordner von „Auf meinem iPhone“ heißt intern anders.
    private static func name(of url: URL) -> String {
        url.lastPathComponent == "File Provider Storage" ? "Auf meinem iPhone" : url.lastPathComponent
    }

    /// Öffnet die Datei im Ordner. Gibt es noch keine, bleibt das Dokument leer, bis etwas geschrieben wird.
    private func openDocument() async throws -> SharedHome? {
        guard let folderURL else { throw SyncError.noAccess }
        let fileURL = folderURL.appending(path: SharedHome.fileName)
        let document = SharedHomeDocument(fileURL: fileURL)
        document.onLoad = { [weak self] shared in Task { @MainActor in self?.consider(shared) } }
        self.document = document
        conflictObserver = NotificationCenter.default.addObserver(
            forName: UIDocument.stateChangedNotification, object: document, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.resolveConflicts() }
        }
        // Eine Datei in iCloud ist vielleicht noch nicht heruntergeladen.
        try? FileManager.default.startDownloadingUbiquitousItem(at: fileURL)
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else { return nil }
        guard await open(document) else { throw SyncError.unreadable }
        return document.shared
    }

    private func write(_ config: HomeConfig) async {
        guard let document, let folderURL else { return }
        let shared = SharedHome(config: config, updatedAt: .now, deviceID: Self.deviceID)
        document.shared = shared
        lastWritten = shared.updatedAt
        let fileURL = folderURL.appending(path: SharedHome.fileName)
        let exists = FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false))
        let saved = await withCheckedContinuation { continuation in
            document.save(to: fileURL, for: exists ? .forOverwriting : .forCreating) { continuation.resume(returning: $0) }
        }
        if saved {
            lastSync = .now
            problem = nil
        } else {
            problem = "Die Datei im gemeinsamen Ordner ließ sich nicht schreiben."
        }
    }

    /// Liest die Datei neu. iCloud meldet Änderungen meist von selbst, das hier ist die Sicherheit.
    private func reload() async {
        guard let document, let folderURL else { return }
        let fileURL = folderURL.appending(path: SharedHome.fileName)
        try? FileManager.default.startDownloadingUbiquitousItem(at: fileURL)
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else { return }
        if document.documentState.contains(.closed) {
            if await open(document), let shared = document.shared { consider(shared) }
        } else {
            await withCheckedContinuation { continuation in
                document.revert(toContentsOf: fileURL) { _ in continuation.resume() }
            }
        }
    }

    /// Die Abschlussblöcke von `UIDocument` kommen auf der Hauptwarteschlange an.
    private func open(_ document: SharedHomeDocument) async -> Bool {
        await withCheckedContinuation { continuation in
            document.open { continuation.resume(returning: $0) }
        }
    }

    /// Übernimmt, was vom anderen iPhone kommt und neuer ist.
    private func consider(_ shared: SharedHome) {
        guard shared.isNews(for: Self.deviceID, since: lastWritten) else { return }
        GoveeLog.note("Einrichtung vom anderen iPhone übernommen, Stand \(shared.updatedAt.formatted(date: .omitted, time: .shortened))")
        adopt(shared)
    }

    /// Haben beide gleichzeitig geschrieben, gewinnt die neueste Fassung.
    private func resolveConflicts() {
        guard let document, document.documentState.contains(.inConflict),
              let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: document.fileURL), !versions.isEmpty else { return }
        let current = NSFileVersion.currentVersionOfItem(at: document.fileURL)
        let newest = (versions + [current].compactMap { $0 }).max { ($0.modificationDate ?? .distantPast) < ($1.modificationDate ?? .distantPast) }
        if let newest, newest != current { _ = try? newest.replaceItem(at: document.fileURL) }
        for version in versions { version.isResolved = true }
        try? NSFileVersion.removeOtherVersionsOfItem(at: document.fileURL)
        Task { await reload() }
    }

    enum SyncError: LocalizedError {
        case noAccess, unreadable

        var errorDescription: String? {
            switch self {
            case .noAccess: "Lumi darf den Ordner nicht öffnen. Bitte noch einmal wählen."
            case .unreadable: "Die Datei im Ordner ließ sich nicht lesen."
            }
        }
    }
}

/// Die Datei selbst. `UIDocument` lädt nach, sobald iCloud eine neue Fassung bringt.
private final class SharedHomeDocument: UIDocument {
    var shared: SharedHome?
    var onLoad: ((SharedHome) -> Void)?

    override func contents(forType typeName: String) throws -> Any {
        try JSONEncoder().encode(shared)
    }

    override func load(fromContents contents: Any, ofType typeName: String?) throws {
        guard let data = contents as? Data, !data.isEmpty else { return }
        let decoded = try JSONDecoder().decode(SharedHome.self, from: data)
        shared = decoded
        onLoad?(decoded)
    }
}
