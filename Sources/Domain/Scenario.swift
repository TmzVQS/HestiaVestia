import Foundation

/// Un moment de la journée : heure fixe, ou lever/coucher du soleil avec un décalage en minutes.
enum TimePoint: Codable, Hashable, Sendable {
    case clock(Int), sunrise(Int), sunset(Int)

    /// Position approximative dans la journée, pour savoir si une plage passe minuit.
    var approx: Int {
        switch self {
        case .clock(let m): m
        case .sunrise(let o): 7 * 60 + o
        case .sunset(let o): 19 * 60 + o
        }
    }
    static func hhmm(_ m: Int) -> String { String(format: "%02d:%02d", m / 60 % 24, m % 60) }
    var text: String {
        func offset(_ o: Int, _ n: String) -> String { o == 0 ? n : "\(abs(o)) min \(o < 0 ? "avant" : "après") \(n)" }
        return switch self {
        case .clock(let m): Self.hhmm(m)
        case .sunrise(let o): offset(o, "le lever du soleil")
        case .sunset(let o): offset(o, "le coucher du soleil")
        }
    }
    private static func offset(_ o: Int) -> JSON { .string(String(format: "%@%02d:%02d:00", o < 0 ? "-" : "+", abs(o) / 60, abs(o) % 60)) }

    func trigger(_ id: String) -> JSON {
        switch self {
        case .clock(let m): ["trigger": "time", "at": .string(Self.hhmm(m) + ":00"), "id": .string(id)]
        case .sunrise(let o): ["trigger": "sun", "event": "sunrise", "offset": Self.offset(o), "id": .string(id)]
        case .sunset(let o): ["trigger": "sun", "event": "sunset", "offset": Self.offset(o), "id": .string(id)]
        }
    }
    func condition(after: Bool) -> JSON {
        let k = after ? "after" : "before"
        return switch self {
        case .clock(let m): .object(["condition": "time", k: .string(Self.hhmm(m) + ":00")])
        case .sunrise(let o): .object(["condition": "sun", k: "sunrise", k + "_offset": Self.offset(o)])
        case .sunset(let o): .object(["condition": "sun", k: "sunset", k + "_offset": Self.offset(o)])
        }
    }
}

/// Quelque chose qui est vrai ou faux à un instant donné.
enum Criterion: Codable, Hashable, Sendable {
    /// `person` nil : n'importe qui de la maison.
    case inZone(person: String?, zone: String)
    case nobodyHome
    case window(from: TimePoint, to: TimePoint, days: Set<Int>)
    case occupied(sensor: String, grace: Int)
    case isOn(entity: String, on: Bool)
    case level(entity: String, above: Bool, value: Double, minutes: Int)

    static let everyDay: Set<Int> = Set(1...7)
    private static let dayKeys = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    static let dayNames = ["lun", "mar", "mer", "jeu", "ven", "sam", "dim"]

    var condition: JSON {
        switch self {
        case .inZone(let p?, let z): return ["condition": "zone", "entity_id": .string(p), "zone": .string(z)]
        case .inZone(nil, let z): return ["condition": "numeric_state", "entity_id": .string(z), "above": 0]
        case .nobodyHome: return ["condition": "numeric_state", "entity_id": "zone.home", "below": 1]
        case .occupied(let s, _): return ["condition": "state", "entity_id": .string(s), "state": "on"]
        case .isOn(let e, let on): return ["condition": "state", "entity_id": .string(e), "state": .string(on ? "on" : "off")]
        case .level(let e, let above, let v, _): return .object(["condition": "numeric_state", "entity_id": .string(e), above ? "above" : "below": JSON(v)])
        case .window(let a, let b, let days):
            func on(_ d: Set<Int>) -> [JSON] {
                d.count == 7 ? [] : [["condition": "time", "weekday": .array(d.sorted().map { .string(Self.dayKeys[$0 - 1]) })]]
            }
            let start = a.condition(after: true), end = b.condition(after: false)
            if a.approx < b.approx { return ["condition": "and", "conditions": .array([start, end] + on(days))] }
            // La plage passe minuit : après minuit, c'est encore la soirée de la veille.
            let next = Set(days.map { $0 % 7 + 1 })
            return ["condition": "or", "conditions": [
                ["condition": "and", "conditions": .array([start] + on(days))],
                ["condition": "and", "conditions": .array([end] + on(next))]]]
        }
    }

