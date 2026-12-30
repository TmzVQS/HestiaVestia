import AppIntents

/// Siri et l'app Raccourcis. Chaque action ouvre sa propre connexion, même si HestiaVestia est fermée.
enum Remote {
    static func client() throws -> HAClient {
        guard let c = Vault.load(Credentials.self, "session") else { throw IntentError.signedOut }
        return HAClient(c)
    }
    static func states(_ domains: Set<String>) async throws -> [Target] {
        try await client().rest("GET", "api/states", nil).array.compactMap { s in
            guard let id = s["entity_id"].string, domains.contains(String(id.prefix { $0 != "." })) else { return nil }
            return Target(id: id, name: s["attributes"]["friendly_name"].string ?? id)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    static func call(_ domain: String, _ service: String, _ id: String) async throws {
        _ = try await client().rest("POST", "api/services/\(domain)/\(service)", ["entity_id": .string(id)])
    }
}

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case signedOut
    var localizedStringResource: LocalizedStringResource { "Ouvre HestiaVestia et connecte-toi d'abord." }
}

struct Target: AppEntity {
    let id: String
    let name: String
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Appareil"
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    static let defaultQuery = TargetQuery()
}
struct TargetQuery: EntityStringQuery {
    static let domains: Set<String> = ["light", "switch", "fan", "vacuum", "cover"]
    func entities(for ids: [String]) async throws -> [Target] { try await Remote.states(Self.domains).filter { ids.contains($0.id) } }
    func entities(matching s: String) async throws -> [Target] { try await Remote.states(Self.domains).filter { $0.name.localizedStandardContains(s) } }
    func suggestedEntities() async throws -> [Target] { try await Remote.states(Self.domains) }
}

struct SceneTarget: AppEntity {
    let id: String
    let name: String
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Ambiance"
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    static let defaultQuery = SceneQuery()
}
struct SceneQuery: EntityStringQuery {
    private func all() async throws -> [SceneTarget] { try await Remote.states(["scene"]).map { SceneTarget(id: $0.id, name: $0.name) } }
    func entities(for ids: [String]) async throws -> [SceneTarget] { try await all().filter { ids.contains($0.id) } }
    func entities(matching s: String) async throws -> [SceneTarget] { try await all().filter { $0.name.localizedStandardContains(s) } }
    func suggestedEntities() async throws -> [SceneTarget] { try await all() }
}

enum PowerChoice: String, AppEnum {
    case on, off
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "État"
    static let caseDisplayRepresentations: [PowerChoice: DisplayRepresentation] = [.on: "Allumer", .off: "Éteindre"]
}

struct SetPowerIntent: AppIntent {
    static let title: LocalizedStringResource = "Allumer ou éteindre un appareil"
    @Parameter(title: "Action", default: .on) var action: PowerChoice
    @Parameter(title: "Appareil") var target: Target
    static var parameterSummary: some ParameterSummary { Summary("\(\.$action) \(\.$target)") }
    func perform() async throws -> some IntentResult {
        let d = String(target.id.prefix { $0 != "." }), on = action == .on
        let s = switch d { case "vacuum": on ? "start" : "return_to_base"; case "cover": on ? "open_cover" : "close_cover"; default: on ? "turn_on" : "turn_off" }
        try await Remote.call(d, s, target.id)
        return .result()
    }
}

struct RunAmbianceIntent: AppIntent {
    static let title: LocalizedStringResource = "Activer une ambiance"
    @Parameter(title: "Ambiance") var scene: SceneTarget
    static var parameterSummary: some ParameterSummary { Summary("Activer \(\.$scene)") }
    func perform() async throws -> some IntentResult { try await Remote.call("scene", "turn_on", scene.id); return .result() }
}

struct AllOffIntent: AppIntent {
    static let title: LocalizedStringResource = "Éteindre toutes les lumières"
    func perform() async throws -> some IntentResult { try await Remote.call("light", "turn_off", "all"); return .result() }
}

struct HestiaVestiaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AllOffIntent(), phrases: ["Éteins tout avec \(.applicationName)", "Éteins les lumières avec \(.applicationName)"], shortTitle: "Tout éteindre", systemImageName: "lightbulb.slash")
        AppShortcut(intent: RunAmbianceIntent(), phrases: ["Active une ambiance avec \(.applicationName)", "Active \(\.$scene) avec \(.applicationName)"], shortTitle: "Ambiance", systemImageName: "sparkles")
        AppShortcut(intent: SetPowerIntent(), phrases: ["Commande un appareil avec \(.applicationName)"], shortTitle: "Appareil", systemImageName: "power")
    }
}
