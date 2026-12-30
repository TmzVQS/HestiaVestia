import Foundation

/// Donne un nom français et une place à chaque réglage d'un appareil.
/// L'extension Xiaomi Home publie tout ce que le fabricant déclare, en anglais, y compris ce qui ne sert qu'à l'usine.
enum Catalog {
    /// Où montrer une entité dans la fiche de l'appareil.
    enum Place: Equatable { case care, reset, measure, setting, advanced, hidden }
    struct Entry { let place: Place; var name: String?; var unit = "" ; init(_ p: Place, _ n: String? = nil, _ u: String = "") { place = p; name = n; unit = u } }

    /// Clés de l'extension Xiaomi Home (norme MIoT, puis réglages propres aux fabricants).
    private static let xiaomi: [String: Entry] = [
        // Entretien
        "brush_life_level": .init(.care, "Brosse", "%"), "filter_life_level": .init(.care, "Filtre", "%"), "mop_life_level": .init(.care, "Serpillière", "%"),
        "brush_left_time": .init(.hidden), "filter_left_time": .init(.hidden), "mop_left_time": .init(.hidden),
        "reset_brush_life": .init(.reset), "reset_filter_life": .init(.reset), "reset_mop_life": .init(.reset),
        // Mesures
        "battery_level": .init(.measure, "Batterie", "%"), "charging_state": .init(.measure, "Charge"), "temperature": .init(.measure, "Température"),
        "relative_humidity": .init(.measure, "Humidité"), "pm2_5_density": .init(.measure, "Particules fines"), "filter_used_time": .init(.measure, "Filtre utilisé depuis", "h"),
        "purify_volume": .init(.measure, "Air purifié", "m³"), "motor_speed": .init(.measure, "Vitesse du moteur", "tr/min"), "fault": .init(.measure, "Défaut"), "faults": .init(.hidden),
        "cleaning_area": .init(.measure, "Surface nettoyée", "m²"), "cleaning_time": .init(.measure, "Durée du nettoyage", "min"),
        "total_clean_area": .init(.measure, "Surface totale", "m²"), "total_clean_time": .init(.measure, "Temps total", "min"), "total_clean_times": .init(.measure, "Nettoyages"),
        "waterbox_status": .init(.measure, "Réservoir d'eau"), "finish_clean": .init(.measure, "Dernier nettoyage"), "cleanup_completed": .init(.hidden),
        "electric_power": .init(.measure, "Puissance"), "power_consumption": .init(.measure, "Consommation"), "illumination": .init(.measure, "Luminosité"),
        "contact_state": .init(.measure, "Contact"), "motion_detected": .init(.measure, "Mouvement"), "occupancy_status": .init(.measure, "Présence"), "water_level": .init(.measure, "Niveau d'eau"),
        // Réglages
        "cleaning_mode": .init(.setting, "Aspiration"), "mop_mode": .init(.setting, "Eau de la serpillière"), "volume": .init(.setting, "Volume de la voix"),
        "child_lock": .init(.setting, "Verrouillage enfant"), "physical_controls_locked": .init(.setting, "Verrouiller les boutons"), "alarm": .init(.setting, "Bips"),
        "break_point_restart": .init(.setting, "Reprendre après la recharge"), "carpet_press": .init(.setting, "Plus fort sur les tapis"), "custom_enable": .init(.setting, "Réglages par pièce"),
        "clean_rags_tip": .init(.setting, "Rappel de lavage de la serpillière", "min"), "enable": .init(.setting, "Ne pas déranger"),
        "start_time": .init(.setting, "Début du silence"), "end_time": .init(.setting, "Fin du silence"),
        "horizontal_angle": .init(.setting, "Angle d'oscillation", "°"), "vertical_angle": .init(.setting, "Angle vertical", "°"), "horizontal_swing": .init(.setting, "Oscillation"), "vertical_swing": .init(.setting, "Oscillation verticale"),
        "indicator_light": .init(.setting, "Voyant"), "favorite_fan_level": .init(.setting, "Vitesse du mode Favori"), "off_delay_time": .init(.setting, "Arrêt automatique"), "anion": .init(.setting, "Ioniseur"),
        "default_power_on_state": .init(.setting, "Après une coupure de courant"), "target_humidity": .init(.setting, "Humidité voulue"), "target_temperature": .init(.setting, "Température voulue"),
        // Doublons d'une commande déjà présente, ou données d'usine
        "toggle": .init(.hidden), "toggle_mode": .init(.hidden), "brightness_delta": .init(.hidden), "ct_delta": .init(.hidden), "ct_adjust_alexa": .init(.hidden),
        "map_data": .init(.hidden), "map_req": .init(.hidden), "update_map": .init(.hidden), "object_name": .init(.hidden), "mult_map_info": .init(.hidden), "frame_info": .init(.hidden), "map_extend_data": .init(.hidden),
        "mode_p_2_3": .init(.hidden), "low_battery": .init(.hidden), "locate": .init(.hidden),
    ]
    private static let byLength = xiaomi.keys.sorted { $0.count > $1.count }

