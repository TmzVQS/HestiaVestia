import Foundation

/// Mise en route d'un serveur neuf, avec les mêmes étapes que la page d'accueil de Home Assistant.
struct HASetup: Sendable {
    let base: URL
    private var clientID: String { base.absoluteString + "/" }

    enum Phase: Equatable, Sendable { case silent, installing(Double?), needsAccount(URL), ready(URL), problem(String) }

    init(base: URL) { self.base = base }

    /// Où en est l'installation, sans avoir de compte.
    func phase() async -> Phase {
        guard let f = try? await HALogin(base: base).probe() else { return .silent }
        switch f {
        case .ready(let u): return .ready(u)
        case .new(let u): return .needsAccount(u)
        case .starting(let u):
            func get(_ p: String) async -> JSON { (try? await HALogin.perform(URLRequest(url: u.appending(path: "supervisor-api/\(p)/info"))))?.0["data"] ?? .null }
            let issues = await get("resolution")["issues"].array.compactMap { $0["type"].string }
            if issues.contains("free_space") { return .problem("Le disque du serveur est plein.") }
            if await get("network")["host_internet"].bool == false { return .problem("Le serveur n'a pas accès à Internet.") }
            return .installing(await get("jobs")["jobs"].array.first { $0["name"].string == "home_assistant_core_install" }?["progress"].double.map { $0 / 100 })
        }
    }

    func createOwner(name: String, user: String, password: String) async throws -> Credentials {
        let (r, code) = try await post("api/onboarding/users", ["client_id": .string(clientID), "name": .string(name), "username": .string(user), "password": .string(password), "language": "fr"])
        guard code == 200, let auth = r["auth_code"].string else {
            throw code == 403 ? HAError.server("Un compte existe déjà sur ce serveur. Connecte-toi avec lui.") : r["message"].string.map { HAError.server($0) } ?? HAError.http(code)
        }
        let t = try await HALogin.token(base, ["grant_type": "authorization_code", "code": auth, "client_id": clientID])
        guard let refresh = t.refresh else { throw HAError.sessionExpired }
        await finish(access: t.access)
        return Credentials(localURL: base, clientID: clientID, refreshToken: refresh)
    }

    /// Termine les étapes restantes. Le partage de statistiques reste désactivé.
    func finish(access: String) async {
        guard let (r, code) = try? await HALogin.perform(URLRequest(url: base.appending(path: "api/onboarding"))), code == 200 else { return }
        for s in r.array where s["done"].bool == false {
            guard let step = s["step"].string, step != "user" else { continue }
            _ = try? await post("api/onboarding/\(step)", step == "integration" ? ["client_id": .string(clientID), "redirect_uri": .string(clientID)] : [:], access)
        }
    }

    private func post(_ path: String, _ body: JSON, _ access: String? = nil) async throws -> (JSON, Int) {
        var q = URLRequest(url: base.appending(path: path))
        q.httpMethod = "POST"
        // Créer le premier compte et préparer les composants prend parfois une bonne minute.
        q.timeoutInterval = 120
        q.httpBody = try body.data()
        q.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let access { q.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization") }
        return try await HALogin.perform(q)
    }
}
