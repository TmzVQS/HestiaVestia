import SwiftUI

struct ScenariosView: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if home.scenarios.contains(where: \.needsLocation) { LocationHint() }
                if !home.isAdmin { Label("Ton compte Home Assistant n'est pas administrateur : tu peux voir les scénarios, pas les modifier.", systemImage: "lock.fill").font(.subheadline).card() }
                ForEach(home.scenarios) { ScenarioCard(scenario: $0) }
                if home.loaded && home.scenarios.isEmpty {
                    ContentUnavailableView {
                        Label("Aucun scénario", systemImage: "wand.and.stars")
                    } description: { Text("Allumer en rentrant le soir, éteindre en partant, lancer le robot quand la maison est vide…") }
                    actions: { Button("Créer un scénario") { nav.newScenario(nil) }.buttonStyle(.borderedProminent) }
                }
                if !home.foreignAutomations.isEmpty {
                    SectionTitle("Créés dans Home Assistant")
                    VStack(spacing: 0) {
                        ForEach(Array(home.foreignAutomations.enumerated()), id: \.element.id) { i, a in
                            if i > 0 { Divider() }
                            Toggle(isOn: Binding(get: { a.isOn }, set: { home.call(a, $0 ? "turn_on" : "turn_off", expect: $0 ? "on" : "off") })) { Text(a.friendlyName).font(.subheadline) }.labelsHidden().trailing(Text(a.friendlyName).font(.subheadline)).frame(minHeight: 46)
                        }
                    }
                    .card(padding: 14)
                }
                Text("Les scénarios tournent sur ton serveur : ils marchent même quand HestiaVestia est fermée.").font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
            }
            .padding(.horizontal).padding(.bottom, 30).column(760)
        }
        .page()
        .navigationTitle("Scénarios")
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("Créer un scénario", systemImage: "plus") { nav.newScenario(nil) }.disabled(!home.isAdmin) } }
        .refreshable { await home.reloadScenarios() }
        .task { await home.reloadScenarios() }
    }
}

private struct ScenarioCard: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    let scenario: Scenario
    @State private var confirm = false
    var body: some View {
        let auto = home.automation(scenario)
        let broken = scenario.usedEntities.contains { home.entity($0) == nil }
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: scenario.icon).font(.title3).foregroundStyle(auto?.isOn == true ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary)).frame(width: 46, height: 46)
                .background(auto?.isOn == true ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(.quaternary), in: .circle)
            VStack(alignment: .leading, spacing: 4) {
                Text(scenario.name).font(.headline)
                Text(scenario.summary(home)).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if broken { Label("Un appareil de ce scénario n'existe plus.", systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange) }
                if let d = Dates.parse(auto?["last_triggered"].string) { Text("Dernière fois \(d.formatted(.relative(presentation: .named).locale(Labels.fr)))").font(.caption).foregroundStyle(.tertiary) }
            }
            Spacer(minLength: 4)
            if let auto {
                Toggle("Actif", isOn: Binding(get: { auto.isOn }, set: { home.call(auto, $0 ? "turn_on" : "turn_off", expect: $0 ? "on" : "off") })).labelsHidden().accessibilityLabel("\(scenario.name) actif")
            }
        }
        .card()
        .contentShape(.rect(cornerRadius: 22))
        .onTapGesture { nav.sheet = .scenario(scenario, new: false) }
        .contextMenu {
            Button("Modifier", systemImage: "pencil") { nav.sheet = .scenario(scenario, new: false) }
            if let auto { Button("Lancer maintenant", systemImage: "play.fill") { home.runNow(scenario, auto) } }
            Button("Supprimer", systemImage: "trash", role: .destructive) { confirm = true }
        }
        .confirmationDialog("Supprimer « \(scenario.name) » ?", isPresented: $confirm, titleVisibility: .visible) { Button("Supprimer", role: .destructive) { home.perform { try await home.delete(scenario) } } }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Modifier") { nav.sheet = .scenario(scenario, new: false) }
    }
}

extension Home {
    /// Joue les actions tout de suite, sans regarder les conditions.
    func runNow(_ s: Scenario, _ auto: Entity) {
        perform("« \(s.name) » lancé.") { [self] in
            for step in s.steps {
                if case .wait = step { continue }
                for a in step.actions(cleanService: cleanService, fine: fineTargets) {
                    let p = (a["action"].string ?? "").split(separator: ".").map(String.init)
                    guard p.count == 2 else { continue }
                    try await backend.callService(p[0], p[1], a["data"].object, entities: a["target"]["entity_id"].strings)
                }
            }
        }
    }
}

