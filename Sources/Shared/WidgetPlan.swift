import Foundation

/// Ce que l'app confie au widget : quoi regarder et quoi montrer. Le widget va lui-même chercher les états au serveur.
struct WidgetPlan: Codable, Equatable {
    struct Item: Codable, Hashable, Identifiable { let id: String, name: String, symbol: String }
    var house = "Maison"
    var lights: [String] = []
    var items: [Item] = []
    var robot, pm25, temperature, humidity: String?
}
