import Foundation
import Testing
@testable import Lumi

struct ClockLinkTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func date(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.timeZone = TimeZone(identifier: "Europe/Berlin")
        return formatter.date(from: text)!
    }

    @Test(arguments: [
        (["07:30"], [450]), (["7:30"], [450]), (["07:30:00"], [450]), (["7:30 AM", "9:15 PM"], [450, 1275]), (["12:05 AM"], [5]),
        (["22.12.2026, 07:30"], [450]), (["2026-12-22T07:30:00+01:00"], [450]), (["Heute um 06:45"], [405]),
        (["07:30\n06:50\n07:30"], [410, 450]), (["Kein Wecker"], []), ([], []), (["99:99", "25:00"], []),
    ] as [([String], [Int])])
    func readsTimes(texts: [String], expected: [Int]) {
        #expect(ClockLink(times: texts, days: []).times == expected)
    }

    @Test(arguments: [
        (["Montag", "Dienstag"], Set([2, 3])), (["Montag, Mittwoch und Freitag"], [2, 4, 6]), (["monday", "sunday"], [1, 2]),
        (["Mo, Di, Mi, Do, Fr"], [2, 3, 4, 5, 6]), (["Montags"], [2]), (["Täglich"], Set(1...7)), (["Wochenende"], [1, 7]), ([], []),
    ] as [([String], Set<Int>)])
    func readsDays(texts: [String], expected: Set<Int>) {
        #expect(ClockLink(times: ["07:30"], days: texts).weekdays == expected)
    }

    private func alarm(_ times: [String], _ days: [String], received: String) -> WakeUpAlarm {
        WakeUpAlarm(isOn: true, minutes: 20, followsClock: true, clock: ClockLink(times: times, days: days, receivedAt: date(received)))
    }

    /// 21.12.2026 ist ein Montag.
    @Test func repeatingAlarmSkipsWeekend() {
        let alarm = alarm(["07:30", "07:40"], ["Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag"], received: "2026-12-21 22:00")
        #expect(WakeUpScheduler.upcomingStarts(for: alarm, from: date("2026-12-24 22:00"), days: 3, calendar: calendar)
            == [date("2026-12-25 07:10"), date("2026-12-28 07:10"), date("2026-12-29 07:10")], "Der erste Wecker zählt, das Wochenende bleibt dunkel")
    }

    @Test func oneTimeAlarmWakesOnlyOnce() {
        let evening = alarm(["07:30"], [], received: "2026-12-21 22:00")
        #expect(WakeUpScheduler.upcomingStarts(for: evening, from: date("2026-12-21 22:01"), calendar: calendar) == [date("2026-12-22 07:10")])
        #expect(WakeUpScheduler.upcomingStarts(for: evening, from: date("2026-12-22 09:00"), calendar: calendar).isEmpty)
        // Morgens für denselben Tag gestellt.
        let sameDay = alarm(["07:30"], [], received: "2026-12-22 05:00")
        #expect(WakeUpScheduler.upcomingStarts(for: sameDay, from: date("2026-12-22 05:01"), calendar: calendar) == [date("2026-12-22 07:10")])
    }

    @Test func runningSunriseIsFoundAndLateAlarmHasNoStartInPast() {
        let alarm = alarm(["07:30"], [], received: "2026-12-21 22:00"), during = date("2026-12-22 07:15")
        #expect(WakeUpScheduler.upcomingStarts(for: alarm, from: during.addingTimeInterval(-1200), days: 1, calendar: calendar) == [date("2026-12-22 07:10")])
        #expect(WakeUpScheduler.upcomingStarts(for: alarm, from: during, calendar: calendar).isEmpty, "Zu kurzfristig für einen ganzen Sonnenaufgang")
    }

    @Test func firstHandoverSwitchesToClockAndReportsChanges() {
        let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let now = date("2026-12-21 22:00")
        func receive(_ times: [String]) -> (alarm: WakeUpAlarm, isChanged: Bool) {
            FollowClockIntent.apply(ClockLink(times: times, days: Array(["Montag", "Dienstag"]), receivedAt: now), to: store, now: now)
        }
        let first = receive(["07:30"])
        #expect(first.alarm.usesClock && first.alarm.isOn && first.isChanged)
        #expect(!receive(["07:30"]).isChanged, "Unverändert: Lumi muss nicht nach vorn kommen")
        #expect(receive(["06:30"]).isChanged)
        let none = receive([])
        #expect(none.isChanged && WakeUpScheduler.upcomingStarts(for: none.alarm, from: now).isEmpty, "Wecker aus: kein Aufwachlicht")

        // Wer in Lumi selbst einstellt, wird nicht zurückgeschaltet.
        var own = store.loadWakeUp()
        own.followsClock = false
        store.save(own)
        #expect(!receive(["05:00"]).alarm.usesClock)
        #expect(store.loadWakeUp().clock?.times == [300], "Gemerkt wird er trotzdem")
    }

    @Test func nextWakeIsReadable() {
        let weekday = alarm(["07:30"], ["Montag"], received: "2026-12-21 22:00")
        #expect(weekday.nextWakeText(from: date("2026-12-21 22:00"), calendar: calendar) == "Montag um 07:30")
        #expect(alarm(["07:30"], [], received: "2026-12-21 22:00").nextWakeText(from: date("2026-12-21 22:00"), calendar: calendar) == "Morgen um 07:30")
        #expect(alarm([], [], received: "2026-12-21 22:00").nextWakeText(from: date("2026-12-21 22:00"), calendar: calendar) == "Kein Wecker gestellt")
    }

    @Test func alarmFromOlderVersionStillLoads() throws {
        let old = #"{"hour":6,"minutes":30,"isOn":true,"weekdays":[2,3],"minute":15}"#
        let alarm = try JSONDecoder().decode(WakeUpAlarm.self, from: Data(old.utf8))
        #expect(alarm.hour == 6 && alarm.isOn && !alarm.usesClock && alarm.clock == nil)
    }
}
