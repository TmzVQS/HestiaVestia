import SwiftUI

/// Plan de la maison tiré de la carte du robot (format de l'intégration Dreame Vacuum).
struct VacuumMap: Equatable {
    struct Room: Identifiable, Equatable { let id: Int; let name: String; let rect: CGRect; let center: CGPoint }
    let rooms: [Room]
    let robot: CGPoint?
    let base: CGPoint?

    /// Convertit les millimètres du robot en pixels de l'image, avec trois points connus des deux côtés.
    static func transform(_ pts: [JSON]) -> CGAffineTransform? {
        guard pts.count >= 3 else { return nil }
        func p(_ i: Int, _ k: String) -> (Double, Double)? {
            guard let x = pts[i][k]["x"].double, let y = pts[i][k]["y"].double else { return nil }
            return (x, y)
        }
        guard let a = p(0, "vacuum"), let b = p(1, "vacuum"), let c = p(2, "vacuum"),
              let u = p(0, "map"), let v = p(1, "map"), let w = p(2, "map") else { return nil }
        let src = CGAffineTransform(a: b.0 - a.0, b: b.1 - a.1, c: c.0 - a.0, d: c.1 - a.1, tx: a.0, ty: a.1)
        guard abs(src.a * src.d - src.b * src.c) > 1e-9 else { return nil }
        let dst = CGAffineTransform(a: v.0 - u.0, b: v.1 - u.1, c: w.0 - u.0, d: w.1 - u.1, tx: u.0, ty: u.1)
        return src.inverted().concatenating(dst)
    }

    @MainActor init?(_ e: Entity) {
        guard let t = Self.transform(e["calibration_points"].array) else { return nil }
        func pt(_ j: JSON) -> CGPoint? {
            guard let x = j["x"].double, let y = j["y"].double else { return nil }
            return CGPoint(x: x, y: y).applying(t)
        }
        rooms = e["rooms"].object.compactMap { k, r in
            guard let id = r["room_id"].int ?? Int(k), let x0 = r["x0"].double, let y0 = r["y0"].double, let x1 = r["x1"].double, let y1 = r["y1"].double else { return nil }
            let rect = CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0)).applying(t)
            return Room(id: id, name: Labels.room(r["custom_name"].string ?? r["name"].string ?? "Pièce \(id)"), rect: rect, center: pt(r) ?? CGPoint(x: rect.midX, y: rect.midY))
        }.sorted { $0.id < $1.id }
        robot = pt(e["vacuum_position"])
        base = pt(e["charger_position"])
    }

    func room(at p: CGPoint) -> Room? {
        rooms.filter { $0.rect.contains(p) }.min { hypot($0.center.x - p.x, $0.center.y - p.y) < hypot($1.center.x - p.x, $1.center.y - p.y) }
    }
}

extension Home {
    func uses(_ platform: String) -> Bool { entities.values.contains { $0.registry.platform == platform } }
    /// Robot Dreame ou Xiaomi connecté sans l'extension qui apporte sa carte.
    var robotWithoutMap: Device? {
        guard isAdmin, !uses("dreame_vacuum"), let v = vacuum, v.map == nil, v.model.hasPrefix("dreame.") else { return nil }
        return v
    }
    var vacuum: Device? { devices.first { $0.kind == .vacuum && $0.map != nil } ?? devices.first { $0.kind == .vacuum } }
    func areaID(for room: VacuumMap.Room) -> String? {
        if let a = prefs.roomAreas[String(room.id)], area(a) != nil { return a }
        return areas.first { $0.name.localizedCaseInsensitiveCompare(room.name) == .orderedSame }?.id
    }
    func cleanRooms(_ d: Device, _ rooms: [Int]) {
        guard let s = cleanService?.split(separator: "."), s.count == 2 else { return set(d.primary, on: true) }
        call(d.primary, String(s[1]), ["segments": .array(rooms.map { JSON($0) })], expect: "cleaning", domain: String(s[0]))
    }
}
