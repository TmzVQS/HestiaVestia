import Foundation

/// Réglages de l'app rangés dans le compte Home Assistant : l'iPhone et le Mac affichent la même chose.
struct Prefs: Codable, Equatable, Sendable {
    struct Spot: Codable, Equatable, Hashable, Sendable { var x: Double; var y: Double }
    var favorites: [String] = []
    /// Place des appareils sur le plan, de 0 à 1.
    var spots: [String: Spot] = [:]
    /// Pièce du robot → pièce de Home Assistant.
    var roomAreas: [String: String] = [:]
    var tariff: Tariff?
    var profiles: [String: PowerProfile]?
    /// Adresse de l'extérieur : réglée une fois, elle sert à tous les appareils.
    var remoteURL: URL?
    /// Vrai tant que la place de la maison n'est que devinée d'après Internet.
    var roughPlace: Bool?
    /// Carte du robot débarrassée de ce que HestiaVestia dessine déjà.
    var tidyMap: Bool?

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        favorites = (try? c.decode([String].self, forKey: .favorites)) ?? []
        spots = (try? c.decode([String: Spot].self, forKey: .spots)) ?? [:]
        roomAreas = (try? c.decode([String: String].self, forKey: .roomAreas)) ?? [:]
        tariff = try? c.decode(Tariff.self, forKey: .tariff)
        profiles = try? c.decode([String: PowerProfile].self, forKey: .profiles)
        remoteURL = try? c.decode(URL.self, forKey: .remoteURL)
        roughPlace = try? c.decode(Bool.self, forKey: .roughPlace)
        tidyMap = try? c.decode(Bool.self, forKey: .tidyMap)
    }
    init(json: JSON) {
        self = (try? json.data()).flatMap { try? JSONDecoder().decode(Prefs.self, from: $0) } ?? Prefs()
    }
    var json: JSON { (try? JSONEncoder().encode(self)).flatMap { try? JSON(data: $0) } ?? .null }
}
