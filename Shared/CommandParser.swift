import Foundation

/// Versteht frei gesprochene Sätze wie „mach das Wohnzimmer etwas wärmer“,
/// „Wohnzimmer rot und Küche aus“ oder „ist im Schlafzimmer noch Licht an?“.
struct CommandParser: Sendable {
    let config: HomeConfig

    struct Result: Equatable, Sendable {
        var target: LightTarget
        var action: LightAction
        /// „in 20 Minuten aus“
        var delayMinutes: Int?
    }

    enum Meaning: Equatable, Sendable {
        case commands([Result])
        /// Eine Frage, ob noch Licht an ist.
        case status(LightTarget)
    }

    /// Der erste Befehl im Satz.
    func parse(_ text: String) -> Result? {
        guard case .commands(let commands) = understand(text) else { return nil }
        return commands.first
    }

    func understand(_ text: String) -> Meaning? {
        // Kommas trennen Teilsätze wie „und“.
        var sentence = " " + Self.normalize(text.replacingOccurrences(of: ",", with: " und ")) + " "

        // Namen durch Platzhalter ersetzen, sonst würde ein „Rotes Zimmer“ als Farbe gelesen.
        var places: [String: LightTarget] = [:]
        var scenes: [String: LightAction] = [:]
        func hide(_ name: String, as token: String) -> Bool {
            let name = Self.normalize(name)
            guard !name.isEmpty else { return false }
            let escaped = NSRegularExpression.escapedPattern(for: name)
            // „Wohnzimmerlicht“, „Küchenlampen“, „Schlafzimmerbeleuchtung“ werden zu Raum und Licht getrennt.
            let compound = "(?<= )\(escaped)(s|es|n)?(licht|lichter|lampe|lampen|leuchte|leuchten|beleuchtung)(?= )"
            let replaced = sentence
                .replacingOccurrences(of: compound, with: "\(token) licht", options: .regularExpression)
                .replacingOccurrences(of: "(?<= )\(escaped)(s|es|n)?(?= )", with: token, options: .regularExpression)
            defer { sentence = replaced }
            return replaced != sentence
        }
        for (index, scene) in config.scenes.enumerated() where hide(scene.name, as: "§s\(index)") {
            scenes["§s\(index)"] = .custom(scene.id)
        }
        let names = config.rooms.map { ($0.name, LightTarget.room($0.id)) } + config.lamps.map { ($0.name, .lamp($0.id)) }
        // Längster Name zuerst, damit „Küche Theke“ vor „Küche“ gewinnt. Bei gleichem Namen zählt der Raum.
        for (index, entry) in names.enumerated().sorted(by: { ($0.element.0.count, -$0.offset) > ($1.element.0.count, -$1.offset) })
            where hide(entry.0, as: "§\(index)") {
            places["§\(index)"] = entry.1
        }

        let reader = Reader(config: config, places: places, scenes: scenes)
        let words = sentence.split(separator: " ").map(String.init)
        if let target = reader.question(words) { return .status(target) }
        let commands = reader.excluding(sentence) ?? reader.commands(sentence)
        return commands.isEmpty ? nil : .commands(commands)
    }

    /// „An und wärmer“ meint warmes Licht, egal wie die Lampe vor dem Ausschalten geleuchtet hat.
    /// Zusammen mit „an“ werden Steigerungen deshalb zu festen Werten.
    static func settled(_ commands: [Result]) -> [Result] {
        let switchedOn = Set(commands.filter { $0.action == .on }.map(\.target))
        return commands.map { command in
            guard switchedOn.contains(command.target) else { return command }
            var command = command
            switch command.action {
            case .warmer: command.action = .warmWhite
            case .cooler: command.action = .kelvin(5000)
            case .dim, .dimmer: command.action = .brightness(30)
            case .brighter: command.action = .brightness(80)
            default: break
            }
            return command
        }
    }

