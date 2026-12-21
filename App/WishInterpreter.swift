import Foundation
import FoundationModels

/// Für Sätze, die `CommandParser` nicht kennt, etwa „mir ist es hier zu ungemütlich“.
/// Fragt Apples Sprachmodell auf dem iPhone, nichts davon verlässt das Gerät.
enum WishInterpreter {
    static func interpret(_ sentence: String, config: HomeConfig) async -> [CommandParser.Result]? {
        guard #available(iOS 26.0, *), case .available = SystemLanguageModel.default.availability else { return nil }
        let places = (config.rooms.map(\.name) + config.lamps.map(\.name)).joined(separator: ", ")
        let session = LanguageModelSession(instructions: """
        Du steuerst nur das Licht in einer Wohnung. Entscheide zuerst, ob der Satz ein Wunsch für Licht, Farbe oder Stimmung \
        im Zimmer ist oder beschreibt, wie sich jemand dort fühlt. Wissensfragen, Musik, Wetter, Termine und Kochen sind es nicht.
        Räume und Lampen: \(places).
        Beispiele für Stimmungen: „hier ist es ungemütlich“ → gemütlich. „wir haben heute ein Date“ → romantisch. \
        „das wirkt so steril“ → wärmer. „ich bin müde“ → gedimmt. „ich muss mich konzentrieren“ → konzentriert. \
        „ich finde meine Schlüssel nicht“ → ganz hell. „wir sind dann mal weg“ → aus.
        Nennt der Satz ein Vorbild wie einen Ort, eine Pflanze, ein Tier oder eine Jahreszeit, wähle die Farbe, die man damit \
        verbindet: „wie am Meer“ → türkis. „wie eine Orange“ → orange. „wie im Dschungel“ → dunkelgrün. „wie eine Rose“ → dunkelrot.
        """)
        guard let wish = try? await session.respond(to: sentence, generating: Wish.self, options: .init(sampling: .greedy)).content,
              !wish.actions.isEmpty else { return nil }
        // Den Ort nur übernehmen, wenn er wirklich im Satz vorkommt, sonst rät das Modell.
        let target = CommandParser(config: config).parse("\(wish.place) an")?.target ?? .automatic
        let isNamed = CommandParser.normalize(sentence).contains(CommandParser.normalize(wish.place)) && !wish.place.isEmpty
        return wish.actions.map { .init(target: isNamed ? target : .automatic, action: $0) }
    }
}

@available(iOS 26.0, *)
@Generable
private struct Wish {
    @Guide(description: "Ob der Satz ein Wunsch für Licht, Farbe oder Stimmung im Zimmer ist")
    var isAboutLight: Bool

    @Guide(description: "Name des Raums oder der Lampe aus der Liste, leer wenn keiner genannt ist")
    var place: String

    // Benannte Farben statt Zahlen: Farbwerte mischt das kleine Modell nicht zuverlässig.
    @Guide(description: "Was mit dem Licht passieren soll", .anyOf([
        "an", "aus", "heller", "dunkler", "ganz hell", "gedimmt", "wärmer", "kälter",
        "gemütlich", "romantisch", "Filmabend", "konzentriert", "lesen", "normal", "Sonnenuntergang", "Nachtlicht", "warmweiß", "weiß",
        "rot", "dunkelrot", "orange", "gelb", "gold", "grün", "hellgrün", "dunkelgrün", "mint", "türkis", "hellblau", "blau", "dunkelblau",
        "lila", "lavendel", "flieder", "pink", "rosa", "koralle", "pfirsich", "magenta", "kräftiger", "blasser",
    ]))
    var action: String

    var actions: [LightAction] {
        guard isAboutLight else { return [] }
        return CommandParser(config: HomeConfig()).parse(action).map { [$0.action] } ?? []
    }
}
