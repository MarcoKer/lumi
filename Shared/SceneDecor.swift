import Foundation

/// Was gerade in den Zeichnungen zu sehen ist: Tageszeit, Jahreszeit, Feste, Haustier.
struct SceneDecor: Hashable, Sendable {
    var isDaytime = false
    var snow = false
    var leaves = false
    var tree = false
    var santaHats = false
    var pumpkin = false
    var hearts = false
    var pet = HomeConfig.Pet.cat

    static func current(_ date: Date = .now, config: HomeConfig, calendar: Calendar = .current) -> SceneDecor {
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let hour = calendar.component(.hour, from: date)
        // Grob nach Jahreszeit, ohne Standort.
        let daylight = switch month {
        case 11, 12, 1, 2: 8..<17
        case 5, 6, 7, 8: 6..<21
        default: 7..<19
        }
        var decor = SceneDecor(pet: config.pet)
        decor.isDaytime = daylight.contains(hour)
        decor.snow = [12, 1, 2].contains(month)
        decor.leaves = [10, 11].contains(month)
        decor.tree = month == 12 || (month == 1 && day <= 6)
        decor.santaHats = month == 12 && (24...26).contains(day)
        decor.pumpkin = (month == 10 && day >= 20) || (month == 11 && day == 1)
        decor.hearts = (month == 2 && day == 14) || isAnniversary(date, config: config, calendar: calendar)
        return decor
    }

    static func isAnniversary(_ date: Date, config: HomeConfig, calendar: Calendar = .current) -> Bool {
        guard let anniversary = config.anniversary else { return false }
        let a = calendar.dateComponents([.month, .day], from: anniversary)
        let b = calendar.dateComponents([.month, .day], from: date)
        return a.month == b.month && a.day == b.day
    }

    /// Begrüßung oben in der App.
    static func greeting(_ date: Date = .now, config: HomeConfig, calendar: Calendar = .current) -> String {
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        if isAnniversary(date, config: config, calendar: calendar) { return "Alles Liebe zum Jahrestag" }
        switch (month, day) {
        case (12, 24...26): return "Frohe Weihnachten"
        case (12, 31): return "Guten Rutsch"
        case (1, 1): return "Frohes neues Jahr"
        case (2, 14): return "Schönen Valentinstag"
        default: break
        }
        switch calendar.component(.hour, from: date) {
        case 5..<11: return "Guten Morgen"
        case 11..<18: return "Hallo ihr zwei"
        case 18..<23: return "Guten Abend"
        default: return "Noch wach?"
        }
    }
}
