import Foundation
import Testing
@testable import Lumi

/// Sätze, wie man sie wirklich sagt.
struct SpeechTests {
    private let config: HomeConfig = {
        var config = DemoBackend.config()
        config.isDemo = false
        config.effects = ["DEMO": ["Rainbow", "Candlelight", "Aurora"].map { LightEffect(name: $0, paramID: 1, id: 1) }]
        return config
    }()

    /// Kurzschreibweise: „Wohnzimmer:off“, „alles:off“, „-:dim“ ohne Raum, „?Wohnzimmer“ für Fragen.
    private func understood(_ sentence: String, _ config: HomeConfig) -> String {
        func name(_ target: LightTarget) -> String {
            switch target {
            case .automatic: "-"
            case .all: "alles"
            case .room(let id): config.room(id)?.name ?? "?"
            case .lamp(let id): config.lamp(id)?.name ?? "?"
            }
        }
        switch CommandParser(config: config).understand(sentence) {
        case nil: return "nichts"
        case .status(let target): return "?" + name(target)
        case .commands(let commands):
            return commands.map { "\(name($0.target)):\($0.action.id)" + ($0.delayMinutes.map { "@\($0)" } ?? "") }.joined(separator: " ")
        }
    }

    @Test(arguments: [
        // Dimmen und Helligkeit
        ("Wohnzimmer dimmen", "Wohnzimmer:dim"), ("dimm das Licht im Wohnzimmer", "Wohnzimmer:dim"),
        ("kannst du bitte das Wohnzimmer dimmen", "Wohnzimmer:dim"), ("dimm mal ein bisschen", "-:dimmer"),
        ("dimme das Schlafzimmer auf 20 Prozent", "Schlafzimmer:bri:20"), ("Schlafzimmer auf dreißig Prozent", "Schlafzimmer:bri:30"),
        ("stell die Küche auf 40", "Küche:bri:40"), ("fünfundzwanzig Prozent im Wohnzimmer", "Wohnzimmer:bri:25"),
        ("mach es viel heller", "-:step:3"), ("Wohnzimmer deutlich dunkler", "Wohnzimmer:step:-3"),
        ("ein bisschen heller bitte", "-:brighter"), ("mach die Küche ganz hell", "Küche:bri:100"),
        ("Küche auf volle Helligkeit", "Küche:bri:100"), ("Schlafzimmer nur halb so hell", "Schlafzimmer:bri:50"),
        ("es ist zu hell im Schlafzimmer", "Schlafzimmer:dim"), ("mir ist zu dunkel hier", "-:brighter"),
        ("das blendet", "-:dim"), ("ich kann nichts sehen", "-:step:3"), ("mach mal weniger Licht", "-:dimmer"),
        // Um einen Wert heller oder dunkler
        ("mach das Licht im Wohnzimmer um 5 Prozent höher", "Wohnzimmer:change:5"), ("Wohnzimmer um 5 % niedriger", "Wohnzimmer:change:-5"),
        ("mach es 10 Prozent heller", "-:change:10"), ("Küche um zwanzig Prozent dunkler", "Küche:change:-20"),
        ("dimm das Schlafzimmer um 15 Prozent", "Schlafzimmer:change:-15"), ("senk das Licht im Wohnzimmer um 7 Prozent ab", "Wohnzimmer:change:-7"),
        ("erhöhe die Helligkeit um etwa 12 Prozent", "-:change:12"), ("Wohnzimmer um 5 runter", "Wohnzimmer:change:-5"),
        ("30 Prozent weniger Licht", "-:change:-30"), ("noch 10 Prozent mehr im Schlafzimmer", "Schlafzimmer:change:10"),
        ("um 10 Prozent heller und wärmer", "-:change:10 -:warmer"), ("mach das Licht im Wohnzimmer auf 30 %", "Wohnzimmer:bri:30"),
        // „Auf“ bleibt ein fester Wert, „um“ ohne Richtung ist keiner
        ("dreh die Küche runter auf 30 Prozent", "Küche:bri:30"), ("dimme das Licht auf etwa 20 Prozent", "-:bri:20"),
        ("senke das Schlafzimmer auf 25 Prozent", "Schlafzimmer:bri:25"), ("mach um 10 Prozent wärmer", "-:warmer"),
        ("mach das Licht höher", "-:brighter"), ("Wohnzimmer niedriger", "Wohnzimmer:dimmer"),
        // An und aus
        ("Licht aus", "-:off"), ("Wohnzimmer Licht an", "Wohnzimmer:on"), ("Licht im Schlafzimmer", "Schlafzimmer:on"),
        ("schalte bitte das Licht in der Küche ein", "Küche:on"), ("schalt die Küche ab", "Küche:off"),
        ("mach das rote Licht im Wohnzimmer aus", "Wohnzimmer:off"), ("kannst du überall das Licht ausmachen", "alles:off"),
        ("mach das Licht im Wohnzimmer wieder an", "Wohnzimmer:on"), ("lösch das Licht in der Küche", "Küche:off"),
        // Zusammengesetzte Wörter
        ("Wohnzimmerlicht aus", "Wohnzimmer:off"), ("mach das Schlafzimmerlicht rot", "Schlafzimmer:color:rot"),
        ("Küchenbeleuchtung dimmen", "Küche:dim"), ("Küchenlampen dimmen", "Küchenlampe:dim"), ("schalte die Wohnzimmerbeleuchtung ein", "Wohnzimmer:on"),
        ("ist das Wohnzimmerlicht noch an?", "?Wohnzimmer"), ("Wohnzimmerlicht und Küchenlicht aus", "Wohnzimmer:off Küche:off"),
        // Farben und Weißton
        ("mach Wohnzimmer rot", "Wohnzimmer:color:rot"), ("ich hätte gern blaues Licht im Schlafzimmer", "Schlafzimmer:color:blau"),
        ("Wohnzimmer hellblau", "Wohnzimmer:rgb:7566335"), ("warmes Licht im Wohnzimmer", "Wohnzimmer:ct:2700"),
        ("das Licht ist mir zu kalt", "-:warmer"), ("Küche Tageslicht", "Küche:ct:6500"), ("mach es etwas wärmer", "-:warmer"),
        // In Richtung einer Farbe
        ("Wohnzimmer bläulicher", "Wohnzimmer:tint:blau:35"), ("mach es etwas rötlicher", "-:tint:rot:22"),
        ("Wohnzimmer viel grünlicher", "Wohnzimmer:tint:gruen:60"), ("mach das Licht blauer", "-:tint:blau:35"),
        ("ein bisschen mehr rot im Wohnzimmer", "Wohnzimmer:tint:rot:22"), ("mach es ein bisschen gelber", "-:tint:gelb:22"),
        ("Schlafzimmer weniger pink", "Schlafzimmer:tint:pink:-35"), ("nicht so blau bitte", "-:tint:blau:-35"),
        ("das ist mir zu grün", "-:tint:gruen:-35"), ("mach das Licht bläulich", "-:tint:blau:35"), ("violetter", "-:tint:lila:35"),
        ("Wohnzimmer kräftiger", "Wohnzimmer:sat:35"), ("mach die Farbe etwas blasser", "-:sat:-22"), ("weniger bunt", "-:sat:-35"),
        ("mach so wie am Strand", "-:rgb:16757852"), ("Herbststimmung im Wohnzimmer", "Wohnzimmer:rgb:16742943"),
        ("eine Farbe wie Lavendel", "-:rgb:10849279"), ("Farbe wie eine Zitrone", "-:rgb:16771387"), ("mir ist kalt", "-:warmer"), ("mach kaltes Licht", "-:ct:6500"),
        ("mach blaues Licht", "-:color:blau"), ("Wohnzimmer violett", "Wohnzimmer:color:lila"), ("viel wärmer", "-:ct:2200"),
        // Stimmungen und Effekte
        ("mach es im Wohnzimmer gemütlich", "Wohnzimmer:scene:cozy"), ("wir schauen einen Film", "-:scene:film"),
        ("Regenbogen im Wohnzimmer", "Wohnzimmer:effect:Rainbow"), ("mach Kerzenlicht", "-:effect:Candlelight"),
        // Mehrere Befehle in einem Satz
        ("Wohnzimmer und Küche aus", "Wohnzimmer:off Küche:off"), ("Wohnzimmer rot und Küche aus", "Wohnzimmer:color:rot Küche:off"),
        ("Wohnzimmer rot und auf 30 Prozent", "Wohnzimmer:color:rot Wohnzimmer:bri:30"),
        ("mach das Wohnzimmer blau auf 40 Prozent", "Wohnzimmer:color:blau Wohnzimmer:bri:40"),
        ("rot im Wohnzimmer und in der Küche", "Wohnzimmer:color:rot Küche:color:rot"),
        ("Wohnzimmer, Küche und Schlafzimmer an", "Wohnzimmer:on Küche:on Schlafzimmer:on"),
        ("alles aus außer Schlafzimmer", "Wohnzimmer:off Küche:off"),
        ("mach alles aus bis auf die Stehlampe", "Deckenlampe:off Schlafzimmer:off Küche:off"),
        ("mach das Licht im Wohnzimmer an und wärmer", "Wohnzimmer:on Wohnzimmer:warmer"),
        ("Licht im Schlafzimmer an, rot und auf 20 Prozent", "Schlafzimmer:on Schlafzimmer:color:rot Schlafzimmer:bri:20"),
        ("Wohnzimmer wärmer und etwas dunkler", "Wohnzimmer:warmer Wohnzimmer:dimmer"), ("Licht im Wohnzimmer dimmen", "Wohnzimmer:dim"),
        // Zeiten
        ("mach das Wohnzimmer in einer Viertelstunde aus", "Wohnzimmer:off@15"), ("in anderthalb Stunden alles aus", "alles:off@90"),
        ("in zwanzig Minuten Licht aus", "-:off@20"),
        // Gute Nacht und Fragen
        ("wir gehen jetzt schlafen", "alles:off"), ("Gute Nacht Schlafzimmer", "Schlafzimmer:off"),
        ("ist im Wohnzimmer noch Licht an?", "?Wohnzimmer"), ("was ist noch an?", "?alles"), ("wie hell ist das Schlafzimmer?", "?Schlafzimmer"),
        // Einzelne Lampen, Genitiv
        ("Stehlampe dimmen", "Stehlampe:dim"), ("mach den Nachttisch links rot", "Nachttisch links:color:rot"),
        // Nichts mit Licht
        ("wie wird das Wetter morgen", "nichts"), ("kauf Brot und Milch", "nichts"), ("trotzdem danke", "nichts"),
    ])
    func sentences(sentence: String, expected: String) {
        #expect(understood(sentence, config) == expected)
    }

