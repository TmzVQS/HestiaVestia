import Foundation

enum ConnectionStatus: Equatable, Sendable {
    case connecting, online(remote: Bool, version: String), offline(HAError)
    var isOnline: Bool { if case .online = self { true } else { false } }
}

/// Le serveur vu par l'app : le vrai Home Assistant, ou la maison de démonstration.
protocol HABackend: AnyObject, Sendable {
    var isDemo: Bool { get }
    func start(status: @escaping @Sendable (ConnectionStatus) async -> Void) async
    func stop() async
    /// Force une vérification tout de suite (retour au premier plan, changement de réseau).
    func wake() async
    func send(_ type: String, _ fields: [String: JSON]) async throws -> JSON
    /// Pour ce qui dure : installations et mises à jour.
    func send(_ type: String, _ fields: [String: JSON], patience: Double) async throws -> JSON
    func subscribe(_ type: String, _ fields: [String: JSON], _ handler: @escaping @Sendable (JSON) async -> Void) async throws
    func rest(_ method: String, _ path: String, _ body: JSON?) async throws -> JSON
    func data(_ path: String) async throws -> Data
    /// Un gros fichier, écrit directement sur le disque.
    func download(_ path: String, to file: URL) async throws
}

extension HABackend {
    func download(_ path: String, to file: URL) async throws { try await data(path).write(to: file, options: .atomic) }
    func send(_ type: String, _ fields: [String: JSON], patience: Double) async throws -> JSON { try await send(type, fields) }
    func send(_ type: String) async throws -> JSON { try await send(type, [:]) }

    func callService(_ domain: String, _ service: String, _ data: [String: JSON] = [:], entities: [String]) async throws {
        var f: [String: JSON] = ["domain": .string(domain), "service": .string(service), "service_data": .object(data)]
        if !entities.isEmpty { f["target"] = ["entity_id": JSON(entities)] }
        _ = try await send("call_service", f)
    }
}
