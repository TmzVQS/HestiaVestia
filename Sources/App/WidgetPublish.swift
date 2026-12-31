#if os(iOS)
import WidgetKit

extension WidgetPlan {
    /// Montrés d'office : ni volet, ni serrure, ni alarme, un widget se touche par erreur. Eux se choisissent dans « Modifier le widget ».
    private static let safe: Set<DeviceKind> = [.light, .purifier, .fan, .vacuum, .outlet, .humidifier, .climate, .media]

    @MainActor init(_ home: Home) {
        house = home.config["location_name"].string ?? "Maison"
        lights = home.devices.filter { $0.kind == .light }.map(\.primary.id)
        let ok = { (d: Device) in d.primary.canToggle && Self.safe.contains(d.kind) }
        let fav = home.favorites.filter(ok)
        let item = { (d: Device) in Item(id: d.primary.id, name: d.name, symbol: d.kind.symbol, room: home.area(d.areaID)?.name) }
        items = (fav + home.controllable.filter { d in ok(d) && !fav.contains { $0.id == d.id } }).prefix(4).map(item)
        choices = home.devices.filter { $0.primary.canToggle || $0.kind == .alarm }.map(item).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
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