    @Test func plugIsUnderstood() {
        var config = config
        config.add(plug: .plug(id: "X", name: "Weihnachtsbaum"), to: nil)
        #expect(understood("mach den Weihnachtsbaum an", config) == "Weihnachtsbaum:on")
        #expect(!understood("alles aus außer Schlafzimmer", config).contains("Weihnachtsbaum"))
    }

    @Test func dimmingIsClearlyVisible() {
        #expect(LightPlanner.dimmed(100) == 35 && LightPlanner.dimmed(40) == 14 && LightPlanner.dimmed(6) == 5 && LightPlanner.dimmed(nil) == 30)
        #expect(LightPlanner.stepped(20, by: 3) == 70 && LightPlanner.stepped(100, by: -3) == 50 && LightPlanner.stepped(100, by: 3) == 100)
    }

    /// Rechnet den Wunsch für die Stehlampe aus.
    private func command(_ action: LightAction, from state: BulbState, bulb: Bulb? = nil) throws -> BulbCommand? {
        var config = config
        if let bulb { config.bulbs[3] = bulb }
        let lamp = config.lamps.first { $0.name == "Stehlampe" }!
        return try LightPlanner.plan(action, target: .lamp(lamp.id), config: config, states: ["demo-4": state]).steps.first?.commands.first
    }

