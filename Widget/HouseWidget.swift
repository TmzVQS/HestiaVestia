import AppIntents
import SwiftUI
import WidgetKit

/// Ce que le widget sait de la maison à un moment donné.
struct Snapshot: Codable {
    var date = Date()
    var plan = WidgetPlan()
    var on: Set<String> = [], gone: Set<String> = []
    /// Pour les volets, serrures et alarmes : l'état en mots, et ceux qui demandent un code.
    var words: [String: String] = [:], coded: Set<String> = []
    var robot, pm25, temperature, humidity: String?

    private static let key = "dernier"
    static var last: Snapshot? { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) } }

    static func fetch(_ plan: WidgetPlan) async throws -> Snapshot {
        let all = try await Remote.client().rest("GET", "api/states", nil).array
        var by: [String: JSON] = [:]
        for s in all { if let id = s["entity_id"].string { by[id] = s } }
        var r = Snapshot(plan: plan)
        // Tous les appareils : plusieurs widgets aux réglages différents partagent ce relevé.
        for id in Set(plan.lights + plan.items.map(\.id) + (plan.choices ?? []).map(\.id)) {
            let s = by[id]?["state"].text ?? "unavailable"
            if s == "unavailable" { r.gone.insert(id) } else if Quick.isOn(id, s) { r.on.insert(id) }
            if Quick.isSensitive(id) {
                r.words[id] = Quick.stateName(id, s)
                if Quick.needsCode(id, codeFormat: by[id]?["attributes"]["code_format"] ?? .null) { r.coded.insert(id) }
            }
        }
        for (id, on) in Wish.current where !r.gone.contains(id) { if on { r.on.insert(id) } else { r.on.remove(id) } }
        func value(_ id: String?, _ digits: Int) -> String? {
            guard let id, let e = by[id], let n = e["state"].double, n.isFinite else { return nil }
            return n.formatted(.number.precision(.fractionLength(0...digits)).locale(fr)) + "\u{202F}" + e["attributes"]["unit_of_measurement"].text
        }
        r.pm25 = value(plan.pm25, 0); r.temperature = value(plan.temperature, 1); r.humidity = value(plan.humidity, 0)
        r.robot = plan.robot.flatMap { by[$0]?["state"].string }.map { ["cleaning": "Nettoie", "returning": "Rentre", "docked": "À la base", "paused": "En pause", "idle": "Inactif", "error": "Bloqué", "unavailable": "Injoignable"][$0] ?? $0 }
        if let d = try? JSONEncoder().encode(r) { UserDefaults.standard.set(d, forKey: key) }
        return r
    }

    var lit: Int { plan.lights.filter(on.contains).count }
    var lightText: String { lit == 0 ? "Tout est éteint" : lit == 1 ? "1 lumière allumée" : "\(lit) lumières allumées" }

    static let sample = Snapshot(plan: WidgetPlan(house: "Maison", lights: ["light.a", "light.b"], items: [
        .init(id: "light.a", name: "Salon", symbol: "lightbulb.fill"), .init(id: "light.b", name: "Chambre", symbol: "lightbulb.fill"),
        .init(id: "fan.a", name: "Purificateur", symbol: "air.purifier.fill"), .init(id: "vacuum.a", name: "Robot", symbol: "robotic.vacuum.fill")]),
        on: ["light.a", "fan.a"], robot: "À la base", pm25: "5\u{202F}µg/m³", temperature: "20,5\u{202F}°C")
}

/// Ce qui vient d'être demandé, montré tout de suite : certains appareils mettent plusieurs secondes à annoncer leur nouvel état.
enum Wish {
    private static let key = "voulu", life = 25.0
    private struct One: Codable { let on: Bool, date: Date }
    private static var all: [String: One] {
        get { (UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: One].self, from: $0) } ?? [:]).filter { abs($0.value.date.timeIntervalSinceNow) < life } }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }
    static var current: [String: Bool] { all.mapValues(\.on) }

    /// Attend la confirmation un court instant ; sinon retient la demande, vérifiée au passage suivant.
    static func settle(_ ids: [String], on: Bool) async throws {
        let client = try Remote.client()
        var left = ids
        for _ in 0..<5 {
            try? await Task.sleep(for: .milliseconds(400))
            var still: [String] = []
            for id in left { if let s = try? await client.rest("GET", "api/states/\(id)", nil)["state"].text, Quick.isOn(id, s) != on { still.append(id) } }
            left = still
            if left.isEmpty { break }
        }
        var a = all
        ids.forEach { a[$0] = nil }
        left.forEach { a[$0] = One(on: on, date: Date()) }
        all = a
    }
}