/// Rappelle ce qu'il manque pour que les arrivées et départs fonctionnent.
struct LocationHint: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    @Environment(Nav.self) private var nav
    var body: some View {
        let p = Presence.shared
        let tracked = home.persons.contains { !$0["device_trackers"].array.isEmpty || ($0.state != "unknown" && $0.state != "unavailable") }
        let text: String? = if home.isDemo { nil }
            else if p.isSupported && !p.isEnabled { "Active la localisation de cet iPhone pour que les scénarios d'arrivée et de départ fonctionnent." }
            else if p.isSupported && p.authorization != .authorizedAlways { "Autorise la localisation « Toujours », sinon rien ne se passe quand HestiaVestia est fermée." }
            else if !p.isSupported && !tracked { "Aucun iPhone ne donne sa position. Ouvre HestiaVestia sur ton iPhone et active la localisation dans Réglages." }
            else if session.credentials?.remoteURL == nil { "Sans adresse extérieure, ton iPhone ne peut pas prévenir la maison une fois sorti du Wi-Fi : le départ sera signalé en retard." }
            else { nil }
        if let text {
            HStack(spacing: 14) {
                Image(systemName: "location.slash.fill").foregroundStyle(.orange).frame(width: 28)
                Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                #if os(macOS)
                SettingsLink { Text("Régler") }
                #else
                Button("Régler") { nav.sheet = .settings }.buttonStyle(.bordered).buttonBorderShape(.capsule).font(.footnote.weight(.semibold))
                #endif
            }
            .card(padding: 14)
        }
    }
}

// MARK: Modèles

