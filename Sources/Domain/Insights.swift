import SwiftUI

enum Level: Int, Comparable, Sendable {
    case good, info, warning, alert
    static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    var color: Color { switch self { case .good: .green; case .info: .blue; case .warning: .orange; case .alert: .red } }
}

/// Ce que valent les mesures de l'air intérieur.
enum AirQuality {
    struct Grade: Equatable { let level: Level; let label: String; let advice: String }

    /// Repères PM2,5 : l'OMS recommande de rester sous 15 µg/m³ en moyenne sur 24 h (2021).
    static func pm25(_ v: Double) -> Grade {
        switch v {
        case ..<15: Grade(level: .good, label: "Air sain", advice: "Sous le repère de l'OMS (15 µg/m³ sur 24 h).")
        case ..<35: Grade(level: .info, label: "Air moyen", advice: "Au-dessus du repère de l'OMS. Laisse le purificateur en Auto.")
        case ..<75: Grade(level: .warning, label: "Air chargé", advice: "Mets le purificateur plus fort et évite la cuisson, l'encens ou les bougies.")
        default: Grade(level: .alert, label: "Air pollué", advice: "Purificateur au maximum, fenêtres fermées si la pollution vient de dehors.")
        }
    }
    static func humidity(_ v: Double) -> Grade {
        switch v {
        case ..<30: Grade(level: .warning, label: "Très sec", advice: "Gorge et peau peuvent tirer. Baisse un peu le chauffage ou humidifie.")
        case ..<40: Grade(level: .info, label: "Plutôt sec", advice: "Un peu sous la zone de confort (40 à 60 %).")
        case ...60: Grade(level: .good, label: "Confortable", advice: "Dans la zone de confort (40 à 60 %).")
        case ...70: Grade(level: .info, label: "Plutôt humide", advice: "Aère 10 minutes, surtout après la douche ou la cuisine.")
        default: Grade(level: .warning, label: "Trop humide", advice: "Risque de moisissures si ça dure. Aère et vérifie la ventilation.")
        }
    }
    /// La bonne échelle selon ce que mesure le capteur, ou rien.
    @MainActor static func grade(_ e: Entity, _ v: Double) -> Grade? {
        switch e.deviceClass {
        case "pm25": pm25(v)
        case "humidity": humidity(v)
        case "temperature": temperature(v)
        default: e.id.contains("pm2") ? pm25(v) : nil
        }
    }
    static func temperature(_ v: Double) -> Grade {
        switch v {
        case ..<16: Grade(level: .info, label: "Froid", advice: "Sous les 16 °C conseillés la nuit dans une chambre.")
        case ..<18: Grade(level: .good, label: "Frais", advice: "Bien pour dormir.")
        case ...21: Grade(level: .good, label: "Confortable", advice: "19 °C dans les pièces de vie est le repère courant pour économiser.")
        case ...26: Grade(level: .info, label: "Chaud", advice: "Chaque degré de chauffage en moins réduit la facture d'environ 7 %.")
        default: Grade(level: .warning, label: "Très chaud", advice: "Ferme les volets le jour et aère la nuit.")
        }
    }
}

struct Insight: Identifiable {
    enum Action { case turnOff([String]), device(String), scenario(Scenario), open(Sheet), none }
    let id: String
    let level: Level
    let symbol: String
    let title: String
    let detail: String
    var action = Action.none
    var actionLabel = ""

    /// Ce qui ne peut pas attendre.
    @MainActor static func danger(_ e: Entity, in d: Device) -> Insight? {
        let (symbol, title, detail): (String, String, String)
        if e.domain == "alarm_control_panel" {
            guard e.state == "triggered" else { return nil }
            (symbol, title, detail) = ("light.beacon.max.fill", "L'alarme sonne", "\(d.name) s'est déclenchée.")
        } else {
            guard e.isOn else { return nil }
            switch e.deviceClass {
            case "smoke": (symbol, title, detail) = ("smoke.fill", "Fumée détectée", "\(d.name). En cas de feu : sors et appelle le 18 ou le 112.")
            case "carbon_monoxide": (symbol, title, detail) = ("carbon.monoxide.cloud.fill", "Monoxyde de carbone détecté", "\(d.name). Ouvre, sors et appelle le 18 ou le 112.")
            case "gas": (symbol, title, detail) = ("flame.fill", "Gaz détecté", "\(d.name). N'allume rien, ouvre et sors.")
            case "moisture": (symbol, title, detail) = ("drop.triangle.fill", "Fuite d'eau", "\(d.name). Coupe l'arrivée d'eau.")
            default: return nil
            }
        }
        return Insight(id: e.id + ".danger", level: .alert, symbol: symbol, title: title, detail: detail, action: .device(d.id), actionLabel: "Voir")
    }
}

