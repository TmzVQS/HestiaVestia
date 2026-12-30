import Foundation

enum HAError: LocalizedError, Equatable {
    case unreachable, badAddress, notHomeAssistant, wrongCredentials, sessionExpired, disconnected, timeout
    case server(String), http(Int)

    var errorDescription: String? {
        switch self {
        case .unreachable: "Home Assistant ne répond pas. Vérifie qu'il est allumé et que tu es sur le bon Wi-Fi."
        case .badAddress: "Cette adresse n'est pas valable. Exemple : 192.168.1.20 ou http://192.168.1.20:8123"
        case .notHomeAssistant: "Il y a bien quelque chose à cette adresse, mais ce n'est pas Home Assistant."
        case .wrongCredentials: "Identifiant, mot de passe ou code incorrect."
        case .sessionExpired: "La session a expiré. Reconnecte-toi."
        case .disconnected: "La connexion à Home Assistant est coupée."
        case .timeout: "Home Assistant met trop de temps à répondre."
        case .server(let m): m
        case .http(401), .http(403): "Ton compte Home Assistant n'a pas le droit de faire ça. Il faut un compte administrateur."
        case .http(404): "Introuvable dans Home Assistant."
        case .http(let c): "Home Assistant a répondu par une erreur (\(c))."
        }
    }
}

/// Ce qu'il faut pour retrouver la maison au prochain lancement.
struct Credentials: Codable, Equatable, Sendable {
    var localURL: URL
    var remoteURL: URL?
    var clientID: String
    var refreshToken: String?
    var longLivedToken: String?

    /// L'adresse de la maison d'abord, puis celle de l'extérieur.
    var urls: [URL] { [localURL] + (remoteURL.map { [$0] } ?? []) }
}

enum HAAddress {
    /// Accepte « 192.168.1.20 », « maison.local:8123 », « https://… » et complète le reste.
    static func parse(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        let hasScheme = s.contains("://")
        if !hasScheme { s = "http://" + s }
        guard var c = URLComponents(string: s), let host = c.host, !host.isEmpty,
              c.scheme == "http" || c.scheme == "https" else { return nil }
        // Sans port : 8123 en http. En https, c'est en général un nom de domaine sur le port 443.
        if c.port == nil && c.scheme == "http" { c.port = 8123 }
        c.path = ""; c.query = nil; c.fragment = nil; c.user = nil; c.password = nil
        return c.url
    }
}

/// Connexion par identifiant et mot de passe, avec les routes que la page de connexion de Home Assistant utilise.
struct HALogin: Sendable {
    enum Step: Equatable { case code(flow: String), done(Credentials) }
    let base: URL
    var clientID: String { base.absoluteString + "/" }

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        return URLSession(configuration: c)
    }()

    /// Vérifie que l'adresse mène à un Home Assistant.
    func check() async throws {
        let (json, code) = try await call("GET", "auth/providers")
        // Un serveur neuf, sans compte, répond 400 avec « onboarding_required ».
        if json["code"].string == "onboarding_required" {
            throw HAError.server("Home Assistant est installé, mais pas encore configuré. Ouvre \(base.absoluteString) dans un navigateur pour créer ton compte, puis reviens ici.")
        }
        guard code == 200, !(json["providers"].array + json.array).isEmpty else { throw HAError.notHomeAssistant }
    }

    func start(user: String, password: String) async throws -> Step {
        let (flow, code) = try await call("POST", "auth/login_flow", [
            "client_id": .string(clientID), "redirect_uri": .string(clientID), "handler": ["homeassistant", .null]])
        guard code == 200, let id = flow["flow_id"].string else {
            throw flow["message"].string.map { HAError.server($0) } ?? HAError.http(code)
        }
        return try await advance(id, ["username": .string(user), "password": .string(password)])
    }

    func submit(code: String, flow: String) async throws -> Step { try await advance(flow, ["code": .string(code)]) }

    private func advance(_ flow: String, _ fields: [String: JSON]) async throws -> Step {
        var body = fields
        body["client_id"] = .string(clientID)
        let (r, status) = try await call("POST", "auth/login_flow/\(flow)", .object(body))
        guard status == 200 else { throw r["message"].string.map { HAError.server($0) } ?? HAError.http(status) }
        if r["type"].string == "create_entry", let code = r["result"].string {
            let t = try await Self.token(base, ["grant_type": "authorization_code", "code": code, "client_id": clientID])
            guard let refresh = t.refresh else { throw HAError.sessionExpired }
            return .done(Credentials(localURL: base, clientID: clientID, refreshToken: refresh))
        }
        if !r["errors"].object.isEmpty { throw HAError.wrongCredentials }
        if r["step_id"].string == "mfa" { return .code(flow: flow) }
        if r["type"].string == "abort" { throw HAError.wrongCredentials }
        throw HAError.server("Ce mode de connexion n'est pas pris en charge. Utilise un jeton d'accès.")
    }

    struct Token: Sendable { var access: String; var refresh: String?; var expires: Date }

    static func token(_ base: URL, _ form: [String: String]) async throws -> Token {
        var q = URLRequest(url: base.appending(path: "auth/token"))
        q.httpMethod = "POST"
        q.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        q.httpBody = Data(formEncode(form).utf8)
        let (json, code) = try await perform(q)
        guard code == 200, let access = json["access_token"].string else {
            // 400/403 : jeton révoqué ou inconnu. Toute autre réponse est une panne passagère.
            throw (code == 400 || code == 403) ? HAError.sessionExpired : HAError.http(code)
        }
        return Token(access: access, refresh: json["refresh_token"].string,
                     expires: Date().addingTimeInterval((json["expires_in"].double ?? 1800) - 60))
    }

    static func revoke(_ c: Credentials, base: URL) async {
        guard let r = c.refreshToken else { return }
        var q = URLRequest(url: base.appending(path: "auth/revoke"))
        q.httpMethod = "POST"
        q.httpBody = Data(formEncode(["token": r]).utf8)
        q.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        _ = try? await perform(q)
    }

    static func formEncode(_ f: [String: String]) -> String {
        var ok = CharacterSet.alphanumerics
        ok.insert(charactersIn: "-._~")
        return f.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: ok) ?? "")" }.joined(separator: "&")
    }

    static func perform(_ q: URLRequest) async throws -> (JSON, Int) {
        do {
            let (d, r) = try await session.data(for: q)
            return ((try? JSON(data: d)) ?? .null, (r as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let e as URLError where e.code == .cancelled { throw CancellationError()
        } catch { throw HAError.unreachable }
    }

    private func call(_ method: String, _ path: String, _ body: JSON? = nil) async throws -> (JSON, Int) {
        var q = URLRequest(url: base.appending(path: path))
        q.httpMethod = method
        if let body {
            q.httpBody = try body.data()
            q.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return try await Self.perform(q)
    }
}