struct TemplatesView: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    @Environment(\.dismiss) private var dismiss

    private struct Model: Identifiable { var id: String { title }; let title: String; let detail: String; let make: Scenario; var missing: String? }

    private var models: [Model] {
        let lights = home.devices.filter { $0.kind == .light }.map(\.primary.id)
        let all = home.controllable.filter { $0.kind.canBeSwitchedOff }.map(\.primary.id)
        let me = home.me?.id
        let air = home.devices.first { $0.kind == .purifier }
        let fan = home.devices.first { $0.kind == .fan }
        let temp = home.devices.lazy.compactMap(\.temperature).first
        let vac = home.vacuum
        let occ = home.occupancy(in: nil).first
        let evening = Criterion.window(from: .sunset(-15), to: .clock(23 * 60 + 30), days: Criterion.everyDay)
        return [
            Model(title: "Allumé quand je suis là le soir", detail: "S'allume si tu es à la maison à l'heure choisie, ou quand tu arrives après. S'éteint quand tu pars ou à la fin.",
                  make: Scenario(name: "Le soir à la maison", icon: "house.fill", mode: .always, criteria: [.inZone(person: me, zone: "zone.home"), .window(from: .clock(18 * 60), to: .clock(23 * 60 + 30), days: Criterion.everyDay)], steps: [.light(entities: lights, brightness: 70, color: .white(kelvin: 2700))])),
            Model(title: "Tout éteindre en partant", detail: "Quand il n'y a plus personne à la maison.", make: Scenario(name: "Départ", icon: "figure.walk.departure", mode: .moment, triggers: [.nobodyHome], steps: [.power(entities: all, on: false)])),
            Model(title: "Allumer et éteindre à heures fixes", detail: "Une plage horaire, les jours que tu veux.", make: Scenario(name: "Horaires", icon: "clock.fill", mode: .always, criteria: [.window(from: .clock(7 * 60), to: .clock(8 * 60 + 30), days: [1, 2, 3, 4, 5])], steps: [.power(entities: Array(lights.prefix(1)), on: true)])),
            Model(title: "Au coucher du soleil", detail: "Suit la vraie heure du coucher, toute l'année.", make: Scenario(name: "Tombée de la nuit", icon: "sunset.fill", mode: .always, criteria: [evening], steps: [.light(entities: lights, brightness: 60, color: .white(kelvin: 2400))])),
            Model(title: "Quand j'entre dans une pièce", detail: "S'allume quand un capteur te voit, s'éteint quand tu sors.", make: Scenario(name: "Présence", icon: "figure.walk.motion", mode: .always, criteria: [.occupied(sensor: occ?.id ?? "", grace: 3), evening], steps: [.light(entities: lights, brightness: 70, color: nil)]), missing: occ == nil ? "Il faut un capteur de présence." : nil),
            Model(title: "Robot quand la maison est vide", detail: "En semaine, pendant ton absence.", make: Scenario(name: "Ménage en mon absence", icon: "robotic.vacuum.fill", mode: .moment, triggers: [.nobodyHome], criteria: [.window(from: .clock(9 * 60), to: .clock(18 * 60), days: [1, 2, 3, 4, 5])], steps: [.clean(entity: vac?.primary.id ?? "", rooms: [])]), missing: vac == nil ? "Il faut un robot aspirateur." : nil),
            Model(title: "Ménage à heure fixe", detail: "Le robot part tout seul, les jours et à l'heure que tu veux, dans les pièces de ton choix.", make: .timedCleaning(vac?.primary.id ?? ""), missing: vac == nil ? "Il faut un robot aspirateur." : nil),
            Model(title: "Purifier quand l'air se charge", detail: "Passe le purificateur plus fort si les PM2,5 montent, puis le remet en automatique.", make: Scenario(name: "Air chargé", icon: "aqi.medium", mode: .moment, triggers: [.level(entity: air?.pm25?.id ?? "", above: true, value: 35, minutes: 2)], steps: Self.airSteps(air), undoAfter: 0), missing: air?.pm25 == nil ? "Il faut un purificateur." : nil),
            Model(title: "Ventilateur s'il fait chaud", detail: "Selon la température mesurée chez toi.", make: Scenario(name: "Il fait chaud", icon: "fan.fill", mode: .always, criteria: [.level(entity: temp?.id ?? "", above: true, value: 26, minutes: 5), .inZone(person: nil, zone: "zone.home")], steps: [.fan(entity: fan?.primary.id ?? "", speed: 50, preset: nil)]), missing: fan == nil || temp == nil ? "Il faut un ventilateur et un thermomètre." : nil),
        ]
    }

    private static func airSteps(_ air: Device?) -> [Step] {
        guard let e = air?.primary else { return [] }
        let auto = e["preset_modes"].strings.first { $0.lowercased() == "auto" }
        return [.fan(entity: e.id, speed: 100, preset: nil), .wait(minutes: 30)] + (auto.map { [.fan(entity: e.id, speed: nil, preset: $0)] } ?? [.fan(entity: e.id, speed: 33, preset: nil)])
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Modèles") {
                    ForEach(models) { m in
                        Button { nav.sheet = .scenario(m.make, new: true) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: m.make.icon).font(.title3).foregroundStyle(m.missing == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).frame(width: 32)
                                VStack(alignment: .leading, spacing: 2) { Text(m.title).font(.headline); Text(m.missing ?? m.detail).font(.subheadline).foregroundStyle(.secondary) }
                                Spacer(minLength: 0)
                            }.padding(.vertical, 4).contentShape(.rect)
                        }.buttonStyle(.plain).disabled(m.missing != nil)
                    }
                }
                Section { Button("Partir de zéro", systemImage: "plus") { nav.sheet = .scenario(Scenario(), new: true) } }
            }
            .navigationTitle("Nouveau scénario").inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } } }
        }
        .sheetSize()
    }
}

// MARK: Éditeur

