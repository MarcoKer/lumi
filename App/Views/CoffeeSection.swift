import SwiftUI

/// Eine Steckdose aus Apple Home, die vor dem Wecken angeht, etwa für die Kaffeemaschine.
struct CoffeeSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let alarm = model.wakeUp
        let plugs = model.config.plugs
        if !plugs.isEmpty {
            Section {
                Picker("Steckdose", selection: Binding(
                    get: { alarm.plug?.bulbID ?? "" },
                    set: { id in
                        model.updateWakeUp { alarm in
                            alarm.plug = id.isEmpty ? nil : PlugSchedule(bulbID: id, minutesBefore: alarm.plug?.minutesBefore ?? 15, minutesOn: alarm.plug?.minutesOn ?? 30)
                        }
                    }
                )) {
                    Text("Keine").tag("")
                    ForEach(plugs) { Text($0.name).tag($0.id) }
                }
                if let schedule = alarm.plug {
                    Picker("Einschalten", selection: Binding(get: { schedule.minutesBefore }, set: { m in model.updateWakeUp { $0.plug?.minutesBefore = m } })) {
                        ForEach([5, 10, 15, 20, 30, 45], id: \.self) { Text("\($0) Minuten vor dem Wecken").tag($0) }
                    }
                    Picker("Wieder aus", selection: Binding(get: { schedule.minutesOn }, set: { m in model.updateWakeUp { $0.plug?.minutesOn = m } })) {
                        Text("Anlassen").tag(0)
                        ForEach([15, 30, 45, 60, 90], id: \.self) { Text("Nach \($0) Minuten").tag($0) }
                    }
                    if !alarm.isOn {
                        Label("Das Aufwachlicht ist aus, damit ruht auch die Steckdose.", systemImage: "moon.zzz").foregroundStyle(.secondary)
                    } else if let next = PlugPlan.make(for: alarm, config: model.config)?.nextOn() {
                        LabeledContent("Nächstes Mal", value: Self.text(for: next))
                    } else {
                        LabeledContent("Nächstes Mal", value: "Kein Wecker gestellt")
                    }
                    status
                }
            } header: {
                Text("Steckdose zum Wecken")
            } footer: {
                Text("Etwa für die Kaffeemaschine. Die Steckdose folgt der Weckzeit des Aufwachlichts. Den Zeitplan führt eure Home-Zentrale aus, Lumi muss dafür nicht laufen. In der Home-App steht er unter Automationen als „Lumi: …“.")
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        if let problem = model.plugProblem {
            Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
        } else {
            switch model.plugHub {
            case .connected:
                Label("Home-Zentrale verbunden, Zeitplan hinterlegt", systemImage: "checkmark.circle").font(.footnote).foregroundStyle(.green)
            case .disconnected:
                Label("Home-Zentrale nicht verbunden. Der Zeitplan ist hinterlegt, läuft aber erst, wenn sie wieder da ist.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            case .missing:
                Label("Keine Home-Zentrale. Richte in der Home-App ein Apple TV oder einen HomePod ein, sonst läuft der Zeitplan nicht.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            case nil:
                EmptyView()
            }
        }
    }

    /// „Morgen um 6:25“
    static func text(for date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let day = switch days {
        case 0: "Heute"
        case 1: "Morgen"
        default: date.formatted(Date.FormatStyle(locale: Locale(identifier: "de_DE"), calendar: calendar).weekday(.wide))
        }
        return "\(day) um \(date.formatted(Date.FormatStyle(locale: Locale(identifier: "de_DE"), calendar: calendar).hour().minute()))"
    }
}