/// Un volet, une serrure ou une alarme vient d'être touché : le widget attend la confirmation quelques secondes.
enum Ask {
    private static let key = "confirmer", life = 10.0
    static var current: (id: String, until: Date)? {
        guard let id = UserDefaults.standard.string(forKey: key), let d = UserDefaults.standard.object(forKey: key + ".date") as? Date else { return nil }
        let until = d.addingTimeInterval(life)
        return d <= Date() && until > Date() ? (id, until) : nil
    }
    static func set(_ id: String?) {
        UserDefaults.standard.set(id, forKey: key)
        UserDefaults.standard.set(Date(), forKey: key + ".date")
    }
}

let fr = Locale(identifier: "fr_FR")

struct HouseEntry: TimelineEntry {
    enum Trouble { case signedOut, offline }
    let date: Date
    var shot: Snapshot?
    var trouble: Trouble?
    var settings = HouseSettings()
    var asking: String?
    /// Numéro de la copie, voir `repeated`.
    var copy = 0
    var items: [WidgetPlan.Item] { shot?.plan.shown(settings.chosen) ?? [] }

    /// iOS 27 garde à l'écran l'image d'avant tant qu'une autre ne la pousse pas (après un appui surtout) : on lui redonne la même plusieurs fois.
    func repeated(until end: Date = .distantFuture) -> [HouseEntry] {
        [0, 0.5, 1, 1.5, 2, 3, 5, 8, 30, 120].enumerated().map { i, s in HouseEntry(date: date.addingTimeInterval(s), shot: shot, trouble: trouble, settings: settings, asking: asking, copy: i) }
            .filter { $0.date < end }
    }
}

// MARK: - « Modifier le widget »

struct HouseDevice: AppEntity {
    let id: String
    let name: String
    let room: String?
    let symbol: String
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Appareil"
    var displayRepresentation: DisplayRepresentation {
        room.map { DisplayRepresentation(title: "\(name)", subtitle: "\($0)", image: .init(systemName: symbol)) } ?? DisplayRepresentation(title: "\(name)", image: .init(systemName: symbol))
    }
    static let defaultQuery = HouseDeviceQuery()
}
/// La liste vient de l'app, déjà triée : pas besoin du serveur pour choisir.
struct HouseDeviceQuery: EntityStringQuery {
    private var all: [HouseDevice] { (Vault.load(WidgetPlan.self, "widget")?.choices ?? []).map { HouseDevice(id: $0.id, name: $0.name, room: $0.room, symbol: $0.symbol) } }
    func entities(for ids: [String]) async throws -> [HouseDevice] { all.filter { ids.contains($0.id) } }
    func entities(matching s: String) async throws -> [HouseDevice] { all.filter { $0.name.localizedStandardContains(s) || ($0.room ?? "").localizedStandardContains(s) } }
    func suggestedEntities() async throws -> [HouseDevice] { all }
}

enum HouseContent: String, AppEnum {
    case infos, devices
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Contenu"
    static let caseDisplayRepresentations: [HouseContent: DisplayRepresentation] = [.infos: "Les infos", .devices: "Les appareils"]
}

