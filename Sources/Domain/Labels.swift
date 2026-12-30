import SwiftUI

/// Mots français pour les états et modes que les intégrations renvoient en anglais.
enum Labels {
    private static let presets = ["auto": "Auto", "silent": "Silencieux", "sleep": "Nuit", "favorite": "Favori", "fan": "Manuel", "nature": "Brise", "natural": "Brise",
                                  "normal": "Normal", "straight wind": "Direct", "natural wind": "Brise", "standard": "Standard", "strong": "Fort", "turbo": "Turbo", "medium": "Moyen", "basic": "Léger", "quiet": "Silencieux", "smart": "Auto", "none": "Aucun"]
    static func preset(_ p: String) -> String { presets[p.lowercased()] ?? p.replacingOccurrences(of: "_", with: " ").capitalized }

    private static let words = ["on": "Allumé", "off": "Éteint", "unavailable": "Injoignable", "unknown": "Inconnu", "cleaning": "Nettoie", "docked": "À la base", "returning": "Rentre à la base",
                                "paused": "En pause", "idle": "Inactif", "error": "Bloqué", "open": "Ouvert", "closed": "Fermé", "opening": "S'ouvre", "closing": "Se ferme", "locked": "Verrouillé",
                                "unlocked": "Déverrouillé", "locking": "Se verrouille", "unlocking": "Se déverrouille", "playing": "En lecture", "standby": "En veille", "heat": "Chauffe", "cool": "Refroidit", "auto": "Auto", "dry": "Déshumidifie", "fan_only": "Ventile", "heat_cool": "Auto", "buffering": "Chargement", "stopped": "Arrêté",
                                "mowing": "Tond", "disarmed": "Désarmée", "armed_home": "Armée, présent", "armed_away": "Armée, absent", "armed_night": "Armée, nuit", "arming": "S'arme", "pending": "En attente", "triggered": "Déclenchée",
                                "silent": "Silencieux", "basic": "Standard", "standard": "Standard", "strong": "Fort", "full speed": "Maximum", "turbo": "Turbo", "low": "Faible", "medium": "Moyen", "high": "Fort", "close": "Désactivé", "charging": "En charge", "not charging": "Pas en charge",
                                "hasbox-nomop": "En place, sans serpillière", "hasbox-hasmop": "En place, avec serpillière", "nobox-nomop": "Retiré", "nobox": "Retiré", "hasbox-homop": "En place, avec serpillière", "nobox-hasmop": "Serpillière seule", "no faults": "Aucun", "fan": "Ventilation",
                                "installed": "En place", "not_installed": "Retiré", "1x": "Une fois", "2x": "Deux fois", "3x": "Trois fois", "quiet": "Silencieux",
                                "bright": "Forte", "dim": "Faible", "home": "À la maison", "not_home": "Absent", "good": "Bonne", "excellent": "Excellente"]
    private static let binary: [String: (String, String)] = ["occupancy": ("Quelqu'un", "Personne"), "presence": ("Quelqu'un", "Personne"), "motion": ("Mouvement", "Calme"), "door": ("Ouverte", "Fermée"), "window": ("Ouverte", "Fermée"),
                                 "problem": ("Problème", "Normal"), "moisture": ("Humide", "Sec"), "smoke": ("Fumée", "Normal"), "connectivity": ("Connecté", "Déconnecté"), "battery": ("Faible", "Normale"), "plug": ("Branché", "Débranché"), "opening": ("Ouvert", "Fermé")]

    /// Traductions des états fournies par Home Assistant, pour toutes les marques installées.
    @MainActor static var server: [String: String] { get { Words.shared.list } set { Words.shared.list = newValue } }
    /// Observé : les fiches ouvertes se mettent à jour quand les mots arrivent.
    @MainActor @Observable final class Words { static let shared = Words(); var list: [String: String] = [:] }
    @MainActor private static func translated(_ e: Entity, _ s: String) -> String? {
        guard !server.isEmpty else { return nil }
        let d = e.domain, r = e.registry
        if let k = r.translationKey, let t = server["component.\(r.platform).entity.\(d).\(k).state.\(s)"] { return t }
        return nil
    }
    /// Un choix possible d'un réglage.
    @MainActor static func option(_ e: Entity, _ s: String) -> String { translated(e, s) ?? word(s) }

