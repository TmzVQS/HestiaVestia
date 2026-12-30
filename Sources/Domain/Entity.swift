import Foundation

/// Une entité Home Assistant. Chaque instance est observée seule : seule la tuile concernée se redessine.
@MainActor @Observable
final class Entity: Identifiable {
    nonisolated let id: String
    nonisolated let domain: String
    private(set) var state: String
    private(set) var attributes: [String: JSON]
    private(set) var changed: Date
    var registry = RegistryEntry()
    /// Le dernier état annoncé par le serveur. `state` et `attributes` montrent par-dessus ce qui vient d'être demandé.
    @ObservationIgnored private var real: (state: String, attributes: [String: JSON])
    @ObservationIgnored private var wanted: [String: Wish] = [:]
    @ObservationIgnored private var sending = 0
    @ObservationIgnored private var undoTask: Task<Void, Never>?
    /// `before` : la valeur du serveur au moment de la demande. Si elle change ensuite, l'appareil a répondu.
    private struct Wish { let value: JSON, before: JSON }
    private static let stateKey = "\u{0}state"

    init(_ id: String, compressed c: JSON) {
        self.id = id
        domain = String(id.prefix { $0 != "." })
        real = (c["s"].text, c["a"].object)
        state = c["s"].text
        attributes = c["a"].object
        changed = Date(timeIntervalSince1970: c["lc"].double ?? c["lu"].double ?? Date().timeIntervalSince1970)
    }

    func apply(_ change: JSON) {
        let plus = change["+"]
        if let s = plus["s"].string { real.state = s }
        if let lc = plus["lc"].double { changed = Date(timeIntervalSince1970: lc) }
        real.attributes.merge(plus["a"].object) { $1 }
        change["-"]["a"].strings.forEach { real.attributes[$0] = nil }
        show()
    }

    func replace(_ c: JSON) {
        real = (c["s"].text, c["a"].object)
        if let lc = c["lc"].double { changed = Date(timeIntervalSince1970: lc) }
        show()
    }

    /// Affiche tout de suite le résultat attendu ; revient à l'état réel si l'appareil ne confirme pas.
    /// À suivre de `confirm()` quand la commande est passée, ou de `rollback()` si elle a échoué.
    func expect(_ newState: String?, _ attrs: [String: JSON] = [:]) {
        if let newState { wanted[Self.stateKey] = Wish(value: .string(newState), before: .string(real.state)) }
        for (k, v) in attrs { wanted[k] = Wish(value: v, before: real.attributes[k] ?? .null) }
        sending += 1
        undoTask?.cancel()
        undoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.rollback() }
        }
        show()
    }

    /// Le serveur a accepté la commande : à partir de là, ce que l'appareil annonce compte.
    func confirm() { sending = max(0, sending - 1); show() }

    func rollback() {
        undoTask?.cancel()
        wanted = [:]; sending = 0
        show()
    }

    private func show() {
        // Une nouvelle sans rapport (batterie, commande précédente…) n'efface pas ce qui vient d'être demandé.
        wanted = wanted.filter { k, w in
            let now = k == Self.stateKey ? .string(real.state) : real.attributes[k] ?? .null
            return !Self.same(now, w.value) && (sending > 0 || now == w.before)
        }
        if wanted.isEmpty { undoTask?.cancel(); undoTask = nil }
        var a = real.attributes, s = real.state
        // Injoignable : rien de ce qui était attendu n'arrivera.
        if s != "unavailable" { for (k, w) in wanted { if k == Self.stateKey { s = w.value.text } else { a[k] = w.value } } }
        if s != state { state = s }
        if a != attributes { attributes = a }
    }
    /// « 5 » et « 5.0 » sont le même réglage.
    private static func same(_ a: JSON, _ b: JSON) -> Bool {
        if a == b { return true }
        if let x = a.double, let y = b.double { return abs(x - y) < 0.001 }
        return false
    }

    /// Vrai quand la lampe éclaire en blanc. L'extension Xiaomi se trompe de `color_mode` après un redémarrage ; son mode « Day », lui, est exact.
    var isWhite: Bool {
        if registry.platform == "xiaomi_home", let m = self["effect"].string, ["Day", "Color"].contains(m) { return m == "Day" }
        return self["color_mode"].string == "color_temp"
    }

    /// Ce qu'on attend d'une lampe à qui on vient de demander du blanc ou une couleur.
    func look(kelvin: Double? = nil, hs: JSON? = nil) -> [String: JSON] {
        var a: [String: JSON] = [:]
        if let kelvin { a = ["color_temp_kelvin": JSON(kelvin), "color_mode": "color_temp"] } else if let hs { a = ["hs_color": hs, "color_mode": "hs"] }
        if registry.platform == "xiaomi_home" { a["effect"] = kelvin == nil ? "Color" : "Day" }
        return a
    }

    var isAvailable: Bool { state != "unavailable" }
    var isKnown: Bool { isAvailable && state != "unknown" && !state.isEmpty }
    var number: Double? { Double(state).flatMap { $0.isFinite ? $0 : nil } }
    var unit: String { attributes["unit_of_measurement"]?.string ?? "" }
    var deviceClass: String { attributes["device_class"]?.string ?? "" }
    var friendlyName: String { attributes["friendly_name"]?.string ?? id }
    subscript(_ k: String) -> JSON { attributes[k] ?? .null }

    var isOn: Bool {
        guard isKnown else { return false }
        return switch domain {
        case "vacuum": ["cleaning", "returning"].contains(state)
        case "cover", "valve": state != "closed"
        case "lawn_mower": ["mowing", "returning"].contains(state)
        case "alarm_control_panel": state != "disarmed"
        case "lock": state == "unlocked"
        case "climate", "water_heater": state != "off"
        case "media_player": !["off", "standby", "idle"].contains(state)
        default: state == "on"
        }
    }

    static let toggles: Set<String> = ["light", "switch", "fan", "input_boolean", "humidifier", "cover", "climate", "media_player", "siren", "vacuum", "lock", "valve", "lawn_mower"]
    var canToggle: Bool { Self.toggles.contains(domain) }
    /// Ce que l'intégration du robot accepte (`VacuumEntityFeature`). Toutes ne connaissent pas la pause.
    enum RobotAction: Int { case pause = 4, stop = 8, locate = 512 }
    func robotCan(_ a: RobotAction) -> Bool { self["supported_features"].int.map { $0 & a.rawValue != 0 } ?? true }
}