struct HouseSettings: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Maison"
    static let description = IntentDescription("Sans appareil choisi, le widget montre tes favoris.")
    @Parameter(title: "Montrer", default: .infos) var content: HouseContent
    @Parameter(title: "Appareil 1") var one: HouseDevice?
    @Parameter(title: "Appareil 2") var two: HouseDevice?
    @Parameter(title: "Appareil 3") var three: HouseDevice?
    @Parameter(title: "Appareil 4") var four: HouseDevice?
    @Parameter(title: "Lumières", default: true) var lights: Bool
    @Parameter(title: "Qualité de l'air", default: true) var air: Bool
    @Parameter(title: "Température", default: true) var temperature: Bool
    @Parameter(title: "Robot", default: true) var robot: Bool

    var chosen: [String] { [one, two, three, four].compactMap { $0?.id } }
    var hasInfos: Bool { lights || air || temperature || robot }

    static var parameterSummary: some ParameterSummary {
        When(widgetFamily: .equalTo, .systemMedium) {
            Summary { \.$one; \.$two; \.$three; \.$four; \.$lights; \.$air; \.$temperature; \.$robot }
        } otherwise: {
            When(widgetFamily: .equalTo, .systemSmall) {
                Summary { \.$content; \.$one; \.$two; \.$three; \.$four; \.$lights; \.$air; \.$temperature; \.$robot }
            } otherwise: {
                Summary { \.$lights; \.$air; \.$temperature; \.$robot }
            }
        }
    }
}

struct HouseProvider: AppIntentTimelineProvider {
    func placeholder(in c: Context) -> HouseEntry { HouseEntry(date: Date(), shot: .sample) }
    func snapshot(for settings: HouseSettings, in c: Context) async -> HouseEntry {
        HouseEntry(date: Date(), shot: c.isPreview ? .sample : Snapshot.last ?? .sample, settings: settings)
    }
    func timeline(for settings: HouseSettings, in c: Context) async -> Timeline<HouseEntry> {
        // La question s'affiche tout de suite, sans attendre le serveur, et s'efface seule.
        if let ask = Ask.current, let last = Snapshot.last {
            let e = HouseEntry(date: Date(), shot: last, settings: settings, asking: ask.id)
            return Timeline(entries: e.repeated(until: ask.until) + HouseEntry(date: ask.until, shot: last, settings: settings).repeated(), policy: .after(ask.until.addingTimeInterval(10)))
        }
        var e = await now()
        e.settings = settings
        // iOS garde le dernier mot : il espace les passages d'un widget peu regardé.
        return Timeline(entries: e.repeated(), policy: .after(Date().addingTimeInterval(!Wish.current.isEmpty ? 30 : e.trouble == .offline ? 10 * 60 : 20 * 60)))
    }
    private func now() async -> HouseEntry {
        guard let plan = Vault.load(WidgetPlan.self, "widget"), Vault.load(Credentials.self, "session") != nil else { return HouseEntry(date: Date(), trouble: .signedOut) }
        // Juste après un réveil, le Wi-Fi n'est pas toujours prêt : un deuxième essai suffit le plus souvent.
        for i in 0..<2 {
            if i > 0 { try? await Task.sleep(for: .seconds(1)) }
            if let s = try? await HAClient.withTimeout(11, { try await Snapshot.fetch(plan) }) { return HouseEntry(date: Date(), shot: s) }
        }
        return HouseEntry(date: Date(), shot: Snapshot.last, trouble: .offline)
    }
}

/// Un appareil touché dans le widget.
struct ToggleInWidget: AppIntent {
    static let title: LocalizedStringResource = "Changer un appareil"
    static let isDiscoverable = false
    @Parameter(title: "Appareil") var id: String
    @Parameter(title: "Allumer") var on: Bool
    init() {}
    init(_ id: String, on: Bool) { self.id = id; self.on = on }
    func perform() async throws -> some IntentResult {
        let state = Wish.current[id] != nil ? nil : try? await Remote.client().rest("GET", "api/states/\(id)", nil)["state"].text
        let actual = Wish.current[id] ?? state.map { Quick.isOn(id, $0) }
        guard let want = Quick.wanted(asked: on, actual: actual, sent: Sent.last(id)) else { return .result() }
        try await Remote.set(id, on: want)
        Sent.note(id, on: want)
        try await Wish.settle([id], on: want)
        return .result()
    }
}

/// Le dernier ordre donné depuis le widget, pour reconnaître un appui fait sur une image en retard.
enum Sent {
    private static func key(_ id: String) -> String { "ordre.\(id)" }
    static func last(_ id: String) -> Bool? {
        guard let d = UserDefaults.standard.dictionary(forKey: key(id)), let date = d["date"] as? Date, abs(date.timeIntervalSinceNow) < 15 else { return nil }
        return d["on"] as? Bool
    }
    static func note(_ id: String, on: Bool) { UserDefaults.standard.set(["on": on, "date": Date()], forKey: key(id)) }
}