    func trigger(begins: Bool, id: String) -> JSON {
        func hold(_ m: Int, _ t: [String: JSON]) -> JSON {
            var t = t
            t["id"] = .string(id)
            if m > 0 { t["for"] = ["minutes": JSON(m)] }
            return .object(t)
        }
        switch self {
        case .inZone(let p?, let z): return hold(0, ["trigger": "zone", "entity_id": .string(p), "zone": .string(z), "event": .string(begins ? "enter" : "leave")])
        case .inZone(nil, let z): return hold(0, ["trigger": "numeric_state", "entity_id": .string(z), begins ? "above" : "below": begins ? 0 : 1])
        case .nobodyHome: return hold(0, ["trigger": "numeric_state", "entity_id": "zone.home", begins ? "below" : "above": begins ? 1 : 0])
        case .window(let a, let b, _): return (begins ? a : b).trigger(id)
        case .occupied(let s, let g): return hold(begins ? 0 : g, ["trigger": "state", "entity_id": .string(s), "to": .string(begins ? "on" : "off")])
        case .isOn(let e, let on): return hold(0, ["trigger": "state", "entity_id": .string(e), "to": .string(on == begins ? "on" : "off")])
        case .level(let e, let above, let v, let m): return hold(m, ["trigger": "numeric_state", "entity_id": .string(e), above == begins ? "above" : "below": JSON(v)])
        }
    }

    var entities: [String] {
        switch self {
        case .inZone(let p, let z): [p, z].compactMap { $0 }
        case .nobodyHome: ["zone.home"]
        case .window: []
        case .occupied(let e, _), .isOn(let e, _), .level(let e, _, _, _): [e]
        }
    }
    var needsLocation: Bool { switch self { case .inZone, .nobodyHome: true; default: false } }

    static func days(_ d: Set<Int>) -> String {
        switch d {
        case everyDay: "tous les jours"
        case [1, 2, 3, 4, 5]: "en semaine"
        case [6, 7]: "le week-end"
        default: d.sorted().map { dayNames[$0 - 1] }.joined(separator: ", ")
        }
    }
}

enum LightColor: Codable, Hashable, Sendable { case white(kelvin: Int), color(hue: Double, sat: Double) }

enum Step: Codable, Hashable, Sendable {
    case power(entities: [String], on: Bool)
    case light(entities: [String], brightness: Int, color: LightColor?)
    case fan(entity: String, speed: Int?, preset: String?)
    case clean(entity: String, rooms: [Int])
    case ambiance(String)
    case wait(minutes: Int)
    case message(String)

    var entities: [String] {
        switch self {
        case .power(let e, _), .light(let e, _, _): e
        case .fan(let e, _, _), .clean(let e, _): [e]
        case .ambiance(let s): [s]
        case .wait, .message: []
        }
    }
    var isEmpty: Bool {
        switch self {
        case .power(let e, _), .light(let e, _, _): e.isEmpty
        case .message(let t): t.trimmingCharacters(in: .whitespaces).isEmpty
        default: false
        }
    }
    /// Ce qu'il faut faire pour annuler cette action.
    var inverse: Step? {
        switch self {
        case .power(let e, let on): .power(entities: e, on: !on)
        case .light(let e, _, _): .power(entities: e, on: false)
        case .fan(let e, _, _), .clean(let e, _): .power(entities: [e], on: false)
        case .ambiance, .wait, .message: nil
        }
    }

    private static func call(_ action: String, _ target: [String], _ data: [String: JSON] = [:]) -> JSON {
        var o: [String: JSON] = ["action": .string(action)]
        if !target.isEmpty { o["target"] = ["entity_id": JSON(target)] }
        if !data.isEmpty { o["data"] = .object(data) }
        // Un appareil débranché ne doit pas empêcher la suite.
        o["continue_on_error"] = true
        return .object(o)
    }

    /// Actions que la version 2 écrit autrement : purificateur en vitesse fine, pièces du robot avec leurs réglages, vannes et tondeuses.
    var changedInVersion2: Bool {
        switch self {
        case .fan(_, let speed, let preset): speed != nil && preset == nil
        case .clean(_, let rooms): !rooms.isEmpty
        case .power(let e, _): e.contains { $0.hasPrefix("valve.") || $0.hasPrefix("lawn_mower.") }
        default: false
        }
    }