struct RegistryEntry: Equatable, Sendable {
    var deviceID: String?, areaID: String?, category: String?, platform = "", hidden = false, translationKey: String?
}

struct Area: Identifiable, Hashable, Sendable { let id: String; var name: String; var floor: String? }

struct DeviceInfo: Hashable, Sendable { let id: String; var name: String; var maker: String; var model: String; var areaID: String? }

enum DeviceKind: String, Codable, CaseIterable, Sendable {
    case light, purifier, fan, vacuum, outlet, climate, cover, lock, media, camera, sensor, other, mower, valve, alarm, humidifier

    var symbol: String {
        switch self {
        case .light: "lightbulb.fill"
        case .purifier: "air.purifier.fill"
        case .fan: "fan.fill"
        case .vacuum: "robotic.vacuum.fill"
        case .outlet: "powerplug.fill"
        case .climate: "thermometer.medium"
        case .cover: "blinds.vertical.closed"
        case .lock: "lock.fill"
        case .media: "hifispeaker.fill"
        case .camera: "web.camera.fill"
        case .mower: "leaf.fill"
        case .valve: "spigot.fill"
        case .alarm: "shield.fill"
        case .humidifier: "humidifier.fill"
        case .sensor: "sensor.fill"
        case .other: "square.grid.2x2.fill"
        }
    }
    var label: String {
        switch self {
        case .light: "Lumières"
        case .purifier: "Purificateurs"
        case .fan: "Ventilateurs"
        case .vacuum: "Robots"
        case .outlet: "Prises"
        case .climate: "Chauffage"
        case .cover: "Volets"
        case .lock: "Serrures"
        case .media: "Son et image"
        case .camera: "Caméras"
        case .mower: "Tondeuses"
        case .valve: "Arrivées d'eau"
        case .alarm: "Alarmes"
        case .humidifier: "Humidificateurs"
        case .sensor: "Capteurs"
        case .other: "Autres"
        }
    }
}

extension DeviceKind {
    /// Ce que « Tout éteindre » concerne. Fermer un volet, une vanne ou une serrure n'est pas éteindre.
    var canBeSwitchedOff: Bool { ![.vacuum, .mower, .lock, .cover, .valve, .alarm].contains(self) }
}

/// Un appareil physique : ses entités regroupées autour de la commande principale.
@MainActor
struct Device: Identifiable {
    nonisolated let id: String
    let name: String
    let maker: String
    let model: String
    let areaID: String?
    let kind: DeviceKind
    let primary: Entity
    let entities: [Entity]
    /// Vrai si l'appareil existe dans Home Assistant (on peut alors le renommer ou le changer de pièce).
    let isRegistered: Bool

    var others: [Entity] { entities.filter { $0.id != primary.id } }
    var isAvailable: Bool { primary.isAvailable }

    func sensor(_ classes: String..., containing words: [String] = []) -> Entity? {
        let s = entities.filter { $0.domain == "sensor" }
        return s.first { classes.contains($0.deviceClass) } ?? s.first { e in words.contains { e.id.contains($0) } }
    }
    var pm25: Entity? { sensor("pm25", containing: ["pm2_5", "pm25"]) }
    var humidity: Entity? { sensor("humidity") }
    var temperature: Entity? { sensor("temperature") }
    var battery: Entity? { sensor("battery") }
    var map: Entity? {
        entities.filter { $0.domain == "camera" && ($0.id.contains("map") || !$0["calibration_points"].array.isEmpty) }
            .min { ($0.id.count, $0.id) < ($1.id.count, $1.id) }
    }
    /// Pièces d'usure : filtre, brosses, serpillière… en pourcentage restant.
    var consumables: [Entity] {
        entities.filter { e in
            if let x = Catalog.entry(e) { return x.place == .care }
            return e.domain == "sensor" && e.unit == "%" && e.deviceClass != "battery" && e.deviceClass != "humidity" &&
            ["filter", "brush", "mop", "sensor_dirty", "life", "filtre", "brosse"].contains { e.id.contains($0) }
        }
    }