struct ScenarioEditor: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    @State var scenario: Scenario
    let isNew: Bool
    @State private var busy = false
    @State private var confirm = false
    @State private var error: String?

    static let icons = ["wand.and.stars", "house.fill", "figure.walk.departure", "figure.walk.motion", "clock.fill", "sunrise.fill", "sunset.fill", "moon.fill", "lightbulb.fill", "fan.fill", "air.purifier.fill", "aqi.medium", "robotic.vacuum.fill", "bed.double.fill", "fork.knife", "film.fill"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nom", text: $scenario.name, prompt: Text("Le soir à la maison"))
                    Picker("Icône", selection: $scenario.icon) {
                        ForEach(Self.icons.contains(scenario.icon) ? Self.icons : [scenario.icon] + Self.icons, id: \.self) { Image(systemName: $0).tag($0) }
                    }
                }
                Section {
                    Picker("Fonctionnement", selection: $scenario.mode) { Text("Tant que…").tag(Scenario.Mode.always); Text("Au moment où…").tag(Scenario.Mode.moment) }.pickerStyle(.segmented).labelsHidden()
                } footer: {
                    Text(scenario.mode == .always ? "Les actions se lancent dès que toutes les conditions sont réunies, et s'inversent dès qu'une ne l'est plus." : "Les actions se lancent une fois, quand l'événement arrive.")
                }
                if scenario.mode == .moment { CriteriaSection(title: "Quand (l'un de ces événements)", list: $scenario.triggers, asEvent: true) }
                CriteriaSection(title: scenario.mode == .always ? "Tant que (tout est vrai)" : "Seulement si (facultatif)", list: $scenario.criteria, asEvent: false)
                StepsSection(steps: $scenario.steps)
                Section {
                    if scenario.mode == .always { Toggle("Faire l'inverse à la fin", isOn: $scenario.undoAtEnd) } else {
                        Picker("Annuler ensuite", selection: $scenario.undoAfter) {
                            Text("Jamais").tag(0)
                            ForEach([1, 2, 5, 10, 15, 30, 60, 120], id: \.self) { Text($0 < 60 ? "Après \($0) min" : "Après \($0 / 60) h").tag($0) }
                        }
                    }
                } footer: { if scenario.mode == .always { Text("Ce qui a été allumé s'éteint, même si tu l'avais allumé à la main entre-temps.") } }
                if scenario.needsLocation { Section { LocationHint().listRowInsets(EdgeInsets()) } }
                Section("En résumé") {
                    Text(scenario.summary(home)).font(.callout)
                    if let p = scenario.problem { Label(p, systemImage: "info.circle").font(.subheadline).foregroundStyle(.orange) }
                    if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.red) }
                }
                if !isNew { Button("Supprimer le scénario", role: .destructive) { confirm = true } }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "Nouveau scénario" : "Scénario").inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer", action: save).disabled(scenario.problem != nil || busy || !home.isAdmin) }
            }
            .confirmationDialog("Supprimer « \(scenario.name) » ?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) { run { try await home.delete(scenario) } }
            }
        }
        .interactiveDismissDisabled(busy)
        .sheetSize(560, 720)
    }

    private func save() {
        scenario.name = scenario.name.trimmingCharacters(in: .whitespaces)
        run { try await home.save(scenario); home.say("Scénario enregistré.") }
    }
    private func run(_ w: @escaping () async throws -> Void) {
        busy = true; error = nil
        Task { defer { busy = false }; do { try await w(); dismiss() } catch { self.error = error.localizedDescription } }
    }
}

private struct CriteriaSection: View {
    @Environment(Home.self) private var home
    let title: String
    @Binding var list: [Criterion]
    let asEvent: Bool
    @State private var making = false
    var body: some View {
        Section(title) {
            ForEach(Array(list.enumerated()), id: \.offset) { i, c in
                NavigationLink {
                    CriterionEditor(value: Binding(get: { list.indices.contains(i) ? list[i] : c }, set: { if list.indices.contains(i) { list[i] = $0 } }), asEvent: asEvent)
                } label: { Label { Text(phrase(c)) } icon: { Image(systemName: c.symbol).foregroundStyle(.tint) } }
                .contextMenu { Button("Retirer", systemImage: "trash", role: .destructive) { list.remove(at: i) } }
            }
            .onDelete { list.remove(atOffsets: $0) }
            Menu {
                Button("Lieu (chez moi ou autour)", systemImage: "location.fill") { list.append(.inZone(person: home.me?.id, zone: "zone.home")) }
                Button("Maison vide", systemImage: "house") { list.append(.nobodyHome) }
                Button(asEvent ? "Heure ou soleil" : "Plage horaire", systemImage: "clock.fill") { list.append(.window(from: .clock(18 * 60), to: .clock(23 * 60), days: Criterion.everyDay)) }
                if let o = home.occupancy(in: nil).first { Button("Présence dans une pièce", systemImage: "figure.walk.motion") { list.append(.occupied(sensor: o.id, grace: 3)) } }
                if let s = home.measures.first { Button("Mesure (air, température…)", systemImage: "gauge.with.dots.needle.33percent") { list.append(.level(entity: s.id, above: true, value: (s.number ?? 20).rounded(), minutes: 0)) } }
                if let d = home.switchable.first { Button("État d'un appareil", systemImage: "power") { list.append(.isOn(entity: d.primary.id, on: true)) } }
            } label: { Label("Ajouter", systemImage: "plus") }
        }
    }
    private func phrase(_ c: Criterion) -> String { let t = asEvent ? c.eventText(home) : c.text(home); return t.prefix(1).uppercased() + t.dropFirst() }
}