    private func rgb(_ command: BulbCommand?) throws -> (red: Int, green: Int, blue: Int) {
        guard case .rgb(let value) = try #require(command) else { Issue.record("keine Farbe: \(String(describing: command))"); return (0, 0, 0) }
        return (value >> 16 & 0xFF, value >> 8 & 0xFF, value & 0xFF)
    }

    @Test func tintMovesTowardColor() throws {
        let red = BulbState(isOn: true, brightness: 50, rgb: 0xFF0000), white = BulbState(isOn: true, brightness: 50, kelvin: 2700)
        let purple = try rgb(command(.tint(.blau, 35), from: red))
        #expect(purple.red == 255 && purple.blue > 100 && purple.green == 0)
        // Weiß wird hellblau, nicht rosa.
        let bluish = try rgb(command(.tint(.blau, 35), from: white))
        #expect(bluish.blue == 255 && bluish.red == bluish.green && bluish.red < 200)
        let reddish = try rgb(command(.tint(.rot, 35), from: white))
        #expect(reddish.red == 255 && reddish.green < 160 && reddish.blue < reddish.green)
        // Mehrmals „bläulicher“ kommt bei Blau an.
        var state = red
        for _ in 0..<8 {
            let next = try command(.tint(.blau, 35), from: state)
            try #require(next).apply(to: &state)
        }
        #expect(try rgb(.rgb(state.rgb!)).red < 60)
    }