    static func normalize(_ text: String) -> String {
        text.lowercased(with: Locale(identifier: "de_DE"))
            .replacingOccurrences(of: "%", with: " prozent ")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

// MARK: - Satz auswerten

private struct Reader {
    let config: HomeConfig
    let places: [String: LightTarget]
    let scenes: [String: LightAction]

    private func targets(in words: [String]) -> [LightTarget] {
        let named = words.compactMap { places[$0] }
        if !named.isEmpty { return named }
        let everywhere: Set = ["alle", "alles", "allen", "überall", "ganze", "ganzen", "gesamte", "gesamten", "komplett"]
        // „ganz hell“ meint nicht alle Lampen, „die ganze Wohnung“ schon.
        return words.contains { everywhere.contains($0) } ? [.all] : []
    }

    /// „Ist im Wohnzimmer noch Licht an?“, „Was ist noch an?“
    func question(_ words: [String]) -> LightTarget? {
        guard let first = words.first, !words.contains("zu") else { return nil }
        let asks = ["ist", "sind", "brennt", "brennen", "leuchtet", "leuchten", "was", "welche", "welches", "wo", "wie", "hab", "habe", "haben"]
        guard asks.contains(first) else { return nil }
        let about: Set = first == "wie" ? ["hell", "dunkel"] : ["an", "aus", "brennt", "brennen", "leuchtet", "leuchten", "hell", "dunkel"]
        guard words.contains(where: about.contains) else { return nil }
        return targets(in: words).first ?? .all
    }

    /// „Alles aus außer Schlafzimmer“
    func excluding(_ sentence: String) -> [CommandParser.Result]? {
        for word in [" außer ", " ausser ", " bis auf ", " nur nicht ", " aber nicht "] {
            guard let range = sentence.range(of: word) else { continue }
            let kept = sentence[range.upperBound...].split(separator: " ").compactMap { places[String($0)] }
            let before = String(sentence[..<range.lowerBound])
            guard !kept.isEmpty, let command = commands(before + " ").first else { return nil }
            let keptLamps = Set(kept.flatMap(config.lamps(for:)).map(\.id))
            var result: [LightTarget] = []
            for room in config.rooms {
                let lamps = config.lamps(for: .room(room.id))
                let changing = lamps.filter { !keptLamps.contains($0.id) }
                if changing.count == lamps.count, !lamps.isEmpty { result.append(.room(room.id)) } else { result += changing.map { .lamp($0.id) } }
            }
            result += config.lamps(in: nil).filter { $0.joinsRoom != false && !keptLamps.contains($0.id) }.map { .lamp($0.id) }
            return result.map { .init(target: $0, action: command.action, delayMinutes: command.delayMinutes) }
        }
        return nil
    }

    /// Teilt an „und“ und ergänzt, was in einem Teil fehlt:
    /// „Wohnzimmer und Küche aus“, „Wohnzimmer rot und auf 30 Prozent“, „rot im Wohnzimmer und in der Küche“.
    func commands(_ sentence: String) -> [CommandParser.Result] {
        if ["gute nacht", "schlafen", "ins bett"].contains(where: { sentence.contains(" \($0) ") }) {
            let named = targets(in: sentence.split(separator: " ").map(String.init))
            return (named.isEmpty ? [.all] : named).map { .init(target: $0, action: .off) }
        }
        var clauses = [sentence]
        for word in [" und ", " dann ", " danach ", " sowie ", " aber ", " dafür "] {
            clauses = clauses.flatMap { $0.components(separatedBy: word).map { " \($0) " } }
        }

        var results: [CommandParser.Result] = []
        var waiting: [LightTarget] = []
        var last: (targets: [LightTarget], actions: [LightAction], delay: Int?) = ([], [], nil)
        var mentionsLight = false
        func add(_ targets: [LightTarget], _ actions: [LightAction], _ delay: Int?) {
            for target in targets.isEmpty ? [.automatic] : targets {
                results += actions.map { .init(target: target, action: $0, delayMinutes: delay) }
            }
        }
        for clause in clauses {
            let words = clause.split(separator: " ").map(String.init)
            let named = targets(in: words)
            let actions = Words(words, scenes: scenes, effects: config.effects.values.flatMap { $0 }.map(\.name)).actions()
            let delay = Words(words).delay()
            mentionsLight = mentionsLight || words.contains { $0.hasPrefix("licht") || $0.hasPrefix("lampe") || $0.hasPrefix("beleuchtung") }
            guard !actions.isEmpty else {
                waiting += named
                if delay != nil { last.delay = delay }
                continue
            }
            let targets = waiting + named
            last = (targets.isEmpty ? last.targets : targets, actions, delay ?? last.delay)
            add(last.targets, actions, last.delay)
            waiting = []
        }
        if !waiting.isEmpty {
            if !last.actions.isEmpty { add(waiting, last.actions, last.delay) } else if mentionsLight { add(waiting, [.on], nil) }
        }
        if results.isEmpty, ["licht", "mach licht", "licht bitte", "mach mal licht"].contains(sentence.trimmingCharacters(in: .whitespaces)) {
            add([], [.on], nil)
        }
        return results
    }
}

// MARK: - Wörter deuten

private struct Words {
    let words: [String]
    var scenes: [String: LightAction] = [:]
    var effects: [String] = []

    init(_ words: [String], scenes: [String: LightAction] = [:], effects: [String] = []) {
        self.words = words
        self.scenes = scenes
        self.effects = effects
    }

    private func starts(_ prefixes: String...) -> Bool { words.contains { word in prefixes.contains { word.hasPrefix($0) } } }
    private func has(_ exact: String...) -> Bool { words.contains { exact.contains($0) } }
    /// Mehrere Wörter hintereinander.
    private func says(_ phrases: String...) -> Bool {
        let text = " " + words.joined(separator: " ") + " "
        return phrases.contains { text.contains(" \($0) ") }
    }

    /// „Rot auf 30 Prozent“ ergibt zwei Befehle.
    func actions() -> [LightAction] {
        if let scene = words.compactMap({ scenes[$0] }).first { return [scene] }
        if isOff { return [.off] }
        let actions = [tone(), brightness()].compactMap(\.self)
        if actions.contains(.off) { return [.off] }
        return actions.isEmpty && isOn ? [.on] : actions
    }

    private var isOff: Bool {
        has("aus", "ausschalten", "ausmachen", "ausknipsen", "ausgehen", "abschalten") || starts("lösch", "deaktivier")
            // „Schalt ab“, aber nicht „senk das Licht um 10 Prozent ab“.
            || words.last == "ab" && !starts("senk", "dunkl", "dimm", "schwäch")
    }

    private var isOn: Bool {
        if has("anschalten", "einschalten", "anmachen", "anknipsen", "angehen") || starts("aktivier") { return true }
        // „ein“ ist sonst ein Artikel, „an der Decke“ eine Ortsangabe.
        if words.last == "ein" || (words.last == "bitte" && words.dropLast().last == "ein") { return true }
        return words.indices.contains { index in
            words[index] == "an" && !(index + 1 < words.count && ["der", "dem", "den", "die", "das"].contains(words[index + 1]))
        }
    }

    // MARK: Helligkeit

    /// „Um 5 Prozent höher“, „10 Prozent dunkler“, „um zehn runter“. Mit „auf“ ist der Wert fest.
    /// - Returns: Wie viel heller oder dunkler, 0 wenn nach „um“ keine Richtung kommt, `nil` ohne relativen Wert.
    private func change() -> Int? {
        let percent = words.firstIndex { $0.hasPrefix("prozent") }
        let by = words.indices.dropLast().first { words[$0] == "um" && Self.number(words[$0 + 1]) != nil }
        guard let index = percent.map({ $0 - 1 }) ?? by.map({ $0 + 1 }), index >= 0, let amount = Self.number(words[index]) else { return nil }
        if percent == nil, index + 1 < words.count, ["uhr", "minut", "stund"].contains(where: { words[index + 1].hasPrefix($0) }) { return nil }
        // „um etwa 10 Prozent“: Das nähere Wort zählt.
        let kind = words[..<index].suffix(3).last { ["um", "auf"].contains($0) }
        guard kind != "auf" else { return nil }
        if starts("dunkl", "niedrig", "tiefer", "schwäch", "verringer", "reduzier", "senk", "runter", "herunter", "abdunkel") || has("weniger", "minus") {
            return -amount
        }
        let dims = starts("dimm", "abdimm")
        if starts("heller", "höher", "stärker", "erhöh", "steiger", "aufhell", "heb", "anheb", "hoch", "rauf", "herauf") || has("plus") || has("mehr") && !dims {
            return amount
        }
        // „20 Prozent dimmen“ ohne „um“ meint eher 20 Prozent Helligkeit.
        guard kind == "um" else { return nil }
        return dims ? -amount : 0
    }

    private func brightness() -> LightAction? {
        if let change = change() { return change == 0 ? nil : .change(min(max(change, -100), 100)) }
        if let index = words.firstIndex(of: "prozent"), index > 0, let value = Self.number(words[index - 1]) { return level(value) }
        // „auf 30“, aber nicht „auf 30 Minuten“ oder „auf 3000 Kelvin“
        for index in words.indices.dropLast() where words[index] == "auf" {
            let unit = index + 2 < words.count ? words[index + 2] : ""
            if let value = Self.number(words[index + 1]), value <= 100, !unit.hasPrefix("minut"), !unit.hasPrefix("stund"), unit != "kelvin" {
                return level(value)
            }
        }
        if !words.contains(where: { $0.contains("stunde") }) {
            if says("drei viertel") || starts("dreiviertel") { return .brightness(75) }
            if starts("viertel") { return .brightness(25) }
            if starts("drittel") { return .brightness(33) }
            if has("halb", "halbe", "halber", "halben", "hälfte") { return .brightness(50) }
        }
        if says("so hell wie möglich", "ganz hell", "sehr hell", "richtig hell", "total hell", "volle pulle", "ganz rauf", "ganz hoch")
            || has("voll", "volle", "voller", "maximum", "maximal", "maximale") { return .brightness(100) }
        if says("so dunkel wie möglich", "ganz dunkel", "sehr dunkel", "richtig dunkel", "total dunkel", "ganz schwach", "ganz runter")
            || has("minimum", "minimal", "minimale") { return .brightness(5) }

        let isStrong = has("viel", "deutlich", "wesentlich", "richtig", "ordentlich", "stark") && !says("nicht viel")
        let isSlight = has("etwas", "bisschen", "wenig", "leicht", "tick", "minimal")
        if has("zu") {
            if has("dunkel", "schwach", "düster", "finster") { return isStrong ? .step(3) : .brighter }
            if has("hell", "grell", "stark") { return isStrong ? .step(-3) : .dim }
        }
        if starts("heller", "aufhell", "erhell", "stärker", "höher", "erhöh") || says("mehr licht") || has("rauf", "hoch", "hochdrehen") {
            return isStrong ? .step(3) : .brighter
        }
        if starts("dunkler", "abdunkel", "schwächer", "niedriger", "senk", "verringer", "reduzier") || says("weniger licht", "weniger hell", "nicht so hell") || has("runter", "runterdrehen") && !starts("dimm") {
            return isStrong ? .step(-3) : .dimmer
        }
        if starts("dimm", "gedimm", "runterdimm", "abdimm", "gedämpf", "dämpf", "schummrig", "schumm") { return isSlight ? .dimmer : .dim }
        if starts("blend", "grell") { return .dim }
        if says("nichts sehen", "seh nichts", "sehe nichts", "seh nix", "sehe nix", "nix sehen") { return .step(3) }
        if has("hell") { return .brightness(100) }
        if has("dunkel") { return .dim }
        return nil
    }

    private func level(_ value: Int) -> LightAction { value <= 0 ? .off : .brightness(min(value, 100)) }

    // MARK: Farbe, Weißton, Stimmung

    private func tone() -> LightAction? {
        if starts("film", "kino", "fernseh") || has("netflix", "serie") { return .preset(.film) }
        if starts("essen", "abendessen", "essenszeit", "dinner", "mahlzeit") { return .preset(.dinner) }
        if starts("gemütlich", "kuschel") { return .preset(.cozy) }
        if starts("romant", "candlelight") { return .preset(.romance) }
        if starts("konzentr", "arbeit", "lernen") { return .preset(.focus) }
        if starts("lesen", "leselicht") { return .preset(.read) }
        if starts("sonnenuntergang", "abendrot") { return .preset(.sunset) }
        if starts("nachtlicht") { return .preset(.night) }
        // Vor den Effekten, sonst wird „weniger bunt“ zum Regenbogen.
        let isStrong = has("viel", "deutlich", "wesentlich", "richtig", "ganz", "sehr")
        if let shift = shift(isStrong: isStrong) { return shift }
        if let effect = effect() { return effect }
        if starts("kerze") { return .preset(.cozy) }

        if let index = words.firstIndex(of: "kelvin"), index > 0, let value = Int(words[index - 1]) { return .kelvin(value) }
        // „Mir ist kalt“ und „zu kalt“ wünschen sich das Gegenteil.
        let complains = has("zu", "ist")
        if starts("wärmer", "waermer") || complains && has("kalt", "kühl") { return isStrong ? .kelvin(2200) : .warmer }
        if starts("kälter", "kaelter", "kühler", "kuehler") || complains && has("warm") { return isStrong ? .coldWhite : .cooler }
        if starts("warmweiß", "warmweiss", "warmes", "warm") { return .warmWhite }
        if starts("kaltweiß", "kaltweiss", "tageslicht", "kaltes", "kalt") { return .coldWhite }
        for word in words { if let color = Self.color(word) { return color } }
        if let color = likeness() { return color }
        if starts("weiß", "weiss", "neutral") { return .white }
        if starts("alltag", "standard") || has("normal", "normales", "normale") { return .preset(.daily) }
        return nil
    }

    /// „Wie am Strand“, „Herbststimmung“, „Farbe wie eine Zitrone“
    private func likeness() -> LightAction? {
        guard has("wie", "farbe", "farben") || words.contains(where: { $0.hasSuffix("stimmung") }) else { return nil }
        let models: [(String, LightAction)] = [
            ("strand", .rgb(0xFFB45C)), ("wüste", .rgb(0xFFB45C)), ("herbst", .rgb(0xFF7A1F)), ("lagerfeuer", .rgb(0xFF5F1A)), ("kamin", .rgb(0xFF5F1A)),
            ("feuer", .rgb(0xFF4A12)), ("lava", .rgb(0xFF3A08)), ("zitrone", .rgb(0xFFE93B)), ("sonne", .rgb(0xFFC83D)), ("honig", .rgb(0xFFA81F)),
            ("wald", .rgb(0x2FC24A)), ("dschungel", .rgb(0x1FAF3C)), ("wiese", .rgb(0x6BE04A)), ("gras", .rgb(0x6BE04A)), ("frühling", .rgb(0x9BE86A)),
            ("wasser", .rgb(0x12B8E0)), ("meer", .rgb(0x12B8E0)), ("ozean", .rgb(0x0A86E0)), ("himmel", .rgb(0x6DBDFF)), ("eis", .rgb(0xB4E4FF)),
            ("winter", .rgb(0xC4E6FF)), ("schnee", .coldWhite), ("weltraum", .rgb(0x5A2BFF)), ("weltall", .rgb(0x5A2BFF)), ("galaxie", .rgb(0x7A2BFF)),
            ("kirschblüte", .rgb(0xFF9EC4)), ("flamingo", .rgb(0xFF6F91)), ("erdbeer", .rgb(0xFF2F4A)), ("rose", .rgb(0xFF1F4F)), ("kerze", .rgb(0xFF8A2B)),
        ]
        for word in words { if let match = models.first(where: { word.hasPrefix($0.0) }) { return match.1 } }
        return nil
    }

    /// „Bläulicher“, „mehr rot“, „nicht so grün“, „zu pink“, „kräftiger“, „blasser“
    private func shift(isStrong: Bool) -> LightAction? {
        let amount = isStrong ? 60 : has("etwas", "bisschen", "wenig", "leicht", "tick", "hauch") ? 22 : 35
        let less = says("nicht so", "nicht ganz so", "weniger") || has("zu")
        for (index, word) in words.enumerated() {
            guard let (color, isComparative) = Self.shade(word) else { continue }
            if less { return .tint(color, -amount) }
            // „roter“ und „blauer“ sind auch gebeugte Farben („ein roter Abend“): Steigerung nur am Ende oder nach „etwas“ und Ähnlichem.
            let before = index > 0 ? words[index - 1] : ""
            let isAlone = index == words.count - 1 || words[(index + 1)...].allSatisfy { ["bitte", "machen", "werden", "sein", "haben"].contains($0) }
            let isMeasured = ["etwas", "bisschen", "viel", "noch", "deutlich", "leicht", "tick", "wenig"].contains(before)
            if isComparative == .always || isComparative == .ending && (isAlone || isMeasured) || ["mehr", "richtung", "ins"].contains(before) {
                return .tint(color, amount)
            }
        }
        if less, starts("bunt", "kräftig", "knallig", "intensiv", "grellbunt") { return .saturation(-amount) }
        if less, starts("blass", "farblos", "zart") { return .saturation(amount) }
        if starts("kräftiger", "satter", "intensiver", "knalliger", "farbiger", "bunter") || says("mehr farbe") { return .saturation(amount) }
        if starts("blasser", "blässer", "zarter", "pastell", "sanfter", "dezenter") || says("weniger farbe") { return .saturation(-amount) }
        return nil
    }

    private enum Degree { case never, ending, always }

    private static func shade(_ word: String) -> (NamedColor, Degree)? {
        let stems: [(String, String, NamedColor)] = [
            ("rot", "rötlich", .rot), ("orange", "orangig", .orange), ("gelb", "gelblich", .gelb), ("grün", "grünlich", .gruen),
            ("türkis", "türkisfarben", .tuerkis), ("blau", "bläulich", .blau), ("lila", "violett", .lila), ("pink", "rosig", .pink), ("rosa", "rosafarben", .pink),
        ]
        for (plain, soft, color) in stems {
            // „bläulich“ und „bläulicher“ meinen immer einen Hauch, „violett“ ist auch eine eigene Farbe.
            if word.hasPrefix(soft) { return (color, soft == "violett" && word != "violetter" ? .never : .always) }
            guard word.hasPrefix(plain) else { continue }
            let ending = word.dropFirst(plain.count)
            if ["er", "r", "ner", "ener", "iger"].contains(ending) { return (color, .ending) }
            if ["", "e", "s", "es", "en"].contains(ending) { return (color, .never) }
        }
        return nil
    }

    /// Bewegte Govee-Effekte, soweit die Lampen sie anbieten.
    private func effect() -> LightAction? {
        let german = [
            "regenbogen": "rainbow", "bunt": "rainbow", "party": "party", "kerze": "candle", "polarlicht": "aurora", "nordlicht": "aurora",
            "sonnenaufgang": "sunrise", "meer": "ocean", "ozean": "ocean", "wald": "forest", "feuerwerk": "firework", "sternenhimmel": "star",
            "lagerfeuer": "fire", "kamin": "fire", "gewitter": "lightning", "weihnacht": "christmas", "disco": "disco",
        ]
        for word in words where word.count > 3 {
            let wanted = german.first { word.hasPrefix($0.key) }?.value ?? word
            if let name = effects.first(where: { $0.lowercased().hasPrefix(wanted) || $0.lowercased().contains(" \(wanted)") }) { return .effect(name) }
        }
        return nil
    }

    private static let colors: [(String, LightAction)] = [
        ("rot", .color(.rot)), ("orange", .color(.orange)), ("gelb", .color(.gelb)), ("grün", .color(.gruen)), ("gruen", .color(.gruen)),
        ("türkis", .color(.tuerkis)), ("tuerkis", .color(.tuerkis)), ("cyan", .color(.tuerkis)), ("blau", .color(.blau)),
        ("lila", .color(.lila)), ("violett", .color(.lila)), ("pink", .color(.pink)), ("rosa", .color(.pink)),
        ("magenta", .rgb(0xFF00C8)), ("gold", .rgb(0xFFA800)), ("bernstein", .rgb(0xFF9A1F)), ("mint", .rgb(0x4DFFB0)),
        ("lachs", .rgb(0xFF7A5C)), ("koralle", .rgb(0xFF5A48)), ("pfirsich", .rgb(0xFF9A6B)), ("flieder", .rgb(0xB47BFF)),
        ("lavendel", .rgb(0xA58BFF)), ("bordeaux", .rgb(0x9A0024)), ("beige", .warmWhite), ("creme", .warmWhite),
    ]

    /// „rotes“, „hellblau“, „dunkelgrün“, aber nicht „Brot“ oder „trotzdem“.
    private static func color(_ word: String) -> LightAction? {
        for (stem, action) in colors {
            guard let range = word.range(of: stem), ["", "e", "s", "es", "er", "em", "en", "n", "farben"].contains(String(word[range.upperBound...])) else { continue }
            let prefix = String(word[..<range.lowerBound])
            if prefix.isEmpty || ["knall", "feuer", "leucht"].contains(prefix) { return action }
            let rgb: Int
            switch action {
            case .color(let color): rgb = color.rgb
            case .rgb(let value): rgb = value
            default: continue
            }
            if ["hell", "zart", "pastell", "baby"].contains(prefix) { return .rgb(ColorMath.mix(rgb, 0xFFFFFF, 0.45)) }
            if ["dunkel", "tief", "wein"].contains(prefix) { return .rgb(ColorMath.mix(rgb, 0x000000, 0.35)) }
        }
        return nil
    }

    // MARK: Zahlen und Zeiten

    func delay() -> Int? {
        guard let index = words.firstIndex(where: { $0.hasPrefix("minute") || $0.contains("stunde") }) else { return nil }
        if words[index].hasPrefix("viertelstunde") { return 15 }
        if words[index].hasPrefix("dreiviertelstunde") { return 45 }
        guard index > 0 else { return nil }
        let isHours = words[index].contains("stunde")
        let before = words[index - 1]
        if isHours, before.hasPrefix("halbe") { return 30 }
        if isHours, ["eineinhalb", "anderthalb"].contains(before) { return 90 }
        guard let amount = Self.number(before), amount > 0 else { return nil }
        return isHours ? amount * 60 : amount
    }

    /// „30“, „dreißig“, „fünfundzwanzig“
    static func number(_ word: String) -> Int? {
        if let value = Int(word) { return value }
        let small = [
            "null": 0, "eins": 1, "ein": 1, "eine": 1, "einer": 1, "einem": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6,
            "sieben": 7, "acht": 8, "neun": 9, "zehn": 10, "elf": 11, "zwölf": 12, "fünfzehn": 15,
            "zwanzig": 20, "dreißig": 30, "dreissig": 30, "vierzig": 40, "fünfzig": 50, "sechzig": 60, "siebzig": 70, "achtzig": 80,
            "neunzig": 90, "hundert": 100, "einhundert": 100,
        ]
        if let value = small[word] { return value }
        guard let range = word.range(of: "und"), let ones = small[String(word[..<range.lowerBound])], ones < 10,
              let tens = small[String(word[range.upperBound...])], tens >= 20 else { return nil }
        return tens + ones
    }
}
