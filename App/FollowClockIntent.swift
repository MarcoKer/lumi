import AppIntents
import Foundation

/// Bekommt von einem Kurzbefehl die eingeschalteten Wecker der Uhr-App. Selbst lesen darf Lumi sie nicht.
struct FollowClockIntent: AppIntent {
    static let title: LocalizedStringResource = "Aufwachlicht nach Wecker stellen"
    static let description = IntentDescription(
        "Übernimmt Zeit und Tage deiner Wecker aus der Uhr-App. Das Aufwachlicht ist dann zur Weckzeit hell."
    )
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    // Beide freiwillig: Ist kein Wecker an, kommt vom Kurzbefehl nichts, und das Aufwachlicht pausiert.
    @Parameter(title: "Zeit", description: "Die Zeit der eingeschalteten Wecker")
    var times: [String]?

    @Parameter(title: "Tage", description: "Die Wiederholungstage der Wecker")
    var days: [String]?

    static var parameterSummary: some ParameterSummary { Summary("Aufwachlicht um \(\.$times) am \(\.$days)") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let link = ClockLink(times: times ?? [], days: days ?? [])
        GoveeLog.note("Wecker empfangen: Zeit \(times ?? []), Tage \(days ?? []) → \(link.times) an \(link.weekdays.sorted())")
        let (alarm, isChanged) = Self.apply(link, to: .shared)
        // Nur bei offener App schickt iOS die Schritte morgens pünktlich. Ohne Änderung bleibt Lumi im Hintergrund.
        if isChanged, #available(iOS 26.0, *) { try? await continueInForeground(alwaysConfirm: false) }
        // Auch ohne Änderung: So sind immer die nächsten Tage geplant, selbst wenn niemand Lumi öffnet.
        await WakeUpScheduler.reschedule(isForeground: await Fades.isAppOpen())
        // Nur bei einer Änderung zeigt Lumi kurz an, was es übernommen hat.
        let notice = isChanged ? ["text": alarm.usesClock ? "Aufwachlicht: \(alarm.nextWakeText())" : "Wecker gemerkt, die Weckzeit stellst du in Lumi ein."] : nil
        await MainActor.run { NotificationCenter.default.post(name: .lumiWakeUpChanged, object: nil, userInfo: notice) }
        GoveeLog.flush()
        return .result(value: alarm.nextWakeText())
    }

    /// Merkt sich die Wecker. Beim ersten Mal schaltet das Lumi auf „Wie iPhone-Wecker“ um.
    static func apply(_ link: ClockLink, to store: HomeStore, now: Date = .now) -> (alarm: WakeUpAlarm, isChanged: Bool) {
        let before = store.loadWakeUp()
        var alarm = before
        alarm.clock = link
        if alarm.followsClock == nil {
            alarm.followsClock = true
            alarm.isOn = true
        }
        store.save(alarm)
        let starts = { (alarm: WakeUpAlarm) in WakeUpScheduler.upcomingStarts(for: alarm, from: now) }
        return (alarm, starts(before) != starts(alarm))
    }
}

extension WakeUpAlarm {
    /// „morgen um 7:30“, „Montag um 7:30“
    func nextWakeText(from now: Date = .now, calendar: Calendar = .current) -> String {
        guard isOn else { return "Aufwachlicht ist aus" }
        guard let start = WakeUpScheduler.upcomingStarts(for: self, from: now, days: 1, calendar: calendar).first else { return "Kein Wecker gestellt" }
        let wake = start.addingTimeInterval(Double(minutes) * 60)
        let time = wake.formatted(Date.FormatStyle(locale: Locale(identifier: "de_DE"), calendar: calendar, timeZone: calendar.timeZone).hour().minute())
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: wake)).day ?? 0
        let day = switch days {
        case 0: "Heute"
        case 1: "Morgen"
        default: wake.formatted(Date.FormatStyle(locale: Locale(identifier: "de_DE"), calendar: calendar, timeZone: calendar.timeZone).weekday(.wide))
        }
        return "\(day) um \(time)"
    }
}
