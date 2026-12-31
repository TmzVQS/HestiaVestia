import AppIntents
import SwiftUI
import WidgetKit

/// Ce que le widget sait de la maison à un moment donné.
struct Snapshot: Codable {
    var date = Date()
    var plan = WidgetPlan()
    var on: Set<String> = [], gone: Set<String> = []
    var robot, pm25, temperature, humidity: String?

    private static let key = "dernier"
    static var last: Snapshot? { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) } }

    static func fetch(_ plan: WidgetPlan) async throws -> Snapshot {
        let all = try await Remote.client().rest("GET", "api/states", nil).array
        var by: [String: JSON] = [:]
        for s in all { if let id = s["entity_id"].string { by[id] = s } }
        var r = Snapshot(plan: plan)
        for id in Set(plan.lights + plan.items.map(\.id)) {
            let s = by[id]?["state"].text ?? "unavailable"
            if s == "unavailable" { r.gone.insert(id) } else if isOn(id, s) { r.on.insert(id) }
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

    static func isOn(_ id: String, _ state: String) -> Bool {
        switch id.prefix(while: { $0 != "." }) {
        case "vacuum": ["cleaning", "returning"].contains(state)
        case "climate": !["off", "unknown"].contains(state)
        case "media_player": !["off", "standby", "idle", "unknown"].contains(state)
        default: state == "on"
        }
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
            for id in left { if let s = try? await client.rest("GET", "api/states/\(id)", nil)["state"].text, Snapshot.isOn(id, s) != on { still.append(id) } }
            left = still
            if left.isEmpty { break }
        }
        var a = all
        ids.forEach { a[$0] = nil }
        left.forEach { a[$0] = One(on: on, date: Date()) }
        all = a
    }
}

let fr = Locale(identifier: "fr_FR")

struct HouseEntry: TimelineEntry {
    enum Trouble { case signedOut, offline }
    let date: Date
    var shot: Snapshot?
    var trouble: Trouble?
}

struct HouseProvider: TimelineProvider {
    func placeholder(in c: Context) -> HouseEntry { HouseEntry(date: Date(), shot: .sample) }
    func getSnapshot(in c: Context, completion: @escaping (HouseEntry) -> Void) {
        completion(HouseEntry(date: Date(), shot: c.isPreview ? .sample : Snapshot.last ?? .sample))
    }
    func getTimeline(in c: Context, completion: @escaping (Timeline<HouseEntry>) -> Void) {
        Task {
            let e = await now()
            // iOS garde le dernier mot : il espace les passages d'un widget peu regardé.
            completion(Timeline(entries: [e], policy: .after(Date().addingTimeInterval(!Wish.current.isEmpty ? 30 : e.trouble == .offline ? 10 * 60 : 20 * 60))))
        }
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
                        Text(s.lightText)
                        Text(air(s) ?? s.robot.map { "Robot : \($0)" } ?? "").foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
                case .systemMedium: HStack(spacing: 14) { summary(s); tiles(s) }
                default: summary(s)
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
    }

    private func air(_ s: Snapshot) -> String? {
        let l = [s.pm25.map { "Air \($0)" }, s.temperature].compactMap { $0 }
        return l.isEmpty ? nil : l.joined(separator: " · ")
    }

    private func summary(_ s: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(s.plan.house, systemImage: "house.fill").font(.headline).lineLimit(1).widgetAccentable()
            Text(s.lightText).font(.subheadline.weight(.medium))
            Group {
                if let a = s.pm25 { Label(a, systemImage: "aqi.medium") }
                if let t = s.temperature { Label([t, s.humidity].compactMap { $0 }.joined(separator: " · "), systemImage: "thermometer.medium") }
                if let r = s.robot { Label(r, systemImage: "robotic.vacuum.fill") }
            }
            .font(.caption).foregroundStyle(.secondary).labelStyle(Tight())
            Spacer(minLength: 0)
            HStack {
                if entry.trouble == .offline { Image(systemName: "wifi.slash").foregroundStyle(.orange).accessibilityLabel("Maison injoignable") }
                Text(s.date, format: .dateTime.hour().minute()).foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                if s.lit > 0 {
                    Button(intent: LightsOffInWidget()) { Image(systemName: "lightbulb.slash.fill").padding(.horizontal, 2) }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.orange).accessibilityLabel("Éteindre les lumières")
                }
            }
            .font(.caption2)
        }
        .lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func tiles(_ s: Snapshot) -> some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(Array(stride(from: 0, to: s.plan.items.count, by: 2)), id: \.self) { i in
                GridRow { ForEach(s.plan.items[i..<min(i + 2, s.plan.items.count)]) { tile($0, on: s.on.contains($0.id), gone: s.gone.contains($0.id)) } }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func tile(_ x: WidgetPlan.Item, on: Bool, gone: Bool) -> some View {
        Button(intent: ToggleInWidget(x.id, on: !on)) {
            VStack(spacing: 4) {
                Image(systemName: x.symbol).font(.body)
                Text(x.name).font(.caption2.weight(.medium)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.9).padding(.horizontal, 3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(on ? Color.black : .primary)
            .background(on ? AnyShapeStyle(Color.orange.gradient) : AnyShapeStyle(.fill.tertiary), in: .rect(cornerRadius: 14))
            .opacity(gone ? 0.4 : 1)
        }
        .buttonStyle(.plain).disabled(gone)
        .accessibilityLabel(x.name).accessibilityValue(gone ? "Injoignable" : on ? "Allumé" : "Éteint")
    }
}

private struct Tight: LabelStyle {
    func makeBody(configuration c: Configuration) -> some View { HStack(spacing: 5) { c.icon.frame(width: 14); c.title } }
}

struct HouseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "maison", provider: HouseProvider()) { HouseView(entry: $0) }
            .configurationDisplayName("Maison").description("Les lumières, l'air, le robot, et tes appareils favoris à portée de doigt.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
