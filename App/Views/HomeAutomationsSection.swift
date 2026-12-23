import SwiftUI

/// Automationen, die Lumi bei der Home-Zentrale hinterlegt: Fernseher, Weggehen, Ankommen.
struct HomeAutomationsSection: View {
    @Environment(AppModel.self) private var model
    @State private var televisions: [AppleHome.Device]?
    @State private var tvProblem: String?

    var body: some View {
        let config = model.config
        let settings = model.homeAutomations
        if config.lights.contains(where: \.usesHomeKit) || settings.isAnyOn {
            Section {
                Toggle("Filmabend, wenn der Fernseher angeht", isOn: binding(\.tvFilm))
                Toggle("Nachtlicht, wenn der Fernseher ausgeht", isOn: binding(\.tvOff))
                if settings.needsTV {
                    Picker("Fernseher", selection: Binding(
                        get: { settings.tv?.service ?? "" },
                        set: { id in
                            var changed = settings
                            changed.tv = televisions?.first { $0.bulb.homeKitID == id }.map { HomeKitLink(service: $0.bulb.homeKitID, name: $0.bulb.name) }
                            model.setHomeAutomations(changed)
                        }
                    )) {
                        Text(settings.tv == nil ? "Wählen …" : settings.tv!.name).tag(settings.tv?.service ?? "")
                        ForEach(televisions ?? []) { tv in
                            if tv.bulb.homeKitID != settings.tv?.service { Text(tv.bulb.name).tag(tv.bulb.homeKitID) }
                        }
                    }
                    .task { await loadTelevisions() }
                    if let tvProblem {
                        Text(tvProblem).font(.footnote).foregroundStyle(.orange)
                    } else if televisions?.isEmpty == true {
                        Text("Kein Fernseher in Apple Home. Füge ihn zuerst in der Home-App hinzu.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if HomeAutomations.tvSteps(config: config) == nil {
                        Text("Dafür braucht es einen Wohnbereich mit Lampen aus Apple Home.").font(.footnote).foregroundStyle(.orange)
                    } else {
                        Text("Angehen: Filmabend im Wohnbereich, Essbereich und Flur gehen aus. Ausgehen: von Sonnenuntergang bis 22 Uhr nur die Deckenlampe normal an, ab 22 Uhr Deckenlampe und Flur gedimmt, tagsüber alles aus.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Toggle("Alles aus, wenn alle gehen", isOn: binding(\.leaveOff))
                if HomeAutomations.hallRoom(config: config) != nil {
                    Toggle("Flur an, wenn jemand im Dunkeln kommt", isOn: binding(\.arriveHall))
                } else {
                    Text("Ein Raum „Flur“ mit Lampen aus Apple Home würde beim Ankommen im Dunkeln angehen.").font(.footnote).foregroundStyle(.secondary)
                }
                if let problem = model.homeAutomationsProblem {
                    Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                } else if settings.isAnyOn, !model.homeAutomationNames.isEmpty {
                    Label("In der Home-App unter Automationen: \(model.homeAutomationNames.map { $0.replacingOccurrences(of: HomeAutomations.prefix, with: "") }.joined(separator: ", "))", systemImage: "checkmark.circle")
                        .font(.footnote).foregroundStyle(.green)
                }
            } header: {
                Text("Automationen in Apple Home")
            } footer: {
                Text("Die Home-Zentrale führt sie aus, Lumi muss dafür nicht laufen. Filmabend und Flur gelten nur zwischen Sonnenuntergang und Sonnenaufgang. Weggehen und Ankommen brauchen die Standortfreigabe aller Bewohner in der Home-App (Zuhause-Einstellungen > Personen). Beim Weggehen gehen Lampen aus Apple Home aus, Steckdosen nur, wenn sie mit dem Raum schalten. Nur auf einem iPhone einschalten.")
            }
        }
    }

    private func binding(_ keyPath: WritableKeyPath<HomeAutomations.Settings, Bool>) -> Binding<Bool> {
        Binding(
            get: { model.homeAutomations[keyPath: keyPath] },
            set: { on in
                var changed = model.homeAutomations
                changed[keyPath: keyPath] = on
                model.setHomeAutomations(changed)
            }
        )
    }

    private func loadTelevisions() async {
        guard televisions == nil else { return }
        do {
            televisions = try await AppleHome.shared.televisions()
            tvProblem = nil
        } catch is CancellationError {
        } catch {
            tvProblem = error.localizedDescription
        }
    }
}
