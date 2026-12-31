import AppIntents
import SwiftUI
import WidgetKit

@main
struct HestiaVestiaWidgets: WidgetBundle {
    var body: some Widget {
        HouseWidget()
        LightsOffControl()
        AmbianceControl()
        DeviceControl()
    }
}

// Boutons du centre de contrôle, de l'écran verrouillé et du bouton Action.

struct LightsOffControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "eteindre") {
            ControlWidgetButton(action: AllOffIntent()) { Label("Tout éteindre", systemImage: "lightbulb.slash.fill") }
        }
        .displayName("Tout éteindre").description("Éteint toutes les lumières de la maison.")
    }
}

struct AmbianceChoice: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Ambiance"
    @Parameter(title: "Ambiance") var scene: SceneTarget?
}

struct AmbianceControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "ambiance", intent: AmbianceChoice.self) { c in
            ControlWidgetButton(action: SetAmbiance(c.scene)) { Label(c.scene?.name ?? "Ambiance", systemImage: "sparkles") }
        }
        .displayName("Ambiance").description("Active une de tes ambiances.").promptsForUserConfiguration()
    }
}

struct SetAmbiance: AppIntent {
    static let title: LocalizedStringResource = "Activer l'ambiance choisie"
    static let isDiscoverable = false
    @Parameter(title: "Ambiance") var id: String?
    init() {}
    init(_ s: SceneTarget?) { id = s?.id }
    func perform() async throws -> some IntentResult {
        if let id { try await Remote.call("scene", "turn_on", id) }
        return .result()
    }
}

/// Sans les volets : ces boutons marchent aussi téléphone verrouillé.
struct ControlTarget: AppEntity {
    let id: String
    let name: String
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Appareil"
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    static let defaultQuery = ControlTargetQuery()
}
struct ControlTargetQuery: EntityStringQuery {
    private func all() async throws -> [ControlTarget] { try await Remote.states(["light", "switch", "fan", "vacuum", "humidifier"]).map { ControlTarget(id: $0.id, name: $0.name) } }
    func entities(for ids: [String]) async throws -> [ControlTarget] { try await all().filter { ids.contains($0.id) } }
    func entities(matching s: String) async throws -> [ControlTarget] { try await all().filter { $0.name.localizedStandardContains(s) } }
    func suggestedEntities() async throws -> [ControlTarget] { try await all() }
}

struct DeviceChoice: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Appareil"
    @Parameter(title: "Appareil") var target: ControlTarget?
}

struct DeviceControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "appareil", provider: Provider()) { v in
            ControlWidgetToggle(v.name, isOn: v.on, action: SetDevice(v.id)) { on in Label(on ? "Allumé" : "Éteint", systemImage: v.symbol) }.tint(.orange)
        }
        .displayName("Appareil").description("Allume ou éteint un appareil.").promptsForUserConfiguration()
    }

    struct Value { var id: String?, name = "Appareil", symbol = "power", on = false }
    struct Provider: AppIntentControlValueProvider {
        func previewValue(configuration c: DeviceChoice) -> Value { Value(id: c.target?.id, name: c.target?.name ?? "Appareil") }
        func currentValue(configuration c: DeviceChoice) async throws -> Value {
            guard let t = c.target else { return Value() }
            let s = try await Remote.client().rest("GET", "api/states/\(t.id)", nil)["state"].text
            let symbol = switch t.id.prefix(while: { $0 != "." }) { case "light": "lightbulb.fill"; case "fan": "fan.fill"; case "vacuum": "robotic.vacuum.fill"; case "humidifier": "humidifier.fill"; default: "powerplug.fill" }
            return Value(id: t.id, name: t.name, symbol: symbol, on: Snapshot.isOn(t.id, s))
        }
    }
}

struct SetDevice: SetValueIntent {
    static let title: LocalizedStringResource = "Changer l'appareil choisi"
    static let isDiscoverable = false
    @Parameter(title: "Appareil") var id: String?
    @Parameter(title: "Allumé") var value: Bool
    init() {}
    init(_ id: String?) { self.id = id }
    func perform() async throws -> some IntentResult {
        if let id { try await Remote.set(id, on: value) }
        return .result()
    }
}
