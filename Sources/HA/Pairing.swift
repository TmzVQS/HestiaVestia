import Foundation

/// Connexion d'un autre appareil par QR code, sans taper de mot de passe.
/// Le code contient un accès provisoire : l'autre appareil s'en sert pour créer le sien, puis le provisoire est effacé.
struct Ticket: Codable, Equatable, Sendable {
    var u: URL
    var r: URL?
    var t: String
    private static let mark = "logis1."

    var text: String { Self.mark + ((try? JSONEncoder().encode(self)) ?? Data()).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }

    init(u: URL, r: URL?, t: String) { self.u = u; self.r = r; self.t = t }
    init?(text: String) {
        guard text.hasPrefix(Self.mark) else { return nil }
        var b = text.dropFirst(Self.mark.count).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b += String(repeating: "=", count: (4 - b.count % 4) % 4)
        guard let d = Data(base64Encoded: b), let v = try? JSONDecoder().decode(Ticket.self, from: d), ["http", "https"].contains(v.u.scheme), v.u.host() != nil else { return nil }
        self = v
    }
}

enum Pairing {
    // L'ancien nom de l'app, gardé : il sert à reconnaître les accès déjà donnés.
    static let device = "Logis · ", temporary = "Logis (code provisoire) "

    /// Prépare un code pour le compte de `backend`, et efface les anciens restés inutilisés.
    static func issue(_ backend: any HABackend, local: URL, remote: URL?) async throws -> Ticket {
        await clear(backend)
        let t = try await backend.send("auth/long_lived_access_token", ["lifespan": 1, "client_name": .string(temporary + UUID().uuidString.prefix(8))])
        guard let token = t.string else { throw HAError.server("Home Assistant n'a pas donné d'accès provisoire.") }
        return Ticket(u: local, r: remote, t: token)
    }

    static func clear(_ backend: any HABackend) async {
        for x in (try? await backend.send("auth/refresh_tokens"))?.array ?? [] where x["client_name"].text.hasPrefix(temporary) {
            if let id = x["id"].string { _ = try? await backend.send("auth/delete_refresh_token", ["refresh_token_id": .string(id)]) }
        }
    }

    /// Les appareils déjà reliés par un code : identifiant → nom.
    static func paired(_ backend: any HABackend) async throws -> [String: String] {
        Dictionary(try await backend.send("auth/refresh_tokens").array.compactMap { x in
            guard let id = x["id"].string, x["client_name"].text.hasPrefix(device) else { return nil }
            return (id, String(x["client_name"].text.dropFirst(device.count).prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces))
        }, uniquingKeysWith: { $1 })
    }

    /// Sur l'appareil qui a lu le code.
    static func redeem(_ t: Ticket, name: String) async throws -> Credentials {
        var c = Credentials(localURL: t.u, remoteURL: t.r, clientID: t.u.absoluteString + "/", longLivedToken: t.t)
        let label = "\(device)\(name) (\(UUID().uuidString.prefix(4)))"
        do {
            // L'accès de cet appareil ne se voit nulle part et se retire depuis les réglages.
            c.longLivedToken = try await HAClient.once(c) { try await $0.send("auth/long_lived_access_token", ["lifespan": 3650, "client_name": .string(label)]).string }
        } catch HAError.sessionExpired { throw HAError.server("Ce code ne marche plus. Affiches-en un nouveau.") }
        guard c.longLivedToken != nil else { throw HAError.sessionExpired }
        return c
    }

    /// À la déconnexion : l'accès créé par un code est effacé du serveur. Un jeton collé à la main reste.
    static func forget(_ c: Credentials) async {
        _ = try? await HAClient.once(c) { b in
            guard let x = try await b.send("auth/refresh_tokens").array.first(where: { $0["is_current"].bool == true }), x["client_name"].text.hasPrefix(device), let id = x["id"].string else { return }
            _ = try? await b.send("auth/delete_refresh_token", ["refresh_token_id": .string(id)])
        }
    }
}