extension Criterion {
    var symbol: String {
        switch self {
        case .inZone: "location.fill"
        case .nobodyHome: "house"
        case .window(.clock, _, _): "clock.fill"
        case .window(.sunrise, _, _): "sunrise.fill"
        case .window(.sunset, _, _): "sunset.fill"
        case .occupied: "figure.walk.motion"
        case .isOn: "power"
        case .level: "gauge.with.dots.needle.33percent"
        }
    }
}

extension Home {
    /// Capteurs chiffrés utilisables comme condition.
    var measures: [Entity] { devices.flatMap(\.entities).filter { $0.domain == "sensor" && $0.number != nil && !$0.unit.isEmpty && $0.registry.category == nil } }
    /// Appareils dont l'état est simplement allumé ou éteint.
    var switchable: [Device] { controllable.filter { ["light", "switch", "fan", "input_boolean", "humidifier"].contains($0.primary.domain) } }
}

private struct CriterionEditor: View {
    @Environment(Home.self) private var home
    @Binding var value: Criterion
    let asEvent: Bool
    @State private var newZone = false
    var body: some View {
        Form {
            switch value {
            case .inZone(let p, let z):
                Section {
                    Picker("Qui", selection: Binding(get: { p }, set: { value = .inZone(person: $0, zone: z) })) {
                        Text("N'importe qui").tag(String?.none)
                        ForEach(home.persons) { Text($0.friendlyName).tag(Optional($0.id)) }
                    }
                    Picker("Zone", selection: Binding(get: { z }, set: { value = .inZone(person: p, zone: $0) })) {
                        ForEach(home.zones) { x in Text("\(x.id == "zone.home" ? "Maison" : x.friendlyName) (\(Int(x["radius"].double ?? 100)) m)").tag(x.id) }
                    }
                    Button("Nouveau périmètre autour de la maison", systemImage: "plus") { newZone = true }
                } footer: { Text("Un périmètre plus large lance le scénario avant que tu arrives. iOS détecte bien les passages à partir de 100 m, avec parfois une à trois minutes de retard.") }
            case .nobodyHome: Text("Vrai quand toutes les personnes suivies sont sorties.")
            case .window(let a, let b, let d):
                Section {
                    TimePointEditor(title: asEvent ? "Moment" : "Début", value: Binding(get: { a }, set: { value = .window(from: $0, to: b, days: d) }))
                    if !asEvent { TimePointEditor(title: "Fin", value: Binding(get: { b }, set: { value = .window(from: a, to: $0, days: d) })) }
                }
                Section("Jours") {
                    HStack(spacing: 6) {
                        ForEach(1...7, id: \.self) { i in
                            let on = d.contains(i)
                            Button { var n = d; if on { n.remove(i) } else { n.insert(i) }; value = .window(from: a, to: b, days: n) } label: {
                                Text(Criterion.dayNames[i - 1].prefix(1).uppercased()).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 40).foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)).background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), in: .circle)
                            }.buttonStyle(.plain).accessibilityLabel(["Lundi", "Mardi", "Mercredi", "Jeudi", "Vendredi", "Samedi", "Dimanche"][i - 1]).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
            case .occupied(let s, let g):
                Section {
                    Picker("Capteur", selection: Binding(get: { s }, set: { value = .occupied(sensor: $0, grace: g) })) { ForEach(home.occupancy(in: nil)) { Text($0.friendlyName).tag($0.id) } }
                    if !asEvent { Stepper("Attendre \(g) min après ta sortie", value: Binding(get: { g }, set: { value = .occupied(sensor: s, grace: $0) }), in: 0...60) }
                } footer: { if !asEvent { Text("Évite d'éteindre si tu ne fais que passer dans la pièce d'à côté.") } }
            case .isOn(let e, let on):
                Picker("Appareil", selection: Binding(get: { e }, set: { value = .isOn(entity: $0, on: on) })) { ForEach(home.switchable) { Text($0.name).tag($0.primary.id) } }
                Picker("État", selection: Binding(get: { on }, set: { value = .isOn(entity: e, on: $0) })) { Text("Allumé").tag(true); Text("Éteint").tag(false) }
            case .level(let e, let above, let v, let m):
                Section {
                    Picker("Mesure", selection: Binding(get: { e }, set: { value = .level(entity: $0, above: above, value: (home.entity($0)?.number ?? v).rounded(), minutes: m) })) { ForEach(home.measures) { Text($0.friendlyName).tag($0.id) } }
                    Picker("Passe", selection: Binding(get: { above }, set: { value = .level(entity: e, above: $0, value: v, minutes: m) })) { Text("Au-dessus de").tag(true); Text("En dessous de").tag(false) }
                    LabeledContent("Seuil (\(home.entity(e)?.unit ?? ""))") { TextField("Seuil", value: Binding(get: { v }, set: { value = .level(entity: e, above: above, value: $0, minutes: m) }), format: .number.locale(Labels.fr)).multilineTextAlignment(.trailing).decimalPad() }
                    Stepper(m == 0 ? "Tout de suite" : "Pendant au moins \(m) min", value: Binding(get: { m }, set: { value = .level(entity: e, above: above, value: v, minutes: $0) }), in: 0...60)
                } footer: { if let x = home.entity(e) { Text("En ce moment : \(Labels.state(x))") } }
            }
        }
        .formStyle(.grouped).navigationTitle("Condition").inlineTitle()
        .sheet(isPresented: $newZone) { ZoneEditor { id in if case .inZone(let p, _) = value { value = .inZone(person: p, zone: id) } } }
    }
}

