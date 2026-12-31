import Foundation
import Network

/// Connexion WebSocket à Home Assistant : se reconnecte seule et bascule entre l'adresse locale et l'adresse externe.
actor HAClient: HABackend {
    nonisolated let isDemo = false
    private var credentials: Credentials
    private var token: HALogin.Token?
    private var refreshing: [URL: Task<HALogin.Token, Error>] = [:]
    private var base: URL?
    private var socket: URLSessionWebSocketTask?
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<JSON, Error>] = [:]
    private var handlers: [Int: @Sendable (JSON) async -> Void] = [:]
    private var loop: Task<Void, Never>?
    private var sleeper: Task<Void, Never>?
    private var status: (@Sendable (ConnectionStatus) async -> Void)?
    private var monitor: NWPathMonitor?
    private var lastPath: String?
    /// Vrai entre une coupure et la fin du premier essai de reconnexion.
    private var recovering = false
    private var failures = 0
    /// L'essai de connexion en cours, et son début : iOS peut geler l'app au milieu, et la réponse n'arrivera plus jamais.
    private var attempt: (task: Task<Opened, Error>, since: ContinuousClock.Instant)?
    private var hurry = false
    private typealias Opened = (socket: URLSessionWebSocketTask, version: String, url: URL)
    /// Un serveur mis à jour peut changer de port et rediriger l'ancien : adresse enregistrée → adresse réelle.
    private var moved: [URL: URL] = [:]

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    init(_ credentials: Credentials) { self.credentials = credentials }

    /// Nouvelle adresse extérieure ou identité retenue, sans couper la connexion.
    func adopt(_ c: Credentials) { credentials = c }

    // MARK: Cycle de vie

    func start(status: @escaping @Sendable (ConnectionStatus) async -> Void) {
        self.status = status
        guard loop == nil else { return }
        loop = Task { await run() }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] p in
            let key = "\(p.status)|" + p.availableInterfaces.map(\.name).joined(separator: ",")
            Task { await self?.pathChanged(key) }
        }
        m.start(queue: .global(qos: .utility))
        monitor = m
    }

    func stop() {
        loop?.cancel(); loop = nil
        sleeper?.cancel()
        monitor?.cancel(); monitor = nil
        close(.disconnected)
    }

    private func pathChanged(_ key: String) async {
        defer { lastPath = key }
        if let lastPath, lastPath != key { await wake() }
    }

    func wake() async {
        sleeper?.cancel()
        failures = 0
        guard socket != nil else {
            // Un essai commencé avant une mise en veille ne répondra plus : on en refait un tout de suite.
            if let a = attempt, .now - a.since > .seconds(4) {
                hurry = true
                refreshing.values.forEach { $0.cancel() }; refreshing = [:]
                a.task.cancel()
            }
            return
        }
        do { _ = try await send("ping", [:], timeout: 4) } catch { close(.disconnected) }
    }

    #if DEBUG
    func dropForTests() { socket?.cancel(with: .goingAway, reason: nil) }
    #endif

    private func run() async {
        failures = 0
        while !Task.isCancelled {
            await status?(.connecting)
            var opened: ContinuousClock.Instant?
            do {
                let t = Task { try await open() }
                attempt = (t, .now)
                defer { attempt = nil }
                let (s, version, url) = try await withTaskCancellationHandler { try await t.value } onCancel: { t.cancel() }
                attempt = nil
                socket = s; base = url; nextID = 1; failures = 0; recovering = false; opened = .now
                // La lecture doit déjà tourner quand l'app envoie ses premières demandes.
                let reader = Task { do { try await self.read(s) } catch { self.lost(s); throw error } }
                await status?(.online(remote: url == credentials.remoteURL.map(real), version: version))
                try await withTaskCancellationHandler { try await reader.value } onCancel: { reader.cancel() }
            } catch {
                close(.disconnected)
                if Task.isCancelled { return }
                let e = (error as? HAError) ?? .disconnected
                await status?(.offline(e))
                if e == .sessionExpired { recovering = false; loop = nil; return }
                // Une connexion qui marchait (iOS la ferme dès que l'app passe en arrière-plan) se rouvre sans attendre.
                recovering = opened.map { .now - $0 > .seconds(3) } ?? false
                if recovering { continue }
                if hurry { hurry = false; continue }
                failures += 1
            }
            let delay = min(pow(1.7, Double(failures)), 30)
            let nap = Task { _ = try? await Task.sleep(for: .seconds(delay)) }
            sleeper = nap
            await nap.value
        }
    }

    /// Coupure pendant le chargement : les demandes en attente échouent tout de suite, au lieu de patienter 25 s chacune.
    private func lost(_ s: URLSessionWebSocketTask) { if socket === s { close(.disconnected) } }

    private func close(_ e: HAError) {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        let waiting = pending
        pending = [:]; handlers = [:]
        waiting.values.forEach { $0.resume(throwing: e) }
    }

    /// Les deux adresses sont essayées presque ensemble : la première qui répond gagne, avec un peu d'avance pour celle de la maison.
    private func open() async throws -> Opened {
        // Après une heure en veille, les connexions gardées sont mortes sans le dire : on en ouvre de nouvelles.
        await session.flush()
        await HALogin.session.flush()
        let local = real(credentials.localURL), remote = credentials.remoteURL.map(real)
        let lead = Task { _ = try? await Task.sleep(for: .seconds(1.5)) }
        defer { lead.cancel() }
        return try await withThrowingTaskGroup(of: Result<Opened, HAError>.self) { g in
            g.addTask { let r = await self.tryOpen(local); if case .failure = r { lead.cancel() }; return r }
            if let remote, remote != local { g.addTask { await lead.value; return Task.isCancelled ? .failure(.disconnected) : await self.tryOpen(remote) } }
            var won: Opened?, last: HAError?
            while let r = try await g.next() {
                switch r {
                case .success(let o):
                    if won == nil { won = o; lead.cancel(); g.cancelAll() } else { o.socket.cancel(with: .goingAway, reason: nil) }
                // Ailleurs, un autre serveur peut répondre à l'adresse de la maison : « session expirée » ne compte que si rien d'autre ne marche.
                case .failure(let e): if last != .sessionExpired { last = e }
                }
            }
            if let won {
                if Task.isCancelled { won.socket.cancel(with: .goingAway, reason: nil); throw CancellationError() }
                return won
            }
            throw last ?? .unreachable
        }
    }

    private func tryOpen(_ url: URL) async -> Result<Opened, HAError> {
        do {
            let access = try await accessToken(url)
            var c = URLComponents(url: url.appending(path: "api/websocket"), resolvingAgainstBaseURL: false)!
            c.scheme = url.scheme == "https" ? "wss" : "ws"
            let s = session.webSocketTask(with: c.url!)
            s.maximumMessageSize = 64 << 20
            s.resume()
            do {
                let version = try await Self.withTimeout(8) { () -> String in
                    guard try await Self.receive(s)["type"].string == "auth_required" else { throw HAError.notHomeAssistant }
                    try await s.send(.string(String(decoding: JSON.object(["type": "auth", "access_token": .string(access)]).data(), as: UTF8.self)))
                    let r = try await Self.receive(s)
                    guard r["type"].string == "auth_ok" else { throw HAError.sessionExpired }
                    return r["ha_version"].string ?? ""
                }
                return .success((s, version, url))
            } catch {
                s.cancel(with: .goingAway, reason: nil)
                if error as? HAError == .sessionExpired, credentials.longLivedToken == nil, token != nil {
                    // Jeton d'accès refusé alors qu'il semblait valable : on en redemande un au prochain essai.
                    token = nil
                    return .failure(.disconnected)
                }
                throw error
            }
        } catch {
            let e = error as? HAError ?? .unreachable
            if e != .sessionExpired, !Task.isCancelled { Task { await learn(url) } }
            return .failure(e)
        }
    }

    private func real(_ u: URL) -> URL { moved[u] ?? u }

    /// Après un échec, regarde si l'adresse redirige ailleurs. Le prochain essai utilisera la nouvelle.
    private func learn(_ url: URL) async {
        for u in credentials.urls where real(u) == url {
            if case .ready(let to)? = try? await HALogin.find(u.absoluteString), to != url { moved[u] = to }
        }
    }

    /// Loin de chez soi, l'adresse locale ne répond jamais : on le vérifie vite au lieu d'attendre l'échec complet.
    private func reachableFirst() async -> [URL] {
        let local = real(credentials.localURL)
        guard let remote = credentials.remoteURL.map(real) else { return [local] }
        var q = URLRequest(url: local.appending(path: "auth/providers"))
        q.timeoutInterval = 2.5
        let ok = ((try? await session.data(for: q))?.1 as? HTTPURLResponse)?.statusCode == 200
        return ok ? [local, remote] : [remote, local]
    }

    private static func receive(_ s: URLSessionWebSocketTask) async throws -> JSON {
        // Sans cela, attendre une connexion morte ne s'interrompt pas, et bloque tous les essais suivants.
        switch try await withTaskCancellationHandler(operation: { try await s.receive() }, onCancel: { s.cancel(with: .goingAway, reason: nil) }) {
        case .string(let t): try JSON(data: Data(t.utf8))
        case .data(let d): try JSON(data: d)
        @unknown default: .null
        }
    }

    private func read(_ s: URLSessionWebSocketTask) async throws {
        let heart = Task { [weak self] in
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(30))
                do { _ = try await self?.send("ping", [:], timeout: 10) } catch { s.cancel(with: .goingAway, reason: nil); return }
            }
        }
        defer { heart.cancel() }
        while !Task.isCancelled {
            let m: JSON
            do { m = try await Self.receive(s) } catch { throw HAError.disconnected }
            if case .array(let many) = m { for x in many { await handle(x) } } else { await handle(m) }
        }
    }

    private func handle(_ m: JSON) async {
        guard let id = m["id"].int else { return }
        switch m["type"].string {
        case "event": await handlers[id]?(m["event"])
        case "pong": pending.removeValue(forKey: id)?.resume(returning: .null)
        case "result":
            guard let c = pending.removeValue(forKey: id) else { return }
            if m["success"].bool == true { c.resume(returning: m["result"]) } else {
                handlers[id] = nil
                let code = m["error"]["code"].string
                c.resume(throwing: code == "unauthorized" ? HAError.http(403) : HAError.server(m["error"]["message"].string ?? "Erreur inconnue"))
            }
        default: break
        }
    }

    // MARK: Demandes

    func send(_ type: String, _ fields: [String: JSON]) async throws -> JSON { try await send(type, fields, timeout: 25) }

    func send(_ type: String, _ fields: [String: JSON], patience: Double) async throws -> JSON { try await send(type, fields, timeout: patience) }

    private func send(_ type: String, _ fields: [String: JSON], timeout: Double,
                      handler: (@Sendable (JSON) async -> Void)? = nil) async throws -> JSON {
        // Un bouton touché juste au retour dans l'app attend la reconnexion au lieu d'échouer.
        if type == "call_service" {
            for _ in 0..<50 where socket == nil && recovering && loop != nil { try await Task.sleep(for: .milliseconds(100)) }
        }
        guard let s = socket else { throw HAError.disconnected }
        let id = nextID
        nextID += 1
        var f = fields
        f["id"] = JSON(id); f["type"] = .string(type)
        let text = String(decoding: try JSON.object(f).data(), as: UTF8.self)
        if let handler { handlers[id] = handler }
        let limit = Task { [weak self] in
            try await Task.sleep(for: .seconds(timeout))
            await self?.expire(id)
        }
        defer { limit.cancel() }
        return try await withCheckedThrowingContinuation { c in
            pending[id] = c
            s.send(.string(text)) { [weak self] e in
                if e != nil { Task { await self?.fail(id, .disconnected) } }
            }
        }
    }

    private func expire(_ id: Int) { fail(id, .timeout) }
    private func fail(_ id: Int, _ e: HAError) { pending.removeValue(forKey: id)?.resume(throwing: e) }

    func subscribe(_ type: String, _ fields: [String: JSON], _ handler: @escaping @Sendable (JSON) async -> Void) async throws {
        _ = try await send(type, fields, timeout: 25, handler: handler)
    }

    func rest(_ method: String, _ path: String, _ body: JSON?) async throws -> JSON {
        let (d, code) = try await request(method, path, body)
        let json = (try? JSON(data: d)) ?? .null
        guard (200..<300).contains(code) else {
            throw json["message"].string.map { HAError.server($0) } ?? HAError.http(code)
        }
        return json
    }

    func data(_ path: String) async throws -> Data {
        let (d, code) = try await request("GET", path, nil)
        guard code == 200 else { throw HAError.http(code) }
        return d
    }

    func download(_ path: String, to file: URL) async throws {
        guard let base else { throw HAError.disconnected }
        guard let full = URL(string: base.absoluteString + "/" + path) else { throw HAError.badAddress }
        var q = URLRequest(url: full)
        q.timeoutInterval = 120
        q.setValue("Bearer \(try await accessToken(base))", forHTTPHeaderField: "Authorization")
        let (tmp, r) = try await session.download(for: q)
        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { try? FileManager.default.removeItem(at: tmp); throw HAError.http(code) }
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: tmp, to: file)
    }

    /// Ouvre une connexion le temps d'un travail, puis la referme.
    static func once<T: Sendable>(_ c: Credentials, _ work: @Sendable (HAClient) async throws -> T) async throws -> T {
        let client = HAClient(c)
        let (states, feed) = AsyncStream.makeStream(of: ConnectionStatus.self)
        await client.start { feed.yield($0) }
        do {
            try await withTimeout(20) {
                for await s in states {
                    if s.isOnline { return }
                    if case .offline(let e) = s { throw e }
                }
                throw HAError.disconnected
            }
            let r = try await work(client)
            await client.stop()
            return r
        } catch { await client.stop(); throw error }
    }

    /// Envoi sans jeton (l'identifiant du webhook suffit) : marche aussi quand iOS réveille l'app quelques secondes.
    func webhook(_ id: String, _ body: JSON) async throws -> JSON {
        var last: Error = HAError.unreachable
        for url in await reachableFirst() {
            var q = URLRequest(url: url.appending(path: "api/webhook/\(id)"))
            q.httpMethod = "POST"
            q.timeoutInterval = 8
            q.httpBody = try body.data()
            q.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                let (d, r) = try await session.data(for: q)
                let code = (r as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(code) else { last = HAError.http(code); continue }
                return (try? JSON(data: d)) ?? .null
            } catch { last = HAError.unreachable }
        }
        throw last
    }

    private func request(_ method: String, _ path: String, _ body: JSON?) async throws -> (Data, Int) {
        var last: Error = HAError.unreachable
        // Hors connexion WebSocket (réveil en arrière-plan), on essaie chaque adresse.
        let urls = if socket != nil, let base { [base] } else { await reachableFirst() }
        for url in urls {
            do {
                guard let full = URL(string: url.absoluteString + (path.hasPrefix("/") ? path : "/" + path)) else { throw HAError.badAddress }
                var q = URLRequest(url: full)
                q.httpMethod = method
                q.setValue("Bearer \(try await accessToken(url))", forHTTPHeaderField: "Authorization")
                if let body {
                    q.httpBody = try body.data()
                    q.setValue("application/json", forHTTPHeaderField: "Content-Type")
                }
                let (d, r) = try await session.data(for: q)
                return (d, (r as? HTTPURLResponse)?.statusCode ?? 0)
            } catch let e as HAError { last = e
            } catch let e as URLError where e.code == .cancelled { throw CancellationError()
            } catch is CancellationError { throw CancellationError()
            } catch { last = HAError.unreachable }
        }
        throw last
    }

    private func accessToken(_ url: URL) async throws -> String {
        if let t = credentials.longLivedToken { return t }
        if let t = token, t.expires > Date() { return t.access }
        guard let r = credentials.refreshToken else { throw HAError.sessionExpired }
        // Une seule demande à la fois, même si plusieurs appels arrivent ensemble.
        if let t = refreshing[url] { return try await t.value.access }
        let id = credentials.clientID
        let t = Task { try await HALogin.token(url, ["grant_type": "refresh_token", "refresh_token": r, "client_id": id]) }
        refreshing[url] = t
        defer { if refreshing[url] == t { refreshing[url] = nil } }
        let v = try await withTaskCancellationHandler { try await t.value } onCancel: { t.cancel() }
        token = v
        return v.access
    }

    static func withTimeout<T: Sendable>(_ s: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { g in
            g.addTask { try await work() }
            g.addTask { try await Task.sleep(for: .seconds(s)); throw HAError.timeout }
            defer { g.cancelAll() }
            return try await g.next()!
        }
    }
}
