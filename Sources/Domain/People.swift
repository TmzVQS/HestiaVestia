import Foundation

/// Une personne de la maison et son compte.
struct Member: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let userID: String?
    var username: String?
    var admin = false, owner = false, homeOnly = false
    var role: String { owner ? "Propriétaire" : userID == nil ? "Sans compte" : admin ? "Peut tout régler" : "Peut commander" }
}

extension Home {
    func members() async throws -> [Member] {
        async let p = backend.send("person/list"); async let u = backend.send("config/auth/list")
        let (persons, users) = try await (p, u)
        var accounts = Dictionary(users.array.filter { $0["system_generated"].bool != true }.compactMap { x in x["id"].string.map { ($0, x) } }, uniquingKeysWith: { $1 })
        func member(_ id: String, _ name: String, _ x: JSON?) -> Member {
            Member(id: id, name: name, userID: x?["id"].string, username: x?["username"].string, admin: x?["group_ids"].strings.contains("system-admin") ?? false, owner: x?["is_owner"].bool ?? false, homeOnly: x?["local_only"].bool ?? false)
        }
        var out = (persons["storage"].array + persons["config"].array).compactMap { p in p["id"].string.map { member($0, p["name"].text, p["user_id"].string.flatMap { accounts.removeValue(forKey: $0) }) } }
        out += accounts.values.map { member("compte." + $0["id"].text, $0["name"].text, $0) }
        return out.sorted { ($0.owner ? 0 : 1, $0.name) < ($1.owner ? 0 : 1, $1.name) }
    }

    /// Crée le compte et la personne. Le mot de passe est tiré au hasard et n'est gardé nulle part : la personne entre avec un QR code.
    func invite(_ name: String, admin: Bool, homeOnly: Bool, local: URL) async throws -> Credentials {
        let taken = Set(try await backend.send("config/auth/list").array.compactMap { $0["username"].string })
        let base = Self.slug(name)
        let user = ([base] + (2...99).map { "\(base)\($0)" }).first { !taken.contains($0) } ?? base + UUID().uuidString.prefix(4).lowercased()
        let made = try await backend.send("config/auth/create", ["name": .string(name), "group_ids": [.string(admin ? "system-admin" : "system-users")], "local_only": .bool(homeOnly)])
        guard let id = made["user"]["id"].string else { throw HAError.server("Le compte n'a pas été créé.") }
        do {
            let secret = Self.secret()
            _ = try await backend.send("config/auth_provider/homeassistant/create", ["user_id": .string(id), "username": .string(user), "password": .string(secret)])
            _ = try await backend.send("person/create", ["name": .string(name), "user_id": .string(id), "device_trackers": []])
            return try await enter(user, secret, local)
        } catch {
            // Rien à moitié : un compte sans personne ne servirait à rien.
            _ = try? await backend.send("config/auth/delete", ["user_id": .string(id)])
            throw error
        }
    }

    /// Un nouveau code pour quelqu'un qui a changé de téléphone. Son mot de passe est remplacé.
    func reinvite(_ m: Member, local: URL) async throws -> Credentials {
        guard let id = m.userID, let user = m.username else { throw HAError.server("Cette personne n'a pas de compte.") }
        let secret = Self.secret()
        _ = try await backend.send("config/auth_provider/homeassistant/admin_change_password", ["user_id": .string(id), "password": .string(secret)])
        return try await enter(user, secret, local)
    }

    private func enter(_ user: String, _ secret: String, _ local: URL) async throws -> Credentials {
        guard case .done(let c) = try await HALogin(base: local).start(user: user, password: secret) else { throw HAError.server("Le compte demande une double vérification.") }
        return c
    }

    func setRights(_ m: Member, admin: Bool, homeOnly: Bool) async throws {
        guard let id = m.userID, !m.owner else { return }
        _ = try await backend.send("config/auth/update", ["user_id": .string(id), "group_ids": [.string(admin ? "system-admin" : "system-users")], "local_only": .bool(homeOnly)])
    }

    func remove(_ m: Member) async throws {
        guard !m.owner, m.userID != userID else { throw HAError.server("Ce compte ne peut pas être retiré.") }
        if let id = m.userID { _ = try await backend.send("config/auth/delete", ["user_id": .string(id)]) }
        if !m.id.hasPrefix("compte.") { _ = try await backend.send("person/delete", ["person_id": .string(m.id)]) }
    }

    nonisolated static func slug(_ s: String) -> String {
        let t = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Labels.fr).lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return t.isEmpty ? "invite" : t
    }
    private static func secret() -> String {
        let a = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        return String((0..<28).map { _ in a.randomElement()! })
    }
}