private struct TimePointEditor: View {
    let title: String
    @Binding var value: TimePoint
    private var kind: Int { switch value { case .clock: 0; case .sunrise: 1; case .sunset: 2 } }
    var body: some View {
        Picker(title, selection: Binding(get: { kind }, set: { k in if k != kind { value = [.clock(18 * 60), .sunrise(0), .sunset(0)][k] } })) { Text("Heure fixe").tag(0); Text("Lever du soleil").tag(1); Text("Coucher du soleil").tag(2) }
        switch value {
        case .clock(let m):
            DatePicker("À", selection: Binding(get: { Calendar.current.date(bySettingHour: m / 60 % 24, minute: m % 60, second: 0, of: Date()) ?? Date() }, set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                value = .clock((c.hour ?? 0) * 60 + (c.minute ?? 0))
            }), displayedComponents: .hourAndMinute)
        case .sunrise(let o): offset(o) { value = .sunrise($0) }
        case .sunset(let o): offset(o) { value = .sunset($0) }
        }
    }
    private func offset(_ o: Int, _ set: @escaping (Int) -> Void) -> some View {
        Stepper(o == 0 ? "Pile à l'heure" : "\(abs(o)) min \(o < 0 ? "avant" : "après")", value: Binding(get: { o }, set: set), in: -180...180, step: 15)
    }
}

struct ZoneEditor: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    var done: (String) -> Void
    @State private var name = "Autour de la maison"
    @State private var radius = 500.0
    @State private var busy = false
    var body: some View {
        NavigationStack {
            Form {
                TextField("Nom", text: $name)
                Section {
                    VStack(alignment: .leading) { Text("Rayon : \(Int(radius)) m"); Slider(value: $radius, in: 100...5000, step: 100) { Text("Rayon") }.labelsHidden() }
                } footer: { Text("Centré sur l'emplacement de la maison réglé dans Home Assistant.") }
            }
            .formStyle(.grouped).navigationTitle("Nouveau périmètre").inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Créer") {
                        busy = true
                        Task { defer { busy = false }; do { done(try await home.createZone(name.trimmingCharacters(in: .whitespaces), radius: radius)); dismiss() } catch { home.show(error); dismiss() } }
                    }.disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .sheetSize(440, 340)
    }
}