    @MainActor static func state(_ e: Entity) -> String {
        if !e.isAvailable { return "Injoignable" }
        if e.domain == "binary_sensor", let b = binary[e.deviceClass], e.isKnown { return e.state == "on" ? b.0 : b.1 }
        if e.deviceClass == "timestamp", let d = Dates.parse(e.state) { return d.formatted(.relative(presentation: .named).locale(fr)) }
        if e.domain == "event" { return Dates.parse(e.state)?.formatted(.relative(presentation: .named).locale(fr)) ?? "Jamais" }
        if e.domain == "sensor", let n = e.number {
            let x = Catalog.entry(e)
            if x?.name == "Défaut" { return n == 0 ? "Aucun" : "Code \(Int(n))" }
            if x?.unit == "min", n >= 120 { return value((n / 60).rounded(), "h") }
            return value(n, e.unit.isEmpty ? x?.unit ?? "" : e.unit)
        }
        // Pour les commandes, HestiaVestia a ses propres mots, plus courts.
        return ["sensor", "select", "binary_sensor"].contains(e.domain) ? option(e, e.state) : word(e.state)
    }
    static func word(_ s: String) -> String { words[s] ?? words[s.lowercased()] ?? s.replacingOccurrences(of: "_", with: " ").prefix(1).uppercased() + s.replacingOccurrences(of: "_", with: " ").dropFirst() }

    static let fr = Locale(identifier: "fr_FR")
    static func value(_ n: Double, _ unit: String) -> String {
        let digits = ["%", "µg/m³", "lx", "ppm", "W", "rpm"].contains(unit) ? 0 : 1
        let v = n.formatted(.number.precision(.fractionLength(0...digits)).locale(fr))
        return unit.isEmpty ? v : "\(v)\u{202F}\(unit)"
    }
    static func watts(_ w: Double) -> String { w < 10 ? value(w, "W ").trimmingCharacters(in: .whitespaces) : value(w, "W") }
    static func energy(_ wh: Double) -> String {
        wh < 1000 ? "\(Int(wh.rounded()))\u{202F}Wh" : (wh / 1000).formatted(.number.precision(.fractionLength(wh < 100_000 ? 2 : 0)).locale(fr)) + "\u{202F}kWh"
    }
    static func euros(_ v: Double) -> String { v.formatted(.currency(code: "EUR").precision(.fractionLength(2)).locale(fr)) }

    private static let rooms = ["living room": "Salon", "kitchen": "Cuisine", "bedroom": "Chambre", "primary bedroom": "Chambre principale", "master bedroom": "Chambre principale", "secondary bedroom": "Chambre d'amis",
                                "bathroom": "Salle de bain", "corridor": "Couloir", "hallway": "Couloir", "dining hall": "Salle à manger", "dining room": "Salle à manger", "study": "Bureau", "balcony": "Balcon", "utility room": "Buanderie", "closet": "Dressing", "meeting room": "Salle de réunion", "gym": "Salle de sport", "recreation area": "Salle de jeux", "office": "Bureau", "fitness area": "Salle de sport"]
    static func room(_ n: String) -> String {
        if let r = rooms[n.lowercased()] { return r }
        if n.hasPrefix("Room ") { return "Pièce " + n.dropFirst(5) }
        // « Bedroom 2 »
        let p = n.split(separator: " ")
        if p.count > 1, let last = p.last, Int(last) != nil, let r = rooms[p.dropLast().joined(separator: " ").lowercased()] { return "\(r) \(last)" }
        return n
    }
}
