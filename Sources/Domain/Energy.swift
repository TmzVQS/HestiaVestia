import Foundation

/// Consommation d'un appareil sans compteur, calculée à partir de son état. Toujours présentée comme une estimation.
struct PowerProfile: Codable, Equatable, Sendable {
    var max: Double
    var standby: Double

    /// Valeurs de départ. Ampoules : moyenne de deux Yeelight couleur mesurées (projet Powercalc).
    /// Purificateur : 38 W annoncés par Xiaomi. Ventilateur, robot et veilles : ordres de grandeur à ajuster.
    static func standard(_ k: DeviceKind) -> PowerProfile? {
        switch k {
        case .light: PowerProfile(max: 9.3, standby: 1.1)
        case .purifier: PowerProfile(max: 38, standby: 1.5)
        case .fan: PowerProfile(max: 24, standby: 1)
        case .vacuum: PowerProfile(max: 35, standby: 3)
        default: nil
        }
    }

    // Puissance (W) selon la luminosité (0, 10 … 100 %), pour un blanc froid, neutre et chaud.
    private static let cold = [2.26, 2.68, 3.22, 3.65, 4.45, 5.15, 5.85, 6.69, 7.58, 8.36, 9.29]
    private static let neutral = [1.96, 2.27, 2.57, 2.89, 3.04, 3.55, 3.86, 4.26, 4.67, 5.26, 5.97]
    private static let warm = [2.03, 2.25, 2.41, 2.61, 2.90, 3.23, 3.42, 3.52, 4.00, 4.39, 4.72]

    private static func at(_ t: [Double], _ x: Double) -> Double {
        let p = Swift.min(Swift.max(x, 0), 1) * Double(t.count - 1), i = Swift.min(Int(p), t.count - 2)
        return t[i] + (t[i + 1] - t[i]) * (p - Double(i))
    }

    func watts(_ kind: DeviceKind, state: String, _ a: [String: JSON]) -> Double {
        // Injoignable : le plus souvent coupé à l'interrupteur ou débranché.
        if state == "unavailable" || state == "unknown" || state.isEmpty { return 0 }
        switch kind {
        case .light:
            guard state == "on" else { return standby }
            let b = (a["brightness"]?.double ?? 255) / 255
            let w: Double
            if let k = a["color_temp_kelvin"]?.double, k > 0 {
                let m = 1_000_000 / k, c = Self.at(Self.cold, b), n = Self.at(Self.neutral, b), h = Self.at(Self.warm, b)
                w = m <= 373 ? c + (n - c) * Swift.max(0, (m - 153) / 220) : n + (h - n) * Swift.min(1, (m - 373) / 215)
            } else if a["hs_color"]?.array.isEmpty == false {
                w = Self.at(Self.neutral, b) * 0.87
            } else { w = Self.at(Self.cold, b) }
            return w * max / 9.29
        case .purifier, .fan:
            guard state == "on" else { return standby }
            let preset = a["preset_mode"]?.string?.lowercased() ?? ""
            var p = (a["percentage"]?.double ?? 50) / 100
            if kind == .purifier {
                if ["silent", "sleep", "nuit", "night"].contains(where: preset.contains) { p = 0.15 } else if preset.contains("auto") { p = 0.35 }
            }
            // La puissance d'une hélice monte beaucoup plus vite que sa vitesse.
            return standby + (max - standby) * (0.06 + 0.94 * pow(Swift.min(Swift.max(p, 0), 1), 2.2))
        case .vacuum:
            // Il ne tire rien pendant qu'il roule : la recharge à venir est comptée au moment du nettoyage.
            return state == "cleaning" || state == "returning" ? max : standby
        default:
            return state == "on" || state == "playing" || state == "heat" || state == "cool" ? max : standby
        }
    }
}

struct Tariff: Codable, Equatable, Sendable {
    var offPeak = false
    // Tarif réglementé TTC en vigueur depuis le 1er août 2026 (6 kVA). Modifiable dans les réglages.
    var base = 0.2001, peak = 0.2142, low = 0.1589
    var lowStart = 22, lowEnd = 6

    func price(at d: Date, _ cal: Calendar = .current) -> Double {
        guard offPeak else { return base }
        let h = cal.component(.hour, from: d)
        return (lowStart < lowEnd ? h >= lowStart && h < lowEnd : h >= lowStart || h < lowEnd) ? low : peak
    }
}