    /// Nom court et français d'une entité.
    func label(_ e: Entity) -> String { Catalog.name(e, label: rawLabel(e)) }
    func place(_ e: Entity) -> Catalog.Place { e.id == fineSpeed?.id ? .hidden : Catalog.place(e, label: rawLabel(e)) } // la vitesse fine est déjà en haut de la fiche
    /// Son nom dans Home Assistant, sans répéter celui de l'appareil.
    func rawLabel(_ e: Entity) -> String {
        let n = e.friendlyName
        guard n.count > name.count, n.lowercased().hasPrefix(name.lowercased()) else { return n }
        let rest = n.dropFirst(name.count).trimmingCharacters(in: CharacterSet(charactersIn: " -:·"))
        return rest.isEmpty ? n : rest.prefix(1).uppercased() + rest.dropFirst()
    }

    static func kind(of e: Entity, among all: [Entity]) -> DeviceKind {
        switch e.domain {
        case "light": .light
        case "humidifier": .humidifier
        case "lawn_mower": .mower
        case "valve": .valve
        case "alarm_control_panel": .alarm
        case "fan":
            all.contains { $0.deviceClass == "pm25" || $0.deviceClass == "aqi" } || ["purif", "airp"].contains { e.id.contains($0) } ? .purifier : .fan
        case "vacuum": .vacuum
        case "switch", "input_boolean", "siren": .outlet
        case "climate", "water_heater": .climate
        case "cover": .cover
        case "lock": .lock
        case "media_player": .media
        case "camera": .camera
        case "sensor", "binary_sensor": .sensor
        default: .other
        }
    }

    private static let order = ["vacuum", "lawn_mower", "alarm_control_panel", "climate", "water_heater", "fan", "humidifier", "light", "cover", "valve", "lock", "media_player", "switch",
                                "input_boolean", "siren", "camera", "binary_sensor", "sensor", "select", "number", "button", "input_number", "input_select", "text", "time", "event"]
    /// Ce que Home Assistant crée pour lui-même et qui n'est pas un objet de la maison.
    private static let ignoredPlatforms: Set<String> = ["sun", "backup", "hassio", "person", "zone", "mobile_app", "google_translate", "met", "conversation", "shopping_list", "hacs", "automation", "script", "homeassistant", "cloud", "radio_browser", "go2rtc", "analytics", "powercalc_internal"]

    static func group(_ entities: [Entity], infos: [String: DeviceInfo]) -> [Device] {
        let useful = entities.filter { e in
            !e.registry.hidden && order.contains(e.domain) && !ignoredPlatforms.contains(e.registry.platform)
        }
        let groups = Dictionary(grouping: useful) { $0.registry.deviceID ?? $0.id }
        return groups.compactMap { id, list -> Device? in
            let rank = { (e: Entity) in (e.registry.category == nil ? 0 : 1, order.firstIndex(of: e.domain) ?? 99) }
            let sorted = list.sorted { a, b in rank(a) == rank(b) ? a.id < b.id : rank(a) < rank(b) }
            guard let p = sorted.first else { return nil }
            // Un appareil qui n'expose que des réglages n'a pas sa place sur l'accueil.
            guard p.registry.category == nil else { return nil }
            let info = infos[id]
            return Device(id: id, name: info?.name ?? p.friendlyName, maker: info?.maker ?? "", model: info?.model ?? "",
                          areaID: info?.areaID ?? p.registry.areaID, kind: kind(of: p, among: sorted), primary: p,
                          entities: sorted, isRegistered: info != nil)
        }
        .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    /// Le même robot ajouté deux fois, par l'extension Dreame (carte et pièces) et par Xiaomi : on garde celui qui a la carte.
    /// Rend les appareils à montrer, et pour chaque double masqué celui qui le remplace.
    static func merge(_ list: [Device]) -> (shown: [Device], twins: [String: String]) {
        let dreame = { (d: Device) in d.primary.registry.platform == "dreame_vacuum" }
        var out = list, twins: [String: String] = [:]
        for d in list where d.kind == .vacuum && dreame(d) && !d.model.isEmpty {
            let same = list.filter { $0.kind == .vacuum && $0.model == d.model }
            // Deux vrais robots du même modèle : impossible de savoir lequel est lequel, on montre tout.
            guard same.count == 2, let other = same.first(where: { !dreame($0) }), let i = out.firstIndex(where: { $0.id == d.id }) else { continue }
            twins[other.id] = d.id
            out[i] = Device(id: d.id, name: d.name, maker: d.maker, model: d.model, areaID: d.areaID ?? other.areaID, kind: d.kind, primary: d.primary, entities: d.entities, isRegistered: d.isRegistered)
            out.removeAll { $0.id == other.id }
        }
        return (out, twins)
    }
}
