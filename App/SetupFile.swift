import CoreTransferable
import UniformTypeIdentifiers

extension UTType {
    static let lumiSetup = UTType(exportedAs: "de.lumi.setup")
}

/// Alles, was das zweite iPhone braucht. Enthält den API-Key, also nur direkt weitergeben.
struct SetupFile: Codable, Transferable {
    var apiKey: String?
    var config: HomeConfig

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .lumiSetup) { try JSONEncoder().encode($0) }
            .suggestedFileName("Lumi-Einrichtung.lumi")
    }
}
