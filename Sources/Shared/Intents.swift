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

extension Remote {
    static func set(_ id: String, on: Bool) async throws {
        let features = on && Quick.domain(id) == "alarm_control_panel" ? try await client().rest("GET", "api/states/\(id)", nil)["attributes"]["supported_features"].int : nil
        try await call(Quick.domain(id), Quick.service(id, on: on, features: features), id)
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
        try await Remote.set(target.id, on: action == .on)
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