    @Test func tintAwayAndOnWhiteBulbs() throws {
        let blue = BulbState(isOn: true, brightness: 50, rgb: 0x0000FF), white = BulbState(isOn: true, brightness: 50, kelvin: 4000)
        #expect(try rgb(command(.tint(.blau, -35), from: blue)).red > 80)
        #expect(try command(.tint(.blau, -35), from: white) == .kelvin(3300), "Weißes Licht, das zu blau ist, wird wärmer")
        #expect(try command(.tint(.gelb, -35), from: white) == .kelvin(4700))
        var plain = DemoBackend.bulbs[3]
        plain.supportsColor = false
        #expect(try command(.tint(.blau, 35), from: white, bulb: plain) == .kelvin(4700))
        #expect(try command(.tint(.rot, 35), from: white, bulb: plain) == .kelvin(3300))
    }

    @Test func saturationChangesOnlyIntensity() throws {
        let pastel = BulbState(isOn: true, brightness: 50, rgb: 0x8080FF)
        #expect(try rgb(command(.saturation(30), from: pastel)).red < 0x60 && rgb(command(.saturation(-30), from: pastel)).red > 0xB0)
        #expect(try command(.saturation(30), from: BulbState(isOn: true, brightness: 50, kelvin: 2700)) == .brightness(70))
    }

    @Test func cozyUsesWarmestWhiteOfEachLamp() throws {
        var ceiling = DemoBackend.bulbs[3]
        ceiling.kelvinMin = 2200
        let state = BulbState(isOn: true, brightness: 100, kelvin: 5000)
        #expect(try command(.preset(.cozy), from: state, bulb: ceiling) == .kelvin(2300))
        #expect(try command(.preset(.cozy), from: state) == .kelvin(2700))
    }

    @Test func dimmingDarkRoomTurnsItOnSoftly() throws {
        let plan = try LightPlanner.plan(.dim, target: room("Küche", in: config), config: config, states: [:])
        #expect(plan.steps.first?.commands == [.power(true), .brightness(30)])
    }