    /// « number.dreame_de_105_r2211o_clean_rags_tip_p_4_16 » → « clean_rags_tip ».
    /// Retenu : l'accueil le demande pour chaque réglage de chaque appareil à chaque nouvelle mesure.
    @MainActor static func key(_ id: String) -> String? {
        if let k = keys[id] { return k }
        let k = findKey(id)
        keys[id] = .some(k)
        return k
    }
    @MainActor private static var keys: [String: String?] = [:]
    private static func findKey(_ id: String) -> String? {
        // « light.zhimi_de_105_mb3_s_6_indicator_light » : ici le nom vient après le numéro.
        if let m = id.firstMatch(of: /_s_\d+_([a-z0-9_]+)$/) { return xiaomi[String(m.1)] == nil ? nil : String(m.1) }
        guard let m = id.firstMatch(of: /_(p|a|e)_(\d+)_(\d+)$/) else { return nil }
        let full = id, stem = String(id[..<m.range.lowerBound])
        return byLength.first { $0.contains("_p_") ? full.hasSuffix("_" + $0) : stem.hasSuffix("_" + $0) }
    }
    /// Le numéro de la partie de l'appareil : il relie une usure à sa remise à zéro.
    static func part(_ id: String) -> String? { id.firstMatch(of: /_(?:p|a|e)_(\d+)_\d+$/).map { String($0.1) } }

    @MainActor static func entry(_ e: Entity) -> Entry? {
        guard e.registry.platform == "xiaomi_home" else { return nil }
        return key(e.id).flatMap { xiaomi[$0] }
    }

    @MainActor static func place(_ e: Entity, label: String) -> Place {
        if let x = entry(e) { return x.place }
        // L'étoile marque ce que le fabricant n'a pas documenté.
        if label.hasPrefix("*") { return .advanced }
        if e.registry.platform == "dreame_vacuum" {
            // Les réglages d'une pièce ont leur propre section.
            if robotRoom(e.id) != nil { return .hidden }
            // Le robot répète son état sous plusieurs formes.
            if ["state", "status", "task_status", "relocation_status", "charging_status", "charging_state", "mapping_time", "battery_level"].contains(e.registry.translationKey ?? "") { return .advanced }
        }
        if e.domain == "button", e.id.contains("reset") { return .reset }
        if e.registry.category == "diagnostic" { return .advanced }
        return ["sensor", "binary_sensor", "event"].contains(e.domain) ? .measure : .setting
    }

    /// « select.robot_room_3_suction_level » → pièce 3.
    static func robotRoom(_ id: String) -> Int? { id.firstMatch(of: /^select\..*_room_(\d+)_[a-z_]+$/).flatMap { Int($0.1) } }