extension Home {
    func createZone(_ name: String, radius: Double) async throws -> String {
        guard let h = entity("zone.home"), let la = h["latitude"].double, let lo = h["longitude"].double else { throw HAError.server("L'emplacement de la maison n'est pas réglé dans Home Assistant.") }
        let before = Set(zones.map(\.id))
        // Passive : elle sert aux scénarios sans remplacer « À la maison » dans l'affichage.
        _ = try await backend.send("zone/create", ["name": .string(name), "latitude": JSON(la), "longitude": JSON(lo), "radius": JSON(radius), "passive": true, "icon": "mdi:map-marker-radius"])
        for _ in 0..<25 {
            if let z = entities.values.first(where: { $0.domain == "zone" && !before.contains($0.id) }) { Presence.shared.refreshRegions(self); return z.id }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw HAError.timeout
    }
}

// MARK: Actions

private struct StepsSection: View {
    @Environment(Home.self) private var home
    @Binding var steps: [Step]
    var body: some View {
        Section("Faire") {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                NavigationLink { StepEditor(value: Binding(get: { steps.indices.contains(i) ? steps[i] : s }, set: { if steps.indices.contains(i) { steps[i] = $0 } })) } label: {
                    Label { Text(phrase(s)) } icon: { Image(systemName: s.symbol).foregroundStyle(.tint) }
                }
                .contextMenu { Button("Retirer", systemImage: "trash", role: .destructive) { steps.remove(at: i) } }
            }
            .onDelete { steps.remove(atOffsets: $0) }
            .onMove { steps.move(fromOffsets: $0, toOffset: $1) }
            Menu {
                Button("Allumer", systemImage: "power") { steps.append(.power(entities: [], on: true)) }
                Button("Éteindre", systemImage: "poweroff") { steps.append(.power(entities: [], on: false)) }
                if home.devices.contains(where: { $0.kind == .light }) { Button("Régler une lumière", systemImage: "lightbulb.fill") { steps.append(.light(entities: [], brightness: 70, color: .white(kelvin: 2700))) } }
                if let f = home.devices.first(where: { $0.kind == .purifier || $0.kind == .fan }) { Button("Régler un ventilateur ou purificateur", systemImage: "fan.fill") { steps.append(.fan(entity: f.primary.id, speed: 50, preset: nil)) } }
                if let v = home.vacuum { Button("Lancer le robot", systemImage: "robotic.vacuum.fill") { steps.append(.clean(entity: v.primary.id, rooms: [])) } }
                if let a = home.ambiances.first { Button("Activer une ambiance", systemImage: "sparkles") { steps.append(.ambiance(a.id)) } }
                Button("Attendre", systemImage: "hourglass") { steps.append(.wait(minutes: 5)) }
                Button("Afficher un message dans l'app", systemImage: "bell.fill") { steps.append(.message("")) }
            } label: { Label("Ajouter", systemImage: "plus") }
        }
    }
    private func phrase(_ s: Step) -> String { let t = s.text(home); return t.prefix(1).uppercased() + t.dropFirst() }
}

extension Step {
    var symbol: String {
        switch self {
        case .power(_, let on): on ? "power" : "poweroff"
        case .light: "lightbulb.fill"
        case .fan: "fan.fill"
        case .clean: "robotic.vacuum.fill"
        case .ambiance: "sparkles"
        case .wait: "hourglass"
        case .message: "bell.fill"
        }
    }
}