    @Test func statusAnswersInWords() async {
        let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        store.save(config)
        let controller = LightController(store: store, backend: DemoBackend(store: store))
        #expect(await controller.status(of: .all) == "Es ist alles aus.")
        store.merge(states: ["demo-4": BulbState(isOn: true, brightness: 40, isOnline: true, updatedAt: .now)])
        #expect(await controller.status(of: .all) == "An ist nur noch: Wohnzimmer.")
        #expect(await controller.status(of: room("Wohnzimmer", in: config)) == "Wohnzimmer ist an, auf 40 Prozent.")
        #expect(await controller.status(of: room("Küche", in: config)) == "Küche ist aus.")
    }

    /// Was mit Siri direkt gehen muss, steht wörtlich in der Liste. Auf Synonyme ist kein Verlass.
    @Test func everydaySiriSentencesAreRegistered() {
        var config = config
        config.rooms.removeAll { $0.name == "Küche" }
        let titles = Set(LightCommandEntity.all(in: config).map(\.title))
        for title in [
            "im Wohnzimmer dimmen", "im Wohnzimmer an und wärmer", "im Schlafzimmer an und gemütlich", "im Wohnzimmer an und rot", "im Wohnzimmer aus",
            "im Wohnzimmer bläulicher", "im Wohnzimmer Gemütlich", "im Wohnzimmer normal", "im Wohnzimmer Lesen", "im Wohnzimmer ausmachen", "im Wohnzimmer wärmer und dunkler", "im Wohnzimmer ganz hell",
            "Wohnzimmer dimmen", "dimmen", "aus", "wärmer", "überall aus", "Stehlampe an",
        ] { #expect(titles.contains(title), "\(title) fehlt") }
    }

    @Test func commandIDsSurviveAndOldOnesStillWork() throws {
        let levels = LevelCommandEntity.all(in: config).map(\.command), power = PowerCommandEntity.all(in: config).map(\.command)
        for entity in LightCommandEntity.all(in: config) + levels + power {
            let copy = try #require(LightCommandEntity(id: entity.id, config: config))
            #expect(copy.id == entity.id && copy.title == entity.title && copy.commands == entity.commands)
        }
        let living = room("Wohnzimmer", in: config)
        let old = try #require(LightCommandEntity(id: "\(living.id)|color:rot", config: config))
        #expect(old.title == "im Wohnzimmer rot" && old.commands == [.init(target: living, action: .color(.rot))])
    }

    @Test func switchingOnWithWishGivesClearResult() {
        let living = room("Wohnzimmer", in: config), kitchen = room("Küche", in: config)
        let settled = CommandParser.settled([.init(target: living, action: .on), .init(target: living, action: .warmer), .init(target: kitchen, action: .warmer)])
        #expect(settled.map(\.action) == [.on, .warmWhite, .warmer])
        #expect(["Küche", "Flur", "Dachterrasse", "Balkon", "Speisekammer"].map { Room(name: $0).spokenPlace }
            == ["in der Küche", "im Flur", "auf der Dachterrasse", "auf dem Balkon", "in der Speisekammer"])
    }

