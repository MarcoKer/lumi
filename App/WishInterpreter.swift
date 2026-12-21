import Foundation
import FoundationModels

/// Für Sätze, die `CommandParser` nicht kennt, etwa „mir ist es hier zu ungemütlich“.
/// Fragt Apples Sprachmodell auf dem iPhone, nichts davon verlässt das Gerät.
enum WishInterpreter {
    static func interpret(_ sentence: String, config: HomeConfig) async -> [CommandParser.Result]? {
        guard #available(iOS 26.0, *), case .available = SystemLanguageModel.default.availability else { return nil }
        let places = (config.rooms.map(\.name) + config.lamps.map(\.name)).joined(separator: ", ")
        let session = LanguageModelSession(instructions: """
        Du steuerst Lampen in einer Wohnung. Übersetze den Wunsch in genau eine Aktion.
        Räume und Lampen: \(places).
        Beispiele: „hier ist es ungemütlich“ → gemütlich. „wir haben heute ein Date“ → romantisch. „das wirkt so steril“ → wärmer. \
        „ich bin müde“ → gedimmt. „ich muss mich konzentrieren“ → konzentriert. „ich finde meine Schlüssel nicht“ → ganz hell. \
        „wir sind dann mal weg“ → aus.
        Hat der Satz nichts mit Licht oder der Stimmung im Zimmer zu tun, ist die Aktion „keine“.
        """)
        guard let wish = try? await session.respond(to: sentence, generating: Wish.self, options: .init(sampling: .greedy)).content,
              let action = wish.lightAction else { return nil }
        // Den Ort nur übernehmen, wenn er wirklich im Satz vorkommt, sonst rät das Modell.
        let target = CommandParser(config: config).parse("\(wish.place) an")?.target ?? .automatic
        let isNamed = CommandParser.normalize(sentence).contains(CommandParser.normalize(wish.place)) && !wish.place.isEmpty
        return [.init(target: isNamed ? target : .automatic, action: action)]
    }
}

@available(iOS 26.0, *)
@Generable
private struct Wish {
    @Guide(description: "Name des Raums oder der Lampe aus der Liste, leer wenn keiner genannt ist")
    var place: String

    @Guide(description: "Was mit dem Licht passieren soll", .anyOf([
        "keine", "an", "aus", "heller", "dunkler", "ganz hell", "gedimmt", "wärmer", "kälter",
        "gemütlich", "romantisch", "Filmabend", "konzentriert", "Sonnenuntergang", "Nachtlicht",
        "rot", "orange", "gelb", "grün", "türkis", "blau", "lila", "pink", "weiß",
    ]))
    var action: String

    var lightAction: LightAction? {
        action == "keine" ? nil : CommandParser(config: HomeConfig()).parse(action)?.action
    }
}