extension Home {
    var insights: [Insight] {
        var out: [Insight] = []
        for d in devices {
            for e in d.entities where e.domain == "binary_sensor" || e.domain == "alarm_control_panel" {
                if let x = Insight.danger(e, in: d) { out.append(x) }
            }
            if let p = d.pm25, let v = p.number {
                let g = AirQuality.pm25(v)
                if g.level >= .warning { out.append(Insight(id: p.id, level: g.level, symbol: "aqi.medium", title: "\(g.label) : \(Labels.value(v, p.unit))", detail: g.advice, action: .device(d.id), actionLabel: "Régler")) }
            }
            if let h = d.humidity, let v = h.number {
                let g = AirQuality.humidity(v)
                if g.level >= .warning { out.append(Insight(id: h.id, level: g.level, symbol: "humidity.fill", title: "\(g.label) : \(Int(v)) %", detail: g.advice, action: .device(d.id), actionLabel: "Voir")) }
            }
            if d.primary.state == "error" { out.append(Insight(id: d.id + "err", level: .alert, symbol: "exclamationmark.triangle.fill", title: "\(d.name) est bloqué", detail: "Vérifie l'appareil, puis relance-le.", action: .device(d.id), actionLabel: "Voir")) }
            if let b = d.battery, let v = b.number, v <= 15, d.kind != .vacuum || d.primary.state != "docked" {
                out.append(Insight(id: b.id, level: .warning, symbol: "battery.25percent", title: "\(d.name) : batterie à \(Int(v)) %", detail: "Pense à recharger ou changer la pile.", action: .device(d.id), actionLabel: "Voir"))
            }
        }
        let worn = care.filter { $0.level >= .warning }
        if worn.count == 1 {
            let c = worn[0]
            out.append(Insight(id: c.id, level: c.level, symbol: "wrench.adjustable.fill", title: "\(c.name) : \(Int(c.percent)) %", detail: "\(c.device.name). \(c.advice).", action: .open(.care), actionLabel: "Voir"))
        } else if !worn.isEmpty {
            out.append(Insight(id: "care", level: worn[0].level, symbol: "wrench.adjustable.fill", title: "\(worn.count) pièces à remplacer",
                               detail: worn.map { "\($0.name) (\($0.device.name))" }.prefix(3).joined(separator: ", ") + (worn.count > 3 ? "…" : "."), action: .open(.care), actionLabel: "Voir"))
        }
        let gone = devices.filter { !$0.isAvailable && $0.primary.canToggle }
        if !gone.isEmpty {
            out.append(Insight(id: "gone", level: .info, symbol: "wifi.slash", title: gone.count == 1 ? "\(gone[0].name) est injoignable" : "\(gone.count) appareils injoignables",
                               detail: gone.contains { $0.kind == .light } ? "Une ampoule coupée à l'interrupteur mural disparaît du Wi-Fi : laisse-le allumé." : "Vérifie qu'ils sont branchés.",
                               action: .device(gone[0].id), actionLabel: "Voir"))
        }
        let forgotten = devices.filter { $0.kind == .light && $0.primary.isOn && Date().timeIntervalSince($0.primary.changed) > 6 * 3600 }
        if !forgotten.isEmpty {
            out.append(Insight(id: "lights", level: .info, symbol: "lightbulb.max.fill", title: forgotten.count == 1 ? "\(forgotten[0].name) est allumée depuis longtemps" : "\(forgotten.count) lumières allumées depuis longtemps",
                               detail: "Plus de 6 heures sans changement.", action: .turnOff(forgotten.map(\.primary.id)), actionLabel: "Éteindre"))
        }
        // Au travail ou dans une autre zone, l'état est le nom de cette zone.
        if let me, me.isKnown, me.state != "home" {
            let on = controllable.filter { $0.primary.isOn && $0.kind.canBeSwitchedOff }
            if !on.isEmpty { out.append(Insight(id: "away", level: .warning, symbol: "figure.walk.departure", title: "Tu es dehors et \(on.count == 1 ? "\(on[0].name) tourne" : "\(on.count) appareils tournent") encore", detail: on.map(\.name).formatted(.list(type: .and).locale(Labels.fr)), action: .turnOff(on.map(\.primary.id)), actionLabel: "Éteindre")) }
        }
        if let r = robotWithoutMap {
            out.append(Insight(id: "robotmap", level: .info, symbol: "map.fill", title: "Ajoute la carte de ton robot", detail: "\(r.name) marche déjà. Sa carte permet de nettoyer pièce par pièce.", action: .open(.robotMap), actionLabel: "Ajouter"))
        }
        if needsBackup {
            out.append(Insight(id: "backup", level: .info, symbol: "externaldrive.fill.badge.exclamationmark", title: "Ta maison n'est pas sauvegardée", detail: "Une sauvegarde chaque nuit évite de tout refaire si le serveur casse.", action: .open(.backups), actionLabel: "Activer"))
        }
        let new = updates
        if isAdmin, !new.isEmpty {
            out.append(Insight(id: "updates", level: .info, symbol: "arrow.down.circle.fill", title: new.count == 1 ? "Une mise à jour est prête" : "\(new.count) mises à jour sont prêtes",
                               detail: new.map { "\($0.name) \($0.to)" }.prefix(3).joined(separator: ", "), action: .open(.updates), actionLabel: "Voir"))
        }
        if let v = AppVersion.shared.newer {
            out.append(Insight(id: "logis", level: .info, symbol: "iphone.gen3.badge.exclamationmark", title: "HestiaVestia \(v) est disponible", detail: "Ton Mac peut l'installer sur cet appareil.", action: .open(.settings), actionLabel: "Voir"))
        }
        return out.sorted { ($0.level, $1.id) > ($1.level, $0.id) }
    }
}