private struct StepEditor: View {
    @Environment(Home.self) private var home
    @Binding var value: Step
    @State private var hue = 0.1
    @State private var sat = 0.8
    var body: some View {
        Form {
            switch value {
            case .power(let e, let on):
                Picker("Action", selection: Binding(get: { on }, set: { value = .power(entities: e, on: $0) })) { Text("Allumer").tag(true); Text("Éteindre").tag(false) }.pickerStyle(.segmented).labelsHidden()
                DeviceChecks(devices: home.controllable, chosen: Binding(get: { e }, set: { value = .power(entities: $0, on: on) }))
            case .light(let e, let b, let c):
                DeviceChecks(devices: home.devices.filter { $0.kind == .light }, chosen: Binding(get: { e }, set: { value = .light(entities: $0, brightness: b, color: c) }))
                Section("Réglage") {
                    VStack(alignment: .leading) { Text("Luminosité : \(b) %"); Slider(value: Binding(get: { Double(b) }, set: { value = .light(entities: e, brightness: Int($0), color: c) }), in: 1...100) { Text("Luminosité") }.labelsHidden() }
                    Picker("Lumière", selection: Binding(get: { kind(c) }, set: { k in value = .light(entities: e, brightness: b, color: k == 0 ? nil : k == 1 ? .white(kelvin: 2700) : .color(hue: hue * 360, sat: sat * 100)) })) { Text("Sans changer").tag(0); Text("Blanc").tag(1); Text("Couleur").tag(2) }
                    if case .white(let k) = c { VStack(alignment: .leading) { HStack { Text("Blanc : \(k) K"); Spacer(); Circle().fill(Color(kelvin: Double(k))).frame(width: 22, height: 22) }; Slider(value: Binding(get: { Double(k) }, set: { value = .light(entities: e, brightness: b, color: .white(kelvin: Int($0 / 50) * 50)) }), in: 1700...6500) { Text("Blanc") }.labelsHidden() } }
                    if case .color(let h, let s) = c {
                        ColorPad(hue: $hue, sat: $sat) { _ in value = .light(entities: e, brightness: b, color: .color(hue: (hue * 360).rounded(), sat: (sat * 100).rounded())) }.padding(.vertical, 6).onAppear { hue = h / 360; sat = s / 100 }
                    }
                }
            case .fan(let e, let speed, let preset):
                let list = home.devices.filter { $0.kind == .purifier || $0.kind == .fan }
                let device = list.first { $0.primary.id == e }, presets = device?.shownPresets ?? []
                Picker("Appareil", selection: Binding(get: { e }, set: { value = .fan(entity: $0, speed: speed ?? 50, preset: nil) })) { ForEach(list) { Text($0.name).tag($0.primary.id) } }
                Picker("Mode", selection: Binding(get: { preset }, set: { value = .fan(entity: e, speed: $0 == nil ? speed ?? 50 : nil, preset: $0) })) { Text("Vitesse choisie").tag(String?.none); ForEach(presets, id: \.self) { Text(device?.presetLabel($0) ?? Labels.preset($0)).tag(Optional($0)) } }
                if preset == nil { VStack(alignment: .leading) { Text("Vitesse : \(device?.speed(near: Double(speed ?? 50)) ?? speed ?? 50) %"); Slider(value: Binding(get: { Double(speed ?? 50) }, set: { value = .fan(entity: e, speed: device?.speed(near: $0) ?? Int($0), preset: nil) }), in: 1...100) { Text("Vitesse") }.labelsHidden() } }
            case .clean(let e, let rooms):
                let map = home.vacuum?.map.flatMap { VacuumMap($0) }
                Section {
                    if let map, home.cleanService != nil {
                        ForEach(map.rooms) { r in Toggle(r.name, isOn: Binding(get: { rooms.contains(r.id) }, set: { on in value = .clean(entity: e, rooms: (on ? rooms + [r.id] : rooms.filter { $0 != r.id }).sorted()) })) }
                    } else { Text("Le robot nettoie toute la maison.") }
                } footer: { if map != nil { Text("Sans pièce choisie, il nettoie toute la maison.") } }
            case .ambiance(let s): Picker("Ambiance", selection: Binding(get: { s }, set: { value = .ambiance($0) })) { ForEach(home.ambiances) { Text($0.friendlyName).tag($0.id) } }
            case .wait(let m): Stepper("Attendre \(m) min", value: Binding(get: { m }, set: { value = .wait(minutes: $0) }), in: 1...240)
            case .message(let t):
                Section { TextField("Message", text: Binding(get: { t }, set: { value = .message($0) }), prompt: Text("Pense à aérer"), axis: .vertical) } footer: { Text("Le message apparaît sur l'accueil de HestiaVestia. Les notifications à distance demandent un compte développeur Apple payant.") }
            }
        }
        .formStyle(.grouped).navigationTitle("Action").inlineTitle()
    }
    private func kind(_ c: LightColor?) -> Int { switch c { case nil: 0; case .white: 1; case .color: 2 } }
}

private struct DeviceChecks: View {
    @Environment(Home.self) private var home
    let devices: [Device]
    @Binding var chosen: [String]
    var body: some View {
        Section("Appareils") {
            ForEach(devices) { d in
                Toggle(isOn: Binding(get: { chosen.contains(d.primary.id) }, set: { if $0 { chosen.append(d.primary.id) } else { chosen.removeAll { $0 == d.primary.id } } })) {
                    Label { VStack(alignment: .leading) { Text(d.name); if let a = home.area(d.areaID) { Text(a.name).font(.caption).foregroundStyle(.secondary) } } } icon: { Image(systemName: d.kind.symbol) }
                }
            }
        }
    }
}