/// Volet, serrure, alarme : le premier appui pose la question, le deuxième agit.
struct AskInWidget: AppIntent {
    static let title: LocalizedStringResource = "Demander confirmation"
    static let isDiscoverable = false
    @Parameter(title: "Appareil") var id: String
    init() {}
    init(_ id: String) { self.id = id }
    func perform() async throws -> some IntentResult { Ask.set(id); return .result() }
}

struct ConfirmInWidget: AppIntent {
    static let title: LocalizedStringResource = "Confirmer"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "Appareil") var id: String
    @Parameter(title: "Ouvrir") var on: Bool
    init() {}
    init(_ id: String, on: Bool) { self.id = id; self.on = on }
    func perform() async throws -> some IntentResult {
        // iOS peut effacer la question en retard : passé le délai, on redemande.
        guard Ask.current?.id == id else { Ask.set(id); return .result() }
        Ask.set(nil)
        try await Remote.set(id, on: on)
        try await Wish.settle([id], on: on)
        return .result()
    }
}

struct LightsOffInWidget: AppIntent {
    static let title: LocalizedStringResource = "Éteindre les lumières"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult {
        try await Remote.call("light", "turn_off", "all")
        let plan = Vault.load(WidgetPlan.self, "widget")
        try await Wish.settle((plan?.lights ?? []).filter { Snapshot.last?.on.contains($0) ?? false }, on: false)
        return .result()
    }
}

