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
}

extension Home {
    var insights: [Insight] {
        var out: [Insight] = []
        for d in devices {
            for c in d.consumables {
                guard let v = c.number, v <= 15 else { continue }
                out.append(Insight(id: c.id, level: v <= 5 ? .alert : .warning, symbol: "wrench.adjustable.fill", title: "\(d.label(c)) : \(Int(v)) %",
                                   detail: v <= 5 ? "\(d.name) : à remplacer maintenant." : "\(d.name) : prévois le remplacement.", action: .device(d.id), actionLabel: "Voir"))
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
        if let me, me.state == "not_home" {
            let on = controllable.filter { $0.primary.isOn && $0.kind != .vacuum }
            if !on.isEmpty { out.append(Insight(id: "away", level: .warning, symbol: "figure.walk.departure", title: "Tu es dehors et \(on.count == 1 ? "\(on[0].name) tourne" : "\(on.count) appareils tournent") encore", detail: on.map(\.name).formatted(.list(type: .and).locale(Labels.fr)), action: .turnOff(on.map(\.primary.id)), actionLabel: "Éteindre")) }
        }
        let new = updates
        if isAdmin, !new.isEmpty {
            out.append(Insight(id: "updates", level: .info, symbol: "arrow.down.circle.fill", title: new.count == 1 ? "Une mise à jour est prête" : "\(new.count) mises à jour sont prêtes",
                               detail: new.map { "\($0.name) \($0.to)" }.prefix(3).joined(separator: ", "), action: .open(.updates), actionLabel: "Voir"))
        }
        if let v = AppVersion.shared.newer {
            out.append(Insight(id: "logis", level: .info, symbol: "iphone.gen3.badge.exclamationmark", title: "Logis \(v) est disponible", detail: "Ton Mac peut l'installer sur cet appareil.", action: .open(.settings), actionLabel: "Voir"))
        }
        return out.sorted { ($0.level, $1.id) > ($1.level, $0.id) }
    }
}