    /// „Mach das Licht im Büro dunkler“ hat das Wohnzimmer gedimmt, weil Siri das neue Büro noch nicht kannte und den ersten Raum nahm.
    @Test func newRoomIsNeverMistakenForAnotherOne() async {
        var config = config
        config.rooms.append(Room(name: "Büro", symbol: "desktopcomputer"))
        let titles = Set(LightCommandEntity.all(in: config).map(\.title))
        for wish in ["an", "aus", "dimmen", "dunkler", "dunkler machen", "heller", "normal"] { #expect(titles.contains("im Büro \(wish)"), "\(wish) fehlt") }

        func heard(_ text: String) -> [String] { SpokenRoomEntity.matching(text, in: config).map(\.name) }
        for text in ["Büro", "im Büro", "das Bürolicht", "büro bitte"] { #expect(heard(text) == ["Büro"], "\(text)") }
        #expect(heard("Wohnzimmer") == ["Wohnzimmer"] && heard("alle") == ["Alle Lampen"])
        #expect(heard("Hobbykeller").isEmpty && heard("").isEmpty)
        // Ohne Treffer soll Siri nachfragen statt zu raten.
        #expect(await SpokenRoomQuery().defaultResult() == nil)
    }

    /// Drei Räume und zehn Lampen, so wie bei uns: Der dritte Raum darf keine alltäglichen Sätze verdrängen.
    @Test func threeRoomsKeepEverydaySentences() {
        var config = HomeConfig()
        config.rooms = ["Wohnzimmer", "Schlafzimmer", "Büro"].map { Room(name: $0) }
        let lamps: [(String, Int?)] = [("Deckenlampe", 0), ("Schlafzimmer", 1), ("Schlafzimmer 2", 1), ("Schlafzimmer 3", 1), ("Schlafzimmer 4", 1), ("Office", 2),
                                       ("Stehlampe Fenster", nil), ("Stehlampe Kommode", nil), ("Kugel", nil), ("Birne", nil)]
        config.lamps = lamps.map { name, room in Lamp(name: name, bulbIDs: [name], roomID: room.map { config.rooms[$0].id }) }
        let titles = Set(LightCommandEntity.all(in: config).map(\.title))
        for title in ["aus", "ausmachen", "dunkler machen", "rot", "Gemütlich", "Filmabend", "normal", "Kugel an", "Schlafzimmer 2 aus", "Büro aus"] {
            #expect(titles.contains(title), "\(title) fehlt")
        }
        for wish in ["an", "dunkler", "ausschalten", "normal", "Filmabend", "blau", "an und wärmer", "bläulicher", "ganz hell", "an und rot"] {
            for place in ["im Wohnzimmer", "im Schlafzimmer", "im Büro"] { #expect(titles.contains("\(place) \(wish)"), "\(place) \(wish) fehlt") }
        }
        #expect(!titles.contains("Office an"))

        let levels = Set(LevelCommandEntity.all(in: config).map(\.command.title)), power = Set(PowerCommandEntity.all(in: config).map(\.command.title))
        for place in ["im Wohnzimmer ", "im Schlafzimmer ", "im Büro ", ""] {
            for wish in ["auf 10 Prozent", "auf 30 Prozent", "auf 100 Prozent", "um 5 Prozent höher", "um 5 Prozent niedriger", "um 30 Prozent dunkler"] {
                #expect(levels.contains(place + wish), "\(place)\(wish) fehlt")
            }
            for wish in ["an", "aus", "ein"] { #expect(power.contains(place + wish), "\(place)\(wish) fehlt") }
        }
        #expect(power.contains("überall aus"))
    }

    /// iOS lernt höchstens 1000 Sätze: Muster mal Befehle, dazu die Raummuster und feste Sätze.
    @Test func phraseBudgetHoldsForLargeHomes() {
        var config = config
        for index in 0..<8 { config.rooms.append(Room(name: "Zimmer \(index)")) }
        let commands = LightCommandEntity.all(in: config)
        let levels = LevelCommandEntity.all(in: config), power = PowerCommandEntity.all(in: config)
        #expect(commands.count * 3 + levels.count * 2 + power.count + (config.rooms.count + 1) * 3 + 20 <= 1000)
        #expect(Set(levels.map(\.id)).count == levels.count && Set(power.map(\.id)).count == power.count)
        for room in config.rooms {
            for wish in ["an", "aus", "dimmen", "wärmer"] { #expect(commands.contains { $0.title == "\(room.spokenPlace) \(wish)" }) }
        }
        #expect(Set(commands.map(\.id)).count == commands.count)
    }
}
