#if os(iOS)
import WidgetKit

extension WidgetPlan {
    /// Ni volet, ni serrure, ni alarme : un widget se touche par erreur.
    private static let safe: Set<DeviceKind> = [.light, .purifier, .fan, .vacuum, .outlet, .humidifier, .climate, .media]

    @MainActor init(_ home: Home) {
        house = home.config["location_name"].string ?? "Maison"
        lights = home.devices.filter { $0.kind == .light }.map(\.primary.id)
        let ok = { (d: Device) in d.primary.canToggle && Self.safe.contains(d.kind) }
        let fav = home.favorites.filter(ok)
        items = (fav + home.controllable.filter { d in ok(d) && !fav.contains { $0.id == d.id } }).prefix(4).map { Item(id: $0.primary.id, name: $0.name, symbol: $0.kind.symbol) }
        robot = home.vacuum?.primary.id
        let has = { (k: KeyPath<Device, Entity?>) in home.devices.lazy.compactMap { $0[keyPath: k] }.first { $0.isKnown }?.id }
        pm25 = has(\.pm25); temperature = has(\.temperature); humidity = has(\.humidity)
    }

    /// Au chargement et en quittant l'app : le widget repart avec les bons appareils et l'état du moment.
    @MainActor static func publish(_ home: Home) {
        guard home.loaded, !home.isDemo else { return }
        let p = WidgetPlan(home)
        if p != Vault.load(WidgetPlan.self, "widget") { Vault.save(p, "widget") }
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()
    }
}
#endif