    func actions(cleanService: String?, fine: [String: FineTarget] = [:]) -> [JSON] {
        switch self {
        case .power(let list, let on):
            return Dictionary(grouping: list) { String($0.prefix { $0 != "." }) }.sorted { $0.key < $1.key }.map { domain, e in
                switch domain {
                case "vacuum": Self.call(on ? "vacuum.start" : "vacuum.return_to_base", e)
                case "cover": Self.call(on ? "cover.open_cover" : "cover.close_cover", e)
                case "lock": Self.call(on ? "lock.unlock" : "lock.lock", e)
                case "valve": Self.call(on ? "valve.open_valve" : "valve.close_valve", e)
                case "lawn_mower": Self.call(on ? "lawn_mower.start_mowing" : "lawn_mower.dock", e)
                default: Self.call("\(domain).turn_\(on ? "on" : "off")", e)
                }
            }
        case .light(let e, let b, let c):
            var d: [String: JSON] = ["brightness_pct": JSON(b), "transition": 1]
            switch c {
            case .white(let k): d["color_temp_kelvin"] = JSON(k)
            case .color(let h, let s): d["hs_color"] = [JSON(h), JSON(s)]
            case nil: break
            }
            return [Self.call("light.turn_on", e, d)]
        case .fan(let e, let speed?, nil) where fine[e] != nil:
            // Un pourcentage ferait passer le purificateur dans son mode à trois vitesses.
            let f = fine[e]!
            return [Self.call("number.set_value", [f.number], ["value": JSON(f.level(speed))]), Self.call("fan.turn_on", [e], ["preset_mode": .string(f.preset)])]
        case .fan(let e, let speed, let preset):
            var d: [String: JSON] = [:]
            if let preset { d["preset_mode"] = .string(preset) } else if let speed { d["percentage"] = JSON(speed) }
            return [Self.call("fan.turn_on", [e], d)]
        case .clean(let e, let rooms):
            if rooms.isEmpty || cleanService == nil { return [Self.call("vacuum.start", [e])] }
            // Des listes vides : l'extension prend alors les réglages propres à chaque pièce, tels qu'ils sont le jour du ménage.
            return [Self.call(cleanService!, [e], ["segments": .array(rooms.map { JSON($0) }), "repeats": [], "suction_level": [], "water_volume": []])]
        case .ambiance(let s): return [Self.call("scene.turn_on", [s], ["transition": 1])]
        case .wait(let m): return [["delay": ["minutes": JSON(m)]]]
        case .message(let t): return [Self.call("persistent_notification.create", [], ["title": "HestiaVestia", "message": .string(t)])]
        }
    }
}

/// Un scénario HestiaVestia. Il est enregistré comme automatisation dans Home Assistant : il tourne même si l'app est fermée.
struct Scenario: Identifiable, Codable, Hashable, Sendable {
    /// `always` : les appareils suivent les conditions (allumés tant qu'elles sont vraies, éteints sinon).
    /// `moment` : un événement lance les actions une fois.
    enum Mode: String, Codable, Sendable { case always, moment }
    static let prefix = "logis_"

    var id = Scenario.prefix + UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    var name = ""
    var icon = "wand.and.stars"
    var mode = Mode.always
    /// En mode `moment` : ce qui déclenche. Le reste (`criteria`) limite quand c'est permis.
    var triggers: [Criterion] = []
    var criteria: [Criterion] = []
    var steps: [Step] = []
    var undoAtEnd = true
    /// En mode `moment` : annuler après N minutes (0 = jamais).
    var undoAfter = 0

    init() {}
    init(name: String, icon: String, mode: Mode, triggers: [Criterion] = [], criteria: [Criterion] = [], steps: [Step] = [], undoAtEnd: Bool = true, undoAfter: Int = 0) {
        self.name = name; self.icon = icon; self.mode = mode; self.triggers = triggers
        self.criteria = criteria; self.steps = steps; self.undoAtEnd = undoAtEnd; self.undoAfter = undoAfter
    }

    private static let key = "logis_scenario"
    static let versionKey = "logis_version", version = 2

