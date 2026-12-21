import Foundation

/// Versteht frei gesprochene Sätze wie „mach das Wohnzimmer etwas wärmer“.
struct CommandParser: Sendable {
    let config: HomeConfig

    struct Result: Equatable, Sendable {
        var target: LightTarget
        var action: LightAction
        /// „in 20 Minuten aus“
        var delayMinutes: Int?
    }

    func parse(_ text: String) -> Result? {
        var sentence = Self.normalize(text)
        var target = LightTarget.automatic

        if let scene = config.scenes.first(where: { sentence.contains(Self.normalize($0.name)) }) {
            return Result(target: .all, action: .custom(scene.id))
        }

        let names: [(String, LightTarget)] =
            config.rooms.map { (Self.normalize($0.name), .room($0.id)) }
            + config.lamps.map { (Self.normalize($0.name), .lamp($0.id)) }
        // Längster Name zuerst, damit „Küche Theke“ vor „Küche“ gewinnt.
        let match = names
            .filter { !$0.0.isEmpty && sentence.contains($0.0) }
            .enumerated()
            .max { ($0.element.0.count, -$0.offset) < ($1.element.0.count, -$1.offset) }?
            .element
        if let match {
            target = match.1
            // Name entfernen, sonst würde ein „Rotes Zimmer“ als Farbe gelesen.
            sentence = sentence.replacingOccurrences(of: match.0, with: " ")
        }

        let words = sentence.split(separator: " ").map(String.init)
        if match == nil, words.contains(where: { ["alle", "alles", "überall"].contains($0) }) { target = .all }

        if sentence.contains("gute nacht") { return Result(target: match == nil ? .all : target, action: .off) }

        guard let action = Self.action(in: words) else { return nil }
        return Result(target: target, action: action, delayMinutes: Self.delay(in: words))
    }

    private static func delay(in words: [String]) -> Int? {
        guard let index = words.firstIndex(where: { $0.hasPrefix("minute") || $0.hasPrefix("stunde") }), index > 0 else { return nil }
        let isHours = words[index].hasPrefix("stunde")
        let before = words[index - 1]
        if before.hasPrefix("halbe") { return 30 }
        guard let amount = before.hasPrefix("eine") ? 1 : Int(before), amount > 0 else { return nil }
        return isHours ? amount * 60 : amount
    }

    static func normalize(_ text: String) -> String {
        text.lowercased(with: Locale(identifier: "de_DE"))
            .replacingOccurrences(of: "%", with: " prozent ")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func action(in words: [String]) -> LightAction? {
        func has(_ prefixes: String...) -> Bool {
            words.contains { word in prefixes.contains { word.hasPrefix($0) } }
        }
        func hasWord(_ exact: String...) -> Bool { words.contains { exact.contains($0) } }

        if let index = words.firstIndex(of: "prozent"), index > 0, let value = Int(words[index - 1]) {
            return value <= 0 ? .off : .brightness(min(value, 100))
        }
        if has("film", "kino") { return .preset(.film) }
        if has("gemütlich") { return .preset(.cozy) }
        if has("romant") { return .preset(.romance) }
        if has("konzentr", "lesen", "leselicht") { return .preset(.focus) }
        if has("sonnenuntergang") { return .preset(.sunset) }
        if has("nachtlicht") { return .preset(.night) }
        if has("warmweiß", "warmweiss") { return .warmWhite }
        if has("kaltweiß", "kaltweiss", "tageslicht") { return .coldWhite }
        if has("rot") { return .color(.rot) }
        if has("orange") { return .color(.orange) }
        if has("gelb") { return .color(.gelb) }
        if has("grün", "gruen") { return .color(.gruen) }
        if has("türkis", "tuerkis", "cyan") { return .color(.tuerkis) }
        if has("blau") { return .color(.blau) }
        if has("lila", "violett") { return .color(.lila) }
        if has("pink", "rosa") { return .color(.pink) }
        if has("wärmer", "waermer") { return .warmer }
        if has("kälter", "kaelter", "kühler", "kuehler") { return .cooler }
        if has("weiß", "weiss") { return .white }
        if has("heller") { return .brighter }
        if has("dunkler", "dimm") { return .dimmer }
        if hasWord("halb", "halbe", "hälfte") && !has("stunde") { return .brightness(50) }
        if hasWord("voll", "volle", "maximum", "maximal") { return .brightness(100) }
        if hasWord("aus", "ausschalten", "ausmachen") { return .off }
        if hasWord("an", "ein", "anschalten", "einschalten", "anmachen") { return .on }
        return nil
    }
}
