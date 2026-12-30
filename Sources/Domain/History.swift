import Foundation

enum Span: String, CaseIterable, Identifiable, Sendable {
    case day = "24 h", week = "7 j", month = "30 j", year = "1 an"
    var id: String { rawValue }
    var seconds: Double { switch self { case .day: 86_400; case .week: 7 * 86_400; case .month: 30 * 86_400; case .year: 365 * 86_400 } }
    var period: String { switch self { case .day: "5minute"; case .week: "hour"; case .month: "hour"; case .year: "day" } }
    /// Écart au-delà duquel on coupe la courbe : le capteur n'a rien envoyé.
    var gap: Double { switch self { case .day: 1800; case .week, .month: 3 * 3600; case .year: 3 * 86_400 } }
}

struct Point: Identifiable, Equatable, Sendable { var id: Date { date }; let date: Date; let mean: Double; let min: Double; let max: Double; var segment = 0 }

struct SeriesStats: Equatable, Sendable {
    let average: Double, min: Double, max: Double
    init?(_ p: [Point]) {
        guard !p.isEmpty else { return nil }
        average = p.map(\.mean).reduce(0, +) / Double(p.count)
        min = p.map(\.min).min()!; max = p.map(\.max).max()!
    }
}

extension Home {
    /// Courbe d'un capteur : statistiques de Home Assistant, ou historique détaillé pour ceux qui n'en ont pas.
    func series(_ id: String, _ span: Span) async throws -> [Point] {
        let start = Date().addingTimeInterval(-span.seconds)
        let r = try await backend.send("recorder/statistics_during_period", [
            "start_time": .string(Dates.iso(start)), "statistic_ids": [.string(id)], "period": .string(span.period), "types": ["mean", "min", "max"]])
        var pts = r[id].array.compactMap { x -> Point? in
            guard let t = x["start"].double, let m = x["mean"].double else { return nil }
            return Point(date: Date(timeIntervalSince1970: t / 1000), mean: m, min: x["min"].double ?? m, max: x["max"].double ?? m)
        }
        if pts.count < 3 {
            let h = try await backend.send("history/history_during_period", [
                "start_time": .string(Dates.iso(start)), "entity_ids": [.string(id)], "minimal_response": true, "no_attributes": true, "significant_changes_only": false])
            let raw = h[id].array.compactMap { x -> Point? in
                guard let v = x["s"].double, v.isFinite, let t = x["lu"].double ?? x["lc"].double else { return nil }
                return Point(date: max(start, Date(timeIntervalSince1970: t)), mean: v, min: v, max: v)
            }
            if raw.count > pts.count { pts = raw }
            // Un capteur stable n'envoie rien : sa dernière valeur reste valable jusqu'à maintenant.
            if let l = pts.last, entity(id)?.isKnown == true { pts.append(Point(date: Date(), mean: l.mean, min: l.min, max: l.max)) }
            return Self.thin(pts, to: 400)
        }
        var seg = 0
        for i in pts.indices {
            if i > 0, pts[i].date.timeIntervalSince(pts[i - 1].date) > span.gap { seg += 1 }
            pts[i].segment = seg
        }
        return Self.thin(pts, to: 400)
    }

    /// Regroupe les points pour garder un graphique fluide.
    nonisolated static func thin(_ p: [Point], to n: Int) -> [Point] {
        guard p.count > n else { return p }
        let k = Int((Double(p.count) / Double(n)).rounded(.up))
        return stride(from: 0, to: p.count, by: k).flatMap { i -> [Point] in
            Dictionary(grouping: p[i..<min(i + k, p.count)], by: \.segment).sorted { $0.key < $1.key }.map { s, g in
                Point(date: g[g.count / 2].date, mean: g.map(\.mean).reduce(0, +) / Double(g.count), min: g.map(\.min).min()!, max: g.map(\.max).max()!, segment: s)
            }
        }
    }
}