    init?(automation j: JSON) {
        guard let text = j["variables"][Self.key].string, let d = Data(base64Encoded: text),
              var s = try? JSONDecoder().decode(Scenario.self, from: d) else { return nil }
        s.id = j["id"].string ?? s.id
        s.name = j["alias"].string ?? s.name
        self = s
    }

    var usedEntities: [String] { (triggers + criteria).flatMap(\.entities) + steps.flatMap(\.entities) }
    var needsLocation: Bool { (triggers + criteria).contains(where: \.needsLocation) }
    var needsLeaving: Bool {
        needsLocation && (mode == .always || triggers.contains { if case .nobodyHome = $0 { true } else { false } })
    }

    var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Donne un nom au scénario." }
        if mode == .always && criteria.isEmpty { return "Ajoute au moins une condition." }
        if mode == .moment && triggers.isEmpty { return "Choisis ce qui lance le scénario." }
        if steps.allSatisfy({ if case .wait = $0 { true } else { $0.isEmpty } }) { return "Ajoute au moins une action." }
        if steps.contains(where: \.isEmpty) { return "Une action est incomplète." }
        for case .window(let a, let b, let d) in triggers + criteria {
            if d.isEmpty { return "Choisis au moins un jour." }
            if mode == .always && a == b { return "Le début et la fin de la plage horaire sont identiques." }
        }
        return nil
    }

    func automationJSON(cleanService: String?, fine: [String: FineTarget] = [:], summary: String) throws -> JSON {
        let start = steps.flatMap { $0.actions(cleanService: cleanService, fine: fine) }
        let reverse = steps.reversed().compactMap(\.inverse).flatMap { $0.actions(cleanService: cleanService, fine: fine) }
        var trig: [JSON], cond: [JSON] = [], act: [JSON]
        switch mode {
        case .always:
            trig = criteria.map { $0.trigger(begins: true, id: "debut") }
            let all: [JSON] = criteria.map(\.condition)
            var options: [JSON] = [["conditions": .array([["condition": "trigger", "id": "debut"]] + all), "sequence": .array(start)]]
            if undoAtEnd && !reverse.isEmpty {
                trig += criteria.map { $0.trigger(begins: false, id: "fin") }
                options.append(["conditions": [["condition": "trigger", "id": "fin"], ["condition": "not", "conditions": [["condition": "and", "conditions": .array(all)]]]],
                                "sequence": .array(reverse)])
            }
            act = [["choose": .array(options)]]
        case .moment:
            trig = triggers.map { $0.trigger(begins: true, id: "debut") }
            // Les jours choisis pour un horaire de départ valent aussi comme condition, mais seulement pour cet horaire.
            let limited: [JSON] = triggers.enumerated().compactMap { i, t in
                guard case .window(_, _, let days) = t, days.count < 7 else { return nil }
                trig[i] = Self.with(trig[i], "id", .string("jour\(i)"))
                let keys = days.sorted().map { JSON.string(["mon", "tue", "wed", "thu", "fri", "sat", "sun"][$0 - 1]) }
                return ["condition": "or", "conditions": [
                    ["condition": "not", "conditions": [["condition": "trigger", "id": .string("jour\(i)")]]],
                    ["condition": "time", "weekday": .array(keys)]]]
            }
            cond = limited + criteria.map(\.condition)
            act = start
            if undoAfter > 0 && !reverse.isEmpty { act += [["delay": ["minutes": JSON(undoAfter)]]] + reverse }
        }
        return ["alias": .string(name), "description": .string(summary + " (créé avec HestiaVestia)"), "mode": "restart",
                "triggers": .array(trig), "conditions": .array(cond), "actions": .array(act),
                "variables": ["logis_scenario": .string(try JSONEncoder().encode(self).base64EncodedString()), Self.versionKey: JSON(Self.version)]]
    }

    private static func with(_ j: JSON, _ k: String, _ v: JSON) -> JSON { var o = j.object; o[k] = v; return .object(o) }

    @MainActor func automation(home: Home) throws -> JSON {
        try automationJSON(cleanService: home.cleanService, fine: home.fineTargets, summary: summary(home))
    }
}

// MARK: Phrases