enum EnergySource: Equatable, Sendable { case energyMeter(String), powerMeter(String), estimate(PowerProfile), unknown }

/// Historique horaire de consommation, en Wh. Home Assistant oublie le détail après une dizaine de jours : l'app garde le sien.
@MainActor @Observable
final class EnergyStore {
    private(set) var hours: [String: [Int: Double]] = [:] { didSet { since = Self.first(hours) } }
    private(set) var loading = false
    private(set) var updated: Date?
    var tariff: Tariff { didSet { save() } }
    private(set) var custom: [String: PowerProfile]
    @ObservationIgnored private let file: URL?

    /// Dernière lumière vue de chaque lampe. Home Assistant n'enregistre ni l'intensité ni la couleur : sans ça, une lampe tamisée comptait comme à fond.
    struct Glow: Codable, Equatable, Sendable {
        var brightness: Double, kelvin: Double?
        func fill(_ a: [String: JSON]) -> [String: JSON] {
            guard a["brightness"]?.double == nil else { return a }
            return a.merging(["brightness": JSON(brightness)].merging(kelvin.map { ["color_temp_kelvin": JSON($0)] } ?? ["hs_color": [0, 100]]) { $1 }) { $1 }
        }
    }
    @ObservationIgnored private(set) var glows: [String: Glow]

    private struct Disk: Codable { var hours: [String: [Int: Double]]; var tariff: Tariff; var custom: [String: PowerProfile]; var glows: [String: Glow]? }

