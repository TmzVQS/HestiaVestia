import SwiftUI

/// Un cadre ou un trait que l'on place sur la carte, en points de l'image.
struct MapDraft: Equatable {
    enum Shape { case frame, line }
    var shape: Shape
    var a: CGPoint
    var b: CGPoint
    var rect: CGRect { CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }
}

/// Les endroits où le robot ne va pas, dans son repère en millimètres.
struct RobotZones: Equatable {
    enum Kind: String, CaseIterable { case noGo, noMop, wall }
    struct Zone: Identifiable, Equatable {
        let kind: Kind; let box: [Int]; var angle: Int?
        var id: String { "\(kind.rawValue)\(box)\(angle ?? 0)" }
    }
    var list: [Zone] = []

    init(_ list: [Zone] = []) { self.list = list }
    @MainActor init(_ e: Entity) {
        func n(_ j: JSON, _ k: String) -> Int? { j[k].double.map { Int($0.rounded()) } }
        func areas(_ key: String, _ kind: Kind) -> [Zone] {
            e[key].array.compactMap { j in
                // Deux coins opposés suffisent ; l'angle, quand il existe, s'applique à ce cadre.
                guard let x0 = n(j, "x0"), let y0 = n(j, "y0"), let x2 = n(j, "x2"), let y2 = n(j, "y2") else { return nil }
                return Zone(kind: kind, box: [x0, y0, x2, y2], angle: n(j, "angle"))
            }
        }
        list = areas("no_go_areas", .noGo) + areas("no_mopping_areas", .noMop) + e["virtual_walls"].array.compactMap { j in
            guard let x0 = n(j, "x0"), let y0 = n(j, "y0"), let x1 = n(j, "x1"), let y1 = n(j, "y1") else { return nil }
            return Zone(kind: .wall, box: [x0, y0, x1, y1])
        }
    }
    /// Le robot remplace toute sa liste d'un coup : on lui renvoie donc aussi ce qu'il avait déjà.
    var payload: [String: JSON] {
        func rows(_ k: Kind) -> JSON {
            let l = list.filter { $0.kind == k }, turned = l.contains { $0.angle != nil }
            return .array(l.map { z in JSON.array((z.box + (turned ? [z.angle ?? 0] : [])).map { JSON($0) }) })
        }
        return ["walls": rows(.wall), "zones": rows(.noGo), "no_mops": rows(.noMop)]
    }
}

extension VacuumMap {
    /// Du point touché sur l'image aux millimètres du robot.
    func mm(_ p: CGPoint) -> (Int, Int) {
        let q = p.applying(transform.inverted())
        return (Int(q.x.rounded()), Int(q.y.rounded()))
    }
    func box(_ d: MapDraft) -> [Int] {
        let a = mm(d.a), b = mm(d.b)
        // Un cadre va toujours du coin le plus bas au plus haut, même si la carte est tournée.
        return d.shape == .line ? [a.0, a.1, b.0, b.1] : [min(a.0, b.0), min(a.1, b.1), max(a.0, b.0), max(a.1, b.1)]
    }
    func draft(_ z: RobotZones.Zone) -> MapDraft {
        func p(_ i: Int) -> CGPoint { CGPoint(x: z.box[i], y: z.box[i + 1]).applying(transform) }
        return MapDraft(shape: z.kind == .wall ? .line : .frame, a: p(0), b: p(2))
    }
    /// Un cadre ou un trait de départ, au milieu de la pièce choisie ou de la maison.
    func start(_ shape: MapDraft.Shape, in id: Int? = nil) -> MapDraft {
        let r = rooms.first { $0.id == id }?.rect ?? rooms.map(\.rect).reduce(CGRect.null) { $0.union($1) }
        guard !r.isNull else { return MapDraft(shape: shape, a: .zero, b: CGPoint(x: 60, y: 60)) }
        if shape == .line {
            // Le trait traverse la pièce dans sa petite largeur : c'est là qu'on la coupe le plus souvent.
            return r.width > r.height ? MapDraft(shape: .line, a: CGPoint(x: r.midX, y: r.minY - 4), b: CGPoint(x: r.midX, y: r.maxY + 4))
                : MapDraft(shape: .line, a: CGPoint(x: r.minX - 4, y: r.midY), b: CGPoint(x: r.maxX + 4, y: r.midY))
        }
        let c = id == nil ? (rooms.max { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }?.center ?? CGPoint(x: r.midX, y: r.midY)) : CGPoint(x: r.midX, y: r.midY)
        let s = min(r.width, r.height) * 0.16
        return MapDraft(shape: .frame, a: CGPoint(x: c.x - s, y: c.y - s), b: CGPoint(x: c.x + s, y: c.y + s))
    }
}