    /// Nom à afficher. Pour les brosses, le nom de la pièce est déjà dans celui de l'entité (« Brosse latérale Brush Life Level »).
    @MainActor static func name(_ e: Entity, label: String) -> String {
        guard let x = entry(e), let n = x.name else { return tidy(label) }
        if x.place == .care, let r = label.range(of: "[A-Z][a-z]+ Life Level$", options: .regularExpression) {
            let head = label[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            if !head.isEmpty, !["filter", "mop", "* mop"].contains(head.lowercased()) { return words[head.lowercased()] ?? head }
        }
        return n
    }

    private static let words = ["main brush": "Brosse principale", "side brush": "Brosse latérale", "filter": "Filtre", "mop": "Serpillière"]
    /// « * vacuum-extend laser-switch » → « Laser switch ».
    static func tidy(_ label: String) -> String {
        guard label.hasPrefix("*") else { return label }
        let last = label.dropFirst().split(separator: " ").dropFirst().joined(separator: " ").replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return last.isEmpty ? label : last.prefix(1).uppercased() + last.dropFirst()
    }
}

/// Une pièce d'usure : ce qu'il en reste, et comment remettre son compteur à zéro.
@MainActor
struct Care: Identifiable {
    let device: Device
    let sensor: Entity
    let reset: Entity?
    nonisolated var id: String { sensor.id }
    var name: String { device.label(sensor) }
    var percent: Double { min(max(sensor.number ?? 0, 0), 100) }
    var level: Level { percent <= 5 ? .alert : percent <= 15 ? .warning : .good }
    /// Home Assistant retient l'heure du dernier appui sur un bouton.
    var lastReset: Date? { reset.flatMap { $0.isKnown ? Dates.parse($0.state) : nil } }
    var advice: String {
        switch level {
        case .alert: "À remplacer maintenant"
        case .warning: "À remplacer bientôt"
        default: "En bon état"
        }
    }

    /// Le bouton de remise à zéro qui va avec cette usure.
    static func reset(for s: Entity, among all: [Entity]) -> Entity? {
        let buttons = all.filter { $0.domain == "button" && $0.id.contains("reset") }
        if let p = Catalog.part(s.id), let b = buttons.first(where: { Catalog.part($0.id) == p }) { return b }
        // Autres extensions : « sensor.robot_main_brush_left » ↔ « button.robot_reset_main_brush ».
        let have = Set(s.id.split(separator: ".").last.map { $0.split(separator: "_").map(String.init) } ?? [])
        return buttons.compactMap { b -> (Entity, Int)? in
            guard Catalog.part(b.id) == nil, let r = b.id.range(of: "reset_") else { return nil }
            let want = Set(b.id[r.upperBound...].split(separator: "_").map(String.init)).subtracting(["life", "consumable", "left", "time"])
            return !want.isEmpty && want.isSubset(of: have) ? (b, want.count) : nil
        }.max { $0.1 < $1.1 }?.0
    }
}

extension Device {
    var care: [Care] { consumables.filter { $0.number != nil }.map { Care(device: self, sensor: $0, reset: Care.reset(for: $0, among: entities)) }.sorted { ($0.percent, $0.id) < ($1.percent, $1.id) } }
    /// Une commande de l'extension Dreame Vacuum, hors réglages d'une pièce.
    func dreame(_ key: String) -> Entity? { entities.first { $0.registry.platform == "dreame_vacuum" && $0.registry.translationKey == key && Catalog.robotRoom($0.id) == nil } }
    /// Une commande de l'extension Xiaomi, retrouvée par son nom technique.
    func xiaomi(_ key: String) -> Entity? { entities.first { $0.registry.platform == "xiaomi_home" && Catalog.key($0.id) == key } }
}

extension Home {
    var care: [Care] { devices.flatMap(\.care).sorted { ($0.percent, $0.id) < ($1.percent, $1.id) } }

    func reset(_ c: Care) {
        guard let b = c.reset else { return }
        call(b, "press")
        say("Compteur remis à zéro : \(c.name)")
    }
}
