import Foundation

/// Eingeschaltete Wecker aus Apples Uhr-App, so wie ein Kurzbefehl sie an Lumi weitergibt.
struct ClockLink: Codable, Hashable, Sendable {
    /// Minuten seit Mitternacht.
    var times: [Int]
    /// Wie bei `Calendar`: 1 ist Sonntag. Leer heißt: klingelt nur einmal.
    var weekdays: Set<Int>
    var receivedAt = Date.now

    /// Liest die Texte aus dem Kurzbefehl, zum Beispiel „07:30“, „7:30 AM“ oder „22.12.2026, 07:30“ und „Montag“.
    init(times: [String], days: [String], receivedAt: Date = .now) {
        self.times = Array(Set(times.flatMap(Self.minutes))).sorted()
        // Manche Fassungen liefern Uhrzeit und Tage in einem Text.
        weekdays = Set((days + times).flatMap(Self.weekdays))
        self.receivedAt = receivedAt
    }

    private static func minutes(in text: String) -> [Int] {
        // „2026-12-22T07:30:00+01:00“: Die Zeitzone ist keine Weckzeit.
        let text = text.replacing(/(T\d{2}:\d{2}(?::\d{2})?)[+\-]\d{2}:?\d{2}/) { $0.1 }
        return text.matches(of: /(\d{1,2}):(\d{2})(?::\d{2})?(?:\s*([AaPp])\.?[Mm])?/).compactMap { match in
            guard var hour = Int(match.1), let minute = Int(match.2), minute < 60 else { return nil }
            if let half = match.3?.lowercased() { hour = hour % 12 + (half == "p" ? 12 : 0) }
            return hour < 24 ? hour * 60 + minute : nil
        }
    }

    private static func weekdays(in text: String) -> [Int] {
        let names: [(String, Int)] = [
            ("sonntag", 1), ("montag", 2), ("dienstag", 3), ("mittwoch", 4), ("donnerstag", 5), ("freitag", 6), ("samstag", 7), ("sonnabend", 7),
            ("sunday", 1), ("monday", 2), ("tuesday", 3), ("wednesday", 4), ("thursday", 5), ("friday", 6), ("saturday", 7),
        ]
        let short = ["so": 1, "mo": 2, "di": 3, "mi": 4, "do": 5, "fr": 6, "sa": 7, "sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]
        let words = text.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        return words.flatMap { word -> [Int] in
            if ["täglich", "daily"].contains(word) { return Array(1...7) }
            if ["werktags", "wochentags", "weekdays"].contains(word) { return Array(2...6) }
            if ["wochenende", "wochenenden", "weekends"].contains(word) { return [1, 7] }
            return names.filter { word.hasPrefix($0.0) }.map(\.1) + (short[word].map { [$0] } ?? [])
        }
    }

    /// Die nächsten Weckzeiten, höchstens eine pro Tag: Klingeln mehrere, zählt der erste.
    func upcoming(from now: Date, days: Int, calendar: Calendar) -> [Date] {
        guard !times.isEmpty else { return [] }
        func date(_ minutes: Int, on day: Date) -> Date? {
            calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
        }
        let today = calendar.startOfDay(for: weekdays.isEmpty ? receivedAt : now)
        if weekdays.isEmpty {
            // Einmalige Wecker klingeln beim nächsten Mal nach dem Stellen, danach nie wieder.
            let next = times.compactMap { minutes -> Date? in
                guard let first = date(minutes, on: today) else { return nil }
                return first > receivedAt ? first : calendar.date(byAdding: .day, value: 1, to: first)
            }
            let perDay = Dictionary(grouping: next) { calendar.startOfDay(for: $0) }.compactMap { $0.value.min() }
            return Array(perDay.filter { $0 > now }.sorted().prefix(days))
        }
        var result: [Date] = []
        for offset in 0...8 where result.count < days {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  weekdays.contains(calendar.component(.weekday, from: day)), let wake = date(times[0], on: day), wake > now else { continue }
            result.append(wake)
        }
        return result
    }
}