extension Scenario {
    @MainActor func summary(_ h: Home) -> String {
        let what = steps.map { $0.text(h) }.joined(separator: ", puis ")
        switch mode {
        case .always:
            let c = criteria.map { $0.text(h) }.joined(separator: " et ")
            return Self.sentence("Tant que \(c) : \(what)")
        case .moment:
            let t = triggers.map { $0.eventText(h) }.joined(separator: " ou ")
            let c = criteria.isEmpty ? "" : (", si " + criteria.map { $0.text(h) }.joined(separator: " et ")).replacingOccurrences(of: ", si il ", with: ", s'il ")
            return Self.sentence("\(t)\(c) : \(what)")
        }
    }
    private static func sentence(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
}

extension Criterion {
    @MainActor private func name(_ id: String?, _ h: Home) -> String {
        guard let id else { return "quelqu'un" }
        guard let e = h.entity(id) else { return "appareil supprimé" }
        return h.device(owning: id).map { $0.primary.id == id ? $0.name : e.friendlyName } ?? e.friendlyName
    }
    @MainActor private func place(_ z: String, _ h: Home) -> String { z == "zone.home" ? "à la maison" : "dans « \(name(z, h)) »" }
    private func number(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "fr_FR"))) }

    @MainActor func text(_ h: Home) -> String {
        switch self {
        case .inZone(let p, let z): return "\(name(p, h)) est \(place(z, h))"
        case .nobodyHome: return "la maison est vide"
        case .window(let a, let b, let d): return "il est entre \(a.text) et \(b.text)" + (d.count == 7 ? "" : " (\(Self.days(d)))")
        case .occupied(let s, _): return "« \(name(s, h)) » détecte quelqu'un"
        case .isOn(let e, let on): return "\(name(e, h)) est \(on ? "allumé" : "éteint")"
        case .level(let e, let above, let v, _): return "\(name(e, h)) est \(above ? "au-dessus" : "en dessous") de \(number(v)) \(h.entity(e)?.unit ?? "")".trimmingCharacters(in: .whitespaces)
        }
    }
    @MainActor func eventText(_ h: Home) -> String {
        switch self {
        case .inZone(let p, let z): return "quand \(name(p, h)) arrive \(place(z, h))"
        case .nobodyHome: return "quand la maison se vide"
        case .window(let a, _, let d):
            if case .clock = a { return "à \(a.text) \(Self.days(d))" }
            let t = a.text
            return (t.hasPrefix("le ") ? "au " + t.dropFirst(3) : t) + " " + Self.days(d)
        case .occupied(let s, _): return "quand « \(name(s, h)) » détecte quelqu'un"
        case .isOn(let e, let on): return "quand \(name(e, h)) \(on ? "s'allume" : "s'éteint")"
        case .level(let e, let above, let v, _): return "quand \(name(e, h)) passe \(above ? "au-dessus" : "en dessous") de \(number(v)) \(h.entity(e)?.unit ?? "")".trimmingCharacters(in: .whitespaces)
        }
    }
}

extension Step {
    @MainActor func text(_ h: Home) -> String {
        func names(_ l: [String]) -> String {
            l.isEmpty ? "…" : l.map { id in h.device(owning: id)?.name ?? h.entity(id)?.friendlyName ?? "appareil supprimé" }.formatted(.list(type: .and).locale(Locale(identifier: "fr_FR")))
        }
        switch self {
        case .power(let e, let on): return "\(on ? "allumer" : "éteindre") \(names(e))"
        case .light(let e, let b, _): return "allumer \(names(e)) à \(b) %"
        case .fan(let e, let s, let p): return "régler \(names([e])) sur \(p.map { Labels.preset($0) } ?? "\(s ?? 100) %")"
        case .clean(let e, let r): return r.isEmpty ? "lancer \(names([e]))" : "nettoyer \(r.count) pièce\(r.count > 1 ? "s" : "") avec \(names([e]))"
        case .ambiance(let s): return "activer « \(h.entity(s)?.friendlyName ?? "ambiance supprimée") »"
        case .wait(let m): return "attendre \(m) min"
        case .message(let t): return "afficher « \(t) »"
        }
    }
}

extension Home {
    /// Service de nettoyage par pièce, s'il y en a un.
    var cleanService: String? { hasCleanService ? "dreame_vacuum.vacuum_clean_segment" : nil }
}