extension Device {
    /// Le réglage d'une pièce du robot : passages, aspiration, eau…
    func room(_ id: Int, _ key: String) -> Entity? {
        entities.first { $0.registry.translationKey == key && Catalog.robotRoom($0.id) == id }
    }
    /// Vrai quand chaque pièce garde ses propres réglages. Le robot les suit alors toujours, quel que soit l'endroit d'où on le lance.
    var roomsHaveSettings: Bool { dreame("customized_cleaning")?.isOn == true }
    /// En route, même en pause : le robot refuse alors les changements de réglages et de carte.
    var isBusy: Bool { primary["started"].bool ?? ["cleaning", "paused", "returning"].contains(primary.state) }

    /// Sauvegardes de la carte choisie, de la plus récente à la plus ancienne, avec le numéro que le robot attend.
    var mapCopies: [(index: Int, date: String)] {
        let id = dreame("selected_map")?["map_id"].int
        let l = entities.first { $0.domain == "camera" && !$0["recovery_map_list"].array.isEmpty && (id == nil || $0["map_id"].int == id) }?["recovery_map_list"].array ?? []
        return l.enumerated().compactMap { i, j in j["date"].string.map { (l.count - i, $0) } }
    }
    struct PastCleaning: Identifiable { let date: Date; let minutes: String; let area: String; let done: Bool; var id: Date { date } }
    var pastCleanings: [PastCleaning] {
        (dreame("cleaning_history")?.attributes ?? [:]).values.compactMap { j in
            guard let t = j["timestamp"].double else { return nil }
            return PastCleaning(date: Date(timeIntervalSince1970: t), minutes: j["cleaning_time"].string ?? "", area: j["cleaned_area"].string ?? "", done: j["completed"].bool ?? true)
        }.sorted { $0.date > $1.date }
    }
}

extension Home {
    func canRobot(_ service: String) -> Bool { robotServices.contains("vacuum_" + service) }

    /// Une commande de l'extension du robot. L'erreur éventuelle est dite en français par l'extension.
    func robot(_ d: Device, _ service: String, _ data: [String: JSON] = [:]) async throws {
        try await backend.callService("dreame_vacuum", "vacuum_" + service, data, entities: [d.primary.id])
    }

    /// `passes` ne sert que si les pièces n'ont pas leurs propres réglages.
    func cleanRooms(_ d: Device, _ rooms: [Int], passes: Int = 1) {
        guard let s = cleanService?.split(separator: "."), s.count == 2 else { return set(d.primary, on: true) }
        var data: [String: JSON] = ["segments": .array(rooms.map { JSON($0) })]
        let known = d.map.flatMap { VacuumMap($0) }?.rooms ?? []
        let mine = rooms.compactMap { id in known.first { $0.id == id } }
        if d.roomsHaveSettings {
            if mine.count == rooms.count, mine.allSatisfy({ $0.passes != nil }) { data["repeats"] = .array(mine.map { JSON($0.passes!) }) }
            if mine.count == rooms.count, mine.allSatisfy({ $0.suction != nil }) { data["suction_level"] = .array(mine.map { JSON($0.suction!) }) }
            if mine.count == rooms.count, mine.allSatisfy({ $0.water != nil }) { data["water_volume"] = .array(mine.map { JSON($0.water!) }) }
        } else if passes > 1 { data["repeats"] = JSON(passes) }
        call(d.primary, String(s[1]), data, expect: "cleaning", domain: String(s[0]))
    }

    func cleanZone(_ d: Device, _ box: [Int], passes: Int) {
        call(d.primary, "vacuum_clean_zone", ["zone": .array([.array(box.map { JSON($0) })]), "repeats": JSON(passes)], expect: "cleaning", domain: "dreame_vacuum")
    }

    /// Le même réglage pour toutes les pièces choisies.
    func setRooms(_ d: Device, _ rooms: Set<Int>, _ key: String, _ option: String) {
        let list = rooms.sorted().compactMap { d.room($0, key) }.filter { $0.isAvailable && $0.state != option }
        list.forEach { $0.expect(option) }
        // L'une après l'autre : le robot enregistre toute sa table à chaque changement.
        Task {
            for (i, e) in list.enumerated() {
                do { try await backend.callService("select", "select_option", ["option": .string(option)], entities: [e.id]); e.confirm() } catch { list[i...].forEach { $0.rollback() }; show(error); return }
            }
        }
    }
}
