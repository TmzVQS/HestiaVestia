import Foundation

/// Les purificateurs Xiaomi ont deux modes manuels, et leurs noms prêtent à confusion :
/// - « Manuel » (ou « Favorite ») : la vitesse suit un réglage fin, de 0 à 14 ;
/// - « Mode » (ou « None », « Fan ») : trois vitesses fixes. L'appareil y passe seul dès qu'on lui envoie un pourcentage.
/// HestiaVestia n'en montre qu'un, « Manuel », et se sert du réglage fin.
extension Device {
    private static let manualNames: Set = ["manuel", "manual", "favorite", "favori"], fixedNames: Set = ["mode", "none", "aucun", "fan"]

    var presets: [String] { primary["preset_modes"].strings }
    var manualPreset: String? { kind == .purifier ? presets.first { Self.manualNames.contains($0.lowercased()) } : nil }
    /// Le mode à trois vitesses. Sans mode manuel à côté, « Mode » ou « Fan » peut vouloir dire autre chose : on n'y touche pas.
    var fixedPreset: String? { manualPreset == nil ? nil : presets.first { Self.fixedNames.contains($0.lowercased()) } }
    /// Le réglage fin de la vitesse, quand l'extension le donne.
    var fineSpeed: Entity? {
        guard manualPreset != nil else { return nil }
        return entities.first { $0.domain == "number" && ($0.id.contains("favorite_fan_level") || $0.id.hasSuffix("favorite_level")) && $0.isAvailable }
    }
    var fineRange: ClosedRange<Double> {
        let a = fineSpeed?["min"].double ?? 0, b = fineSpeed?["max"].double ?? 14
        return a < b ? a...b : 0...14
    }
    /// Les modes à proposer : le mode à trois vitesses disparaît quand le réglage fin le remplace.
    var shownPresets: [String] { fineSpeed == nil ? presets : presets.filter { $0 != fixedPreset } }
    var shownPreset: String? {
        guard primary.isOn, let p = primary["preset_mode"].string else { return nil }
        return fineSpeed != nil && p == fixedPreset ? manualPreset : p
    }
    func presetLabel(_ p: String) -> String { p == manualPreset ? "Manuel" : p == fixedPreset ? "3 vitesses" : Labels.preset(p) }

    /// La vitesse à montrer en mode manuel. Dans le mode à trois vitesses, son équivalent sur la même échelle.
    var fineValue: Double {
        let r = fineRange
        if primary["preset_mode"].string == fixedPreset, let p = primary["percentage"].double { return (r.lowerBound + p / 100 * (r.upperBound - r.lowerBound)).rounded() }
        return min(max(fineSpeed?.number ?? r.lowerBound, r.lowerBound), r.upperBound)
    }
}

extension Home {
    /// Choisit un mode. Éteint, l'appareil ignore un simple changement de mode : il faut l'allumer avec.
    func setPreset(_ e: Entity, _ p: String) {
        call(e, e.isOn ? "set_preset_mode" : "turn_on", ["preset_mode": .string(p)], expect: "on", ["preset_mode": .string(p)])
    }

    /// Règle la vitesse fine, puis passe en manuel si besoin : dans cet ordre, l'appareil ne repart pas à l'ancienne vitesse.
    func setFineSpeed(_ d: Device, _ level: Double) {
        guard let n = d.fineSpeed, let manual = d.manualPreset else { return }
        let e = d.primary, v = Int(level.rounded()), change = !e.isOn || e["preset_mode"].string != manual, service = e.isOn ? "set_preset_mode" : "turn_on"
        n.expect("\(v)")
        if change { e.expect("on", ["preset_mode": .string(manual)]) }
        Task {
            do {
                try await backend.callService("number", "set_value", ["value": JSON(v)], entities: [n.id])
                if change { try await backend.callService(e.domain, service, ["preset_mode": .string(manual)], entities: [e.id]) }
            } catch { n.rollback(); if change { e.rollback() }; show(error) }
        }
    }
}
