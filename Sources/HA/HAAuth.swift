import Foundation

enum HAError: LocalizedError, Equatable {
    case unreachable, badAddress, notHomeAssistant, wrongCredentials, sessionExpired, disconnected, timeout
    case server(String), http(Int)

    var errorDescription: String? {
        switch self {
        case .unreachable: "Home Assistant ne répond pas. Vérifie qu'il est allumé et que tu es sur le bon Wi-Fi."
        case .badAddress: "Cette adresse n'est pas valable. Exemple : 192.168.1.20 ou http://192.168.1.20:8123"
        case .notHomeAssistant: "Il y a bien quelque chose à cette adresse, mais ce n'est pas Home Assistant."
        case .wrongCredentials: "Identifiant, mot de passe ou code incorrect. Oublié ? Sur un appareil déjà connecté, ouvre les réglages de HestiaVestia : « Ton compte »."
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
    /// Identifiant du serveur annoncé sur le Wi-Fi : permet de le retrouver si sa box lui donne une autre adresse.
    var serverID: String?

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

    /// Les adresses à essayer. Home Assistant OS écoute sur le port 80, les autres installations sur le 8123.
    static func candidates(_ raw: String) -> [URL] {
        guard let u = parse(raw), var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return [] }
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard URLComponents(string: t.contains("://") ? t : "http://" + t)?.port == nil else {
            // Home Assistant OS ferme le 8123 une fois le compte créé : une ancienne adresse mène alors au port 80.
            guard c.scheme == "http", c.port == 8123 else { return [u] }
            c.port = nil
            return [u, c.url].compactMap { $0 }
        }
        c.port = c.scheme == "http" ? nil : 8123
        return [u, c.url].compactMap { $0 }
    }

    /// Adresse de base d'une page, sans chemin ni port par défaut.
    static func origin(_ u: URL) -> URL? {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false), c.host != nil else { return nil }
        c.path = ""; c.query = nil; c.fragment = nil; c.user = nil; c.password = nil
        if (c.scheme == "http" && c.port == 80) || (c.scheme == "https" && c.port == 443) { c.port = nil }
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

    /// Ce qu'on trouve à une adresse.
    enum Found: Equatable, Sendable {
        case ready(URL)
        /// Serveur neuf : il attend la création du premier compte.
        case new(URL)
        /// Home Assistant OS démarre ou s'installe encore.
        case starting(URL)
        var url: URL { switch self { case .ready(let u), .new(let u), .starting(let u): u } }
    }

    /// Cherche Home Assistant à cette adresse et suit ses redirections (le port 8123 renvoie souvent vers le 80).
    static func find(_ raw: String) async throws -> Found {
        let list = HAAddress.candidates(raw)
        guard !list.isEmpty else { throw HAError.badAddress }
        return try await withThrowingTaskGroup(of: Result<Found, HAError>.self) { g in
            for u in list { g.addTask { do { return .success(try await HALogin(base: u).probe()) } catch { return .failure(error as? HAError ?? .unreachable) } } }
            var last = HAError.unreachable
            while let r = try await g.next() {
                switch r {
                case .success(let f): g.cancelAll(); return f
                case .failure(let e): if last == .unreachable { last = e }
                }
            }
            throw last
        }
    }

    func probe() async throws -> Found {
        let (d, r) = try await Self.fetch(URLRequest(url: base.appending(path: "auth/providers")))
        let real = r.url.flatMap(HAAddress.origin) ?? base
        let json = (try? JSON(data: d)) ?? .null
        // Un serveur neuf, sans compte, répond 400 avec « onboarding_required ».
        if json["code"].string == "onboarding_required" { return .new(real) }
        if r.statusCode == 200, !(json["providers"].array + json.array).isEmpty { return .ready(real) }
        // Pendant l'installation, seule la page d'attente du superviseur répond.
        let (j, code) = try await Self.perform(URLRequest(url: real.appending(path: "supervisor-api/jobs/info")))
        if code == 200, j["result"].string == "ok" { return .starting(real) }
        throw HAError.notHomeAssistant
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
            // Une mise en route interrompue (compte créé, étapes suivantes sautées) se termine ici.
            await HASetup(base: base).finish(access: t.access)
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
        let (d, r) = try await fetch(q)
        return ((try? JSON(data: d)) ?? .null, r.statusCode)
    }

    static func fetch(_ q: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (d, r) = try await session.data(for: q)
            guard let r = r as? HTTPURLResponse else { throw HAError.notHomeAssistant }
            return (d, r)
        } catch let e as HAError { throw e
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
