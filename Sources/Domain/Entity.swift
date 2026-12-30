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
    @ObservationIgnored private var undo: (String, [String: JSON])?
    @ObservationIgnored private var undoTask: Task<Void, Never>?

    init(_ id: String, compressed c: JSON) {
        self.id = id
        domain = String(id.prefix { $0 != "." })
        state = c["s"].text
        attributes = c["a"].object
        changed = Date(timeIntervalSince1970: c["lc"].double ?? c["lu"].double ?? Date().timeIntervalSince1970)
    }

    func apply(_ change: JSON) {
        settle()
        let plus = change["+"]
        if let s = plus["s"].string, s != state { state = s }
        if let lc = plus["lc"].double { changed = Date(timeIntervalSince1970: lc) }
        let add = plus["a"].object
        let remove = change["-"]["a"].strings
        if !add.isEmpty || !remove.isEmpty {
            var a = attributes
            a.merge(add) { $1 }
            remove.forEach { a[$0] = nil }
            attributes = a
        }
    }

    func replace(_ c: JSON) {
        settle()
        state = c["s"].text; attributes = c["a"].object
        if let lc = c["lc"].double { changed = Date(timeIntervalSince1970: lc) }
    }

    /// Affiche tout de suite le résultat attendu ; revient en arrière si l'appareil ne confirme pas.
    func expect(_ newState: String?, _ attrs: [String: JSON] = [:]) {
        if undo == nil { undo = (state, attributes) }
        if let newState { state = newState }
        attributes.merge(attrs) { $1 }
        undoTask?.cancel()
        undoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.rollback() }
        }
    }

    func rollback() {
        undoTask?.cancel()
        if let (s, a) = undo { state = s; attributes = a }
        undo = nil
    }

    private func settle() {
        guard let (s, a) = undo else { return }
        // La mise à jour reçue ne contient que des différences : on repart du dernier état confirmé.
        undoTask?.cancel()
        state = s; attributes = a
        undo = nil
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