    init(folder: URL?) {
        file = folder?.appending(path: "energie.json")
        let d = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Disk.self, from: $0) }
        // Première ouverture depuis que les lampes sont mieux comptées : les derniers jours sont recalculés.
        let limit = Self.hour(Date()) - 24 * Self.window
        let known = d.map { d in d.glows == nil ? d.hours.mapValues { $0.filter { $0.key < limit } } : d.hours } ?? [:]
        hours = known
        since = Self.first(known)
        glows = d?.glows ?? [:]
        tariff = d?.tariff ?? Tariff()
        custom = d?.custom ?? [:]
    }

    private func save() {
        guard let file else { return }
        let d = Disk(hours: hours, tariff: tariff, custom: custom, glows: glows)
        Task.detached(priority: .utility) { try? JSONEncoder().encode(d).write(to: file, options: .atomic) }
    }

    static func erase() { try? FileManager.default.removeItem(at: Vault.folder.appending(path: "energie.json")) }

    /// Reprend les réglages enregistrés dans Home Assistant, s'il y en a.
    func adopt(_ p: Prefs) {
        if let t = p.tariff { tariff = t }
        if let c = p.profiles { custom = c }
    }

    func source(_ d: Device) -> EnergySource {
        let s = d.entities.filter { $0.domain == "sensor" }
        if let e = s.first(where: { $0.deviceClass == "energy" && ["total", "total_increasing"].contains($0["state_class"].text) }) { return .energyMeter(e.id) }
        if let p = s.first(where: { $0.deviceClass == "power" && $0["state_class"].text == "measurement" }) { return .powerMeter(p.id) }
        if let p = custom[d.id] ?? PowerProfile.standard(d.kind) { return .estimate(p) }
        return .unknown
    }

    /// Puissance à cet instant.
    func watts(_ d: Device) -> Double? {
        if let p = d.entities.first(where: { $0.deviceClass == "power" }), let v = p.number { return p.unit == "kW" ? v * 1000 : v }
        if case .estimate(let p) = source(d) { 
            var a = d.primary.attributes
            if d.kind == .purifier, let s = d.speedShare { a["percentage"] = JSON(s * 100) }
            return p.watts(d.kind, state: d.primary.state, a)
        }
        return nil
    }

    func setProfile(_ p: PowerProfile?, for d: Device, home: Home) {
        custom[d.id] = p
        Task {
            while loading { try? await Task.sleep(for: .milliseconds(150)) }
            // Seules les heures encore détaillées par Home Assistant peuvent être recalculées.
            let limit = Self.hour(Date()) - 24 * Self.window
            hours[d.id] = hours[d.id]?.filter { $0.key < limit }
            save()
            await refresh(home, force: true)
        }
    }

    static let window = 10
    nonisolated static func hour(_ d: Date) -> Int { Int(d.timeIntervalSince1970 / 3600) }

    func refresh(_ home: Home, force: Bool = false) async {
        guard home.loaded, home.status.isOnline, !loading else { return }
        if !force, let updated, Date().timeIntervalSince(updated) < 60 { return }
        loading = true
        defer { loading = false }
        let now = Date(), nowHour = Self.hour(now)
        for d in home.devices where d.kind == .light && d.primary.isOn {
            if let b = d.primary["brightness"].double { glows[d.id] = Glow(brightness: b, kelvin: d.primary.isWhite ? d.primary["color_temp_kelvin"].double ?? 2700 : nil) }
        }
        let jobs = home.devices.compactMap { d -> Job? in
            let src = source(d)
            guard src != .unknown else { return nil }
            // L'heure en cours et la précédente changent encore : on les refait.
            return Job(device: d.id, entity: d.primary.id, kind: d.kind, source: src, glow: glows[d.id], fine: d.fineTarget, from: max(nowHour - 24 * Self.window, (hours[d.id]?.keys.max() ?? 0) - 1))
        }
        let backend = home.backend
        // Quatre appareils à la fois, puis un seul affichage à la fin.
        let fresh = await withTaskGroup(of: (String, [Int: Double]?).self) { g in
            var left = jobs[...], out: [String: [Int: Double]] = [:]
            func next() { if let j = left.popFirst() { g.addTask { (j.device, try? await Self.fetch(j, backend, now)) } } }
            for _ in 0..<4 { next() }
            while let (id, h) = await g.next() { out[id] = h; next() }
            return out
        }
        if !fresh.isEmpty {
            var all = hours
            for (id, h) in fresh { all[id, default: [:]].merge(h) { $1 } }
            hours = all
        }
        if Task.isCancelled { save(); return }
        updated = now
        save()
    }

    private struct Job: Sendable { let device: String, entity: String, kind: DeviceKind, source: EnergySource, glow: Glow?, fine: FineTarget?, from: Int }

    nonisolated private static func fetch(_ j: Job, _ backend: any HABackend, _ now: Date) async throws -> [Int: Double] {
        let start = Date(timeIntervalSince1970: Double(j.from) * 3600)
        switch j.source {
        case .unknown: return [:]
        case .estimate(let p):
            let r = try await backend.send("history/history_during_period", [
                "start_time": .string(Dates.iso(start)), "entity_ids": JSON([j.entity] + (j.fine.map { [$0.number] } ?? [])),
                "significant_changes_only": false, "minimal_response": false, "no_attributes": false])
            var rows = r[j.entity].array
            if let f = j.fine { rows = follow(rows, r[f.number].array, f) }
            return integrate(rows, j.kind, p, glow: j.glow, from: start, to: now)
        case .energyMeter(let id), .powerMeter(let id):
            let power = if case .powerMeter = j.source { true } else { false }
            let r = try await backend.send("recorder/statistics_during_period", [
                "start_time": .string(Dates.iso(start)), "statistic_ids": [.string(id)], "period": "hour",
                "types": [power ? "mean" : "change"], "units": power ? ["power": "W"] : ["energy": "Wh"]])
            return r[id].array.reduce(into: [:]) { out, x in
                if let t = x["start"].double, let v = x[power ? "mean" : "change"].double { out[Int(t / 3_600_000)] = max(0, v) }
            }
        }
    }

    /// En mode manuel, la vitesse d'un purificateur est dans un réglage à part : on la remet à sa place dans l'historique.
    nonisolated static func follow(_ rows: [JSON], _ levels: [JSON], _ f: FineTarget) -> [JSON] {
        func time(_ r: JSON) -> Double { r["lu"].double ?? r["lc"].double ?? 0 }
        let all = (rows.map { (time($0), $0, true) } + levels.map { (time($0), $0, false) }).sorted { $0.0 < $1.0 }
        var state: JSON?, level: Double?, out: [JSON] = []
        for (t, r, main) in all {
            if main { state = r } else { level = r["s"].double ?? level }
            guard var o = state?.object else { continue }
            o["lu"] = JSON(t)
            if let level, o["a"]?["preset_mode"].string == f.preset {
                var a = o["a"]?.object ?? [:]
                a["percentage"] = JSON((level - f.low) / max(1, f.high - f.low) * 100)
                o["a"] = .object(a)
            }
            out.append(.object(o))
        }
        return out
    }

    /// Additionne la puissance de chaque état entre deux changements, heure par heure.
    nonisolated static func integrate(_ rows: [JSON], _ kind: DeviceKind, _ p: PowerProfile, glow: Glow? = nil, from: Date, to: Date) -> [Int: Double] {
        var out: [Int: Double] = [:]
        for (i, r) in rows.enumerated() {
            guard let lu = r["lu"].double ?? r["lc"].double else { continue }
            let next = i + 1 < rows.count ? (rows[i + 1]["lu"].double ?? rows[i + 1]["lc"].double ?? lu) : to.timeIntervalSince1970
            var t = max(lu, from.timeIntervalSince1970)
            let end = min(next, to.timeIntervalSince1970)
            guard end > t else { continue }
            let a = r["a"].object, w = p.watts(kind, state: r["s"].text, kind == .light ? glow?.fill(a) ?? a : a)
            while t < end {
                let h = Int(t / 3600), stop = min(end, Double(h + 1) * 3600)
                out[h, default: 0] += w * (stop - t) / 3600
                t = stop
            }
        }
        return out
    }

    struct Bar: Identifiable, Equatable { var id: String { "\(date.timeIntervalSince1970)|\(device)" }; let date: Date; let device: String; let wh: Double; let cost: Double }
    struct Total: Equatable { var wh = 0.0, cost = 0.0 }

    func bars(_ devices: [Device], in range: DateInterval, by unit: Calendar.Component) -> [Bar] {
        let cal = Calendar.current
        // Le calendrier est lent : on ne l'interroge qu'une fois par barre, pour tous les appareils à la fois.
        var slots: [(hour: Int, start: Date, price: Double)] = []
        var current: DateInterval?
        for k in span(range) {
            let t = Date(timeIntervalSince1970: Double(k) * 3600)
            if current.map({ t >= $0.end }) ?? true { current = cal.dateInterval(of: unit, for: t) }
            if let c = current { slots.append((k, c.start, tariff.price(at: t, cal))) }
        }
        var out: [Bar] = []
        for d in devices {
            guard let h = hours[d.id] else { continue }
            var sum: [Date: Total] = [:]
            for s in slots {
                guard let wh = h[s.hour] else { continue }
                sum[s.start, default: Total()].wh += wh
                sum[s.start, default: Total()].cost += wh / 1000 * s.price
            }
            out += sum.map { Bar(date: $0.key, device: d.name, wh: $0.value.wh, cost: $0.value.cost) }
        }
        return out.sorted { ($0.date, $0.device) < ($1.date, $1.device) }
    }

    /// Les heures connues qui commencent dans la période.
    private func span(_ range: DateInterval) -> Range<Int> {
        let first = Int((range.start.timeIntervalSince1970 / 3600).rounded(.up)), end = Int((range.end.timeIntervalSince1970 / 3600).rounded(.up))
        let from = max(first, since.map(Self.hour) ?? first), to = min(end, Self.hour(Date()) + 1)
        return from..<max(from, to)
    }

    func totals(_ devices: [Device], in range: DateInterval) -> [String: Total] {
        let cal = Calendar.current, slots = span(range).map { ($0, tariff.price(at: Date(timeIntervalSince1970: Double($0) * 3600), cal)) }
        return devices.reduce(into: [:]) { out, d in
            guard let h = hours[d.id] else { return }
            out[d.id] = slots.reduce(into: Total()) { t, s in if let wh = h[s.0] { t.wh += wh; t.cost += wh / 1000 * s.1 } }
        }
    }
    func total(_ d: Device, in range: DateInterval) -> Total { totals([d], in: range)[d.id] ?? Total() }

    /// Première heure connue, tous appareils confondus.
    private(set) var since: Date?
    private static func first(_ h: [String: [Int: Double]]) -> Date? { h.values.compactMap { $0.keys.min() }.min().map { Date(timeIntervalSince1970: Double($0) * 3600) } }
}
