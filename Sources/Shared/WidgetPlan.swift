import Foundation

/// Ce que l'app confie au widget : quoi regarder et quoi montrer. Le widget va lui-même chercher les états au serveur.
struct WidgetPlan: Codable, Equatable {
    struct Item: Codable, Hashable, Identifiable { let id: String, name: String, symbol: String; var room: String? }
    var house = "Maison"
    var lights: [String] = []
    /// Montrés tant que rien n'est choisi dans « Modifier le widget ».
    var items: [Item] = []
    /// Tout ce qui peut être choisi. Absent des plans écrits par la 2.3.0.
    var choices: [Item]?
    var robot, pm25, temperature, humidity: String?

    /// Les appareils choisis, dans l'ordre et sans doublon ; sinon les favoris.
    func shown(_ chosen: [String]) -> [Item] {
        var seen: Set<String> = []
        let mine = chosen.filter { seen.insert($0).inserted }.compactMap { id in choices?.first { $0.id == id } }
        return mine.isEmpty ? items : mine
    }
}

/// Lire et commander un appareil à partir de son seul identifiant, sans ouvrir l'app.
enum Quick {
    static func domain(_ id: String) -> String { String(id.prefix { $0 != "." }) }

    /// Un appui par erreur aurait des conséquences : le widget demande de confirmer.
    static func isSensitive(_ id: String) -> Bool { ["cover", "lock", "valve", "alarm_control_panel"].contains(domain(id)) }

    static func isOn(_ id: String, _ state: String) -> Bool {
        if ["unavailable", "unknown", ""].contains(state) { return false }
        return switch domain(id) {
        case "vacuum": ["cleaning", "returning"].contains(state)
        case "lawn_mower": ["mowing", "returning"].contains(state)
        case "climate", "water_heater": state != "off"
        case "media_player": !["off", "standby", "idle"].contains(state)
        case "cover", "valve": !["closed", "closing"].contains(state)
        case "lock": !["locked", "locking"].contains(state)
        case "alarm_control_panel": state != "disarmed"
        default: state == "on"
        }
    }

    /// Ce qu'un appui doit envoyer, ou rien. L'image touchée peut dater : `asked` est l'inverse de ce qu'elle montrait.
    static func wanted(asked: Bool, actual: Bool?, sent: Bool?) -> Bool? {
        guard actual == asked else { return asked }
        // Déjà fait. Par le widget : c'est un deuxième appui, on inverse. Par ailleurs : l'image se met seulement à jour.
        return sent == asked ? !asked : nil
    }

    /// `features` ne sert qu'à l'alarme, pour prendre un mode qu'elle connaît.
    static func service(_ id: String, on: Bool, features: Int? = nil) -> String {
        switch domain(id) {
        case "vacuum": on ? "start" : "return_to_base"
        case "lawn_mower": on ? "start_mowing" : "dock"
        case "cover": on ? "open_cover" : "close_cover"
        case "valve": on ? "open_valve" : "close_valve"
        case "lock": on ? "unlock" : "lock"
        case "alarm_control_panel":
            if !on { "alarm_disarm" } else if let f = features, f & 2 == 0 { f & 1 != 0 ? "alarm_arm_home" : "alarm_arm_night" } else { "alarm_arm_away" }
        default: on ? "turn_on" : "turn_off"
        }
    }

    /// Un code est demandé : seule l'app peut le recevoir.
    static func needsCode(_ id: String, codeFormat: JSON) -> Bool { ["lock", "alarm_control_panel"].contains(domain(id)) && !(codeFormat.string ?? "").isEmpty }

    static func stateName(_ id: String, _ state: String) -> String {
        if ["unavailable", "unknown", ""].contains(state) { return "État inconnu" }
        return switch (domain(id), state) {
        case ("lock", "locked"): "Verrouillée"
        case ("lock", "locking"): "Se verrouille"
        case ("lock", "jammed"): "Bloquée"
        case ("lock", _): "Déverrouillée"
        case ("alarm_control_panel", "disarmed"): "Désarmée"
        case ("alarm_control_panel", "triggered"): "Déclenchée"
        case ("alarm_control_panel", _): "Armée"
        case (_, "opening"): "S'ouvre"
        case (_, "closing"): "Se ferme"
        case (_, "closed"): "Fermé"
        default: "Ouvert"
        }
    }

    static func question(_ id: String, on: Bool) -> String {
        switch domain(id) {
        case "lock": on ? "Déverrouiller ?" : "Verrouiller ?"
        case "alarm_control_panel": on ? "Armer ?" : "Désarmer ?"
        default: on ? "Ouvrir ?" : "Fermer ?"
        }
    }
}