struct HouseView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HouseEntry
    private var show: HouseSettings { entry.settings }

    var body: some View {
        Group {
            if let s = entry.shot {
                switch family {
                case .accessoryCircular:
                    ZStack { AccessoryWidgetBackground(); VStack(spacing: 0) { Image(systemName: s.lit > 0 ? "lightbulb.fill" : "lightbulb"); Text("\(s.lit)").font(.headline) } }
                        .accessibilityElement().accessibilityLabel(s.lightText)
                case .accessoryInline: Label(s.lightText, systemImage: "house.fill")
                case .accessoryRectangular:
                    VStack(alignment: .leading, spacing: 1) {
                        Label(s.plan.house, systemImage: "house.fill").font(.headline).widgetAccentable()
                        if show.lights { Text(s.lightText) }
                        if let a = air(s) { Text(a).foregroundStyle(.secondary) }
                        if let r = s.robot, show.robot, !show.lights || air(s) == nil { Text("Robot : \(r)").foregroundStyle(.secondary) }
                    }.frame(maxWidth: .infinity, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
                case .systemMedium: HStack(spacing: 14) { if show.hasInfos { summary(s) }; tiles(s, columns: show.hasInfos ? 2 : 4) }
                default: if show.content == .devices || !show.hasInfos { tiles(s, columns: 2) } else { summary(s) }
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: entry.trouble == .offline ? "wifi.exclamationmark" : "house.fill").font(.title2)
                    if family != .accessoryCircular { Text(entry.trouble == .offline ? "Maison injoignable" : "Ouvre HestiaVestia une fois").font(.footnote).multilineTextAlignment(.center) }
                }
            }
        }
        .containerBackground(for: .widget) { Color(uiColor: .secondarySystemGroupedBackground) }
        .environment(\.locale, fr)
        // Un point invisible rend chaque copie différente, sans refaire les boutons : un appui en cours serait perdu.
        .overlay(alignment: .bottom) { Color.primary.opacity(0.004).frame(width: 2 + CGFloat(entry.copy), height: 1).allowsHitTesting(false).accessibilityHidden(true) }
        // Une animation resterait bloquée sur sa première image (voir `repeated`).
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }

    private func air(_ s: Snapshot) -> String? {
        let l = [show.air ? s.pm25.map { "Air \($0)" } : nil, show.temperature ? s.temperature : nil].compactMap { $0 }
        return l.isEmpty ? nil : l.joined(separator: " · ")
    }

    private func summary(_ s: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(s.plan.house, systemImage: "house.fill").font(.headline).lineLimit(1).widgetAccentable()
            if show.lights { Text(s.lightText).font(.subheadline.weight(.medium)) }
            Group {
                if show.air, let a = s.pm25 { Label(a, systemImage: "aqi.medium") }
                if show.temperature, let t = s.temperature { Label([t, s.humidity].compactMap { $0 }.joined(separator: " · "), systemImage: "thermometer.medium") }
                if show.robot, let r = s.robot { Label(r, systemImage: "robotic.vacuum.fill") }
            }
            .font(.caption).foregroundStyle(.secondary).labelStyle(Tight())
            Spacer(minLength: 0)
            HStack {
                if entry.trouble == .offline { Image(systemName: "wifi.slash").foregroundStyle(.orange).accessibilityLabel("Maison injoignable") }
                Text(s.date, format: .dateTime.hour().minute()).foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                if show.lights, s.lit > 0 {
                    Button(intent: LightsOffInWidget()) { Image(systemName: "lightbulb.slash.fill").padding(.horizontal, 2) }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.orange).accessibilityLabel("Éteindre les lumières")
                }
            }
            .font(.caption2)
        }
        .lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func tiles(_ s: Snapshot, columns: Int) -> some View {
        let items = entry.items
        return Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { i in
                GridRow { ForEach(items[i..<min(i + columns, items.count)]) { tile($0, s) } }
            }
        }
        .frame(maxWidth: .infinity)
        // Sans la colonne d'infos, rien d'autre ne dirait que ces états datent.
        .overlay(alignment: .topTrailing) {
            if entry.trouble == .offline, family == .systemSmall || !show.hasInfos { Image(systemName: "wifi.slash").font(.caption2).foregroundStyle(.orange).padding(5).accessibilityLabel("Maison injoignable") }
        }
    }

    @ViewBuilder private func tile(_ x: WidgetPlan.Item, _ s: Snapshot) -> some View {
        let on = s.on.contains(x.id), gone = s.gone.contains(x.id), asking = entry.asking == x.id
        let face = VStack(spacing: 4) {
            Image(systemName: asking ? "hand.tap.fill" : symbol(x, on)).font(.body)
            Text(asking ? Quick.question(x.id, on: !on) : x.name).font(.caption2.weight(asking ? .bold : .medium)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8).padding(.horizontal, 3)
            if !asking, let w = s.words[x.id], !gone { Text(w).font(.system(size: 9)).opacity(0.75).lineLimit(1).minimumScaleFactor(0.7) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(asking ? Color.white : on ? Color.black : .primary)
        .background(asking ? AnyShapeStyle(Color.red.gradient) : on ? AnyShapeStyle(Color.orange.gradient) : AnyShapeStyle(.fill.tertiary), in: .rect(cornerRadius: 14))
        .opacity(gone ? 0.4 : 1)
        Group {
            if gone || s.coded.contains(x.id) { face } // Pas de bouton : l'appui ouvre l'app, où le code se tape.
            else if asking { Button(intent: ConfirmInWidget(x.id, on: !on)) { face } }
            else if Quick.isSensitive(x.id) { Button(intent: AskInWidget(x.id)) { face } }
            else { Button(intent: ToggleInWidget(x.id, on: !on)) { face } }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel(asking ? "\(x.name). \(Quick.question(x.id, on: !on))" : x.name)
        .accessibilityValue(gone ? "Injoignable" : s.words[x.id] ?? (on ? "Allumé" : "Éteint"))
    }

    private func symbol(_ x: WidgetPlan.Item, _ on: Bool) -> String {
        switch Quick.domain(x.id) {
        case "lock": on ? "lock.open.fill" : "lock.fill"
        case "cover": on ? "blinds.vertical.open" : "blinds.vertical.closed"
        default: x.symbol
        }
    }
}

private struct Tight: LabelStyle {
    func makeBody(configuration c: Configuration) -> some View { HStack(spacing: 5) { c.icon.frame(width: 14); c.title } }
}

struct HouseWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "maison", intent: HouseSettings.self, provider: HouseProvider()) { HouseView(entry: $0) }
            .configurationDisplayName("Maison").description("Les lumières, l'air, le robot, et tes appareils à portée de doigt. Tout se choisit dans « Modifier le widget ».")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
