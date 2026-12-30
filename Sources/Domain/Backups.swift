import Foundation

/// Une sauvegarde gardée par Home Assistant.
struct Backup: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let date: Date
    let size: Int
    let automatic: Bool
    let version: String
    /// Où elle se trouve, et si elle est chiffrée à cet endroit.
    let agents: [String: Bool]
    let complete: Bool
    var agent: String? { agents.keys.sorted { ($0.hasSuffix(".local") ? 0 : 1, $0) < ($1.hasSuffix(".local") ? 0 : 1, $1) }.first }
    var locked: Bool { agent.flatMap { agents[$0] } ?? false }

    init?(_ j: JSON) {
        guard let i = j["backup_id"].string, let d = Dates.parse(j["date"].string) else { return nil }
        id = i; name = j["name"].text; date = d; automatic = j["with_automatic_settings"].bool ?? false
        version = j["homeassistant_version"].string ?? ""
        let a = j["agents"].object
        agents = a.mapValues { $0["protected"].bool ?? false }
        size = a.values.compactMap { $0["size"].int }.max() ?? 0
        complete = j["homeassistant_included"].bool != false && j["database_included"].bool != false && j["failed_agent_ids"].array.isEmpty && j["failed_addons"].array.isEmpty
    }
}

extension Home {
    struct BackupState: Equatable, Sendable { var list: [Backup] = []; var next: Date?; var busy = false; var agent = "backup.local"; var automatic = false }

    func backups() async throws -> BackupState {
        async let i = backend.send("backup/info", [:], patience: 60); async let a = backend.send("backup/agents/info"); async let c = backend.send("backup/config/info")
        let (info, agents, config) = try await (i, a, c)
        let ids = agents["agents"].array.compactMap { $0["agent_id"].string }
        let state = BackupState(list: info["backups"].array.compactMap(Backup.init).sorted { $0.date > $1.date }, next: Dates.parse(info["next_automatic_backup"].string),
                           busy: info["state"].string.map { $0 != "idle" } ?? false, agent: ids.first { $0.hasSuffix(".local") } ?? ids.first ?? "backup.local",
                           automatic: config["config"]["automatic_backups_configured"].bool == true && config["config"]["schedule"]["recurrence"].text != "never")
        return state
    }

    func note(_ s: BackupState) {
        let old = s.list.first.map { $0.date < Date().addingTimeInterval(-14 * 86_400) } ?? true
        if needsBackup != (!s.automatic && old) { needsBackup.toggle() }
    }

    /// Une sauvegarde complète chaque nuit ; les sept dernières sont gardées.
    /// Elle n'est pas chiffrée : une clé perdue la rendrait inutile, et elle ne quitte pas la maison.
    func setAutomaticBackups(_ on: Bool, agent: String) async throws {
        var make: [String: JSON] = ["agent_ids": [.string(agent)], "include_database": true, "include_all_addons": .bool(hasSupervisor), "password": .null]
        if hasSupervisor { make["include_folders"] = ["share", "ssl", "media", "addons/local"] }
        _ = try await backend.send("backup/config/update", ["create_backup": .object(make), "agents": .object([agent: ["protected": false]]), "retention": ["copies": 7, "days": .null],
                                                            "schedule": ["recurrence": .string(on ? "daily" : "never")], "automatic_backups_configured": .bool(on)])
    }

    /// Lance une sauvegarde complète et attend qu'elle soit finie.
    func backUp(name: String = "HestiaVestia") async throws -> Backup {
        let before = try await backups()
        guard !before.busy else { throw HAError.server("Une sauvegarde est déjà en cours.") }
        let known = Set(before.list.map(\.id))
        var f: [String: JSON] = ["agent_ids": [.string(before.agent)], "include_database": true, "include_homeassistant": true, "name": .string(name)]
        if hasSupervisor { f["include_all_addons"] = true; f["include_folders"] = ["share", "ssl", "media", "addons/local"] }
        _ = try await backend.send("backup/generate", f, patience: 120)
        let end = Date().addingTimeInterval(3600)
        var calm = 0
        while Date() < end {
            try await Task.sleep(for: .seconds(2))
            guard let s = try? await backups() else { continue }
            if let b = s.list.first(where: { !known.contains($0.id) }), !s.busy {
                guard b.complete else { throw HAError.server("La sauvegarde est incomplète. Vérifie la place libre sur le serveur.") }
                return b
            }
            calm = s.busy ? 0 : calm + 1
            if calm > 10 { throw HAError.server("La sauvegarde a échoué. Vérifie la place libre sur le serveur.") }
        }
        throw HAError.timeout
    }

    func delete(_ b: Backup) async throws {
        let r = try await backend.send("backup/delete", ["backup_id": .string(b.id)], patience: 60)
        if let e = r["agent_errors"].object.values.first?.string { throw HAError.server(e) }
    }

    func download(_ b: Backup, to file: URL) async throws {
        guard let a = b.agent else { throw HAError.http(404) }
        try await backend.download("api/backup/download/\(b.id)?agent_id=\(a.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? a)", to: file)
        // Un transfert coupé laisserait une sauvegarde inutilisable sans que personne le sache.
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        guard size > 0, b.size == 0 || size == b.size else { try? FileManager.default.removeItem(at: file); throw HAError.server("La copie est incomplète. Réessaie.") }
    }

    /// Remet toute la maison dans l'état de cette sauvegarde. Home Assistant redémarre.
    func restore(_ b: Backup, password: String? = nil) async throws {
        guard let a = b.agent else { throw HAError.http(404) }
        let d = try await backend.send("backup/details", ["backup_id": .string(b.id)], patience: 60)["backup"]
        var f = BackupFile.selection(d)
        f["backup_id"] = .string(b.id); f["agent_id"] = .string(a)
        if let password, !password.isEmpty { f["password"] = .string(password) }
        do { _ = try await backend.send("backup/restore", f, patience: 1800) } catch HAError.disconnected {} catch HAError.timeout {}
        try await waitBack(limit: 1800)
    }
}

/// Envoi d'une sauvegarde à un serveur neuf, qui n'a pas encore de compte.
enum BackupFile {
    static func selection(_ d: JSON) -> [String: JSON] {
        var f: [String: JSON] = ["restore_database": .bool(d["database_included"].bool ?? true)]
        let addons = d["addons"].array.compactMap { $0["slug"].string }, folders = d["folders"].strings
        if !addons.isEmpty { f["restore_addons"] = JSON(addons) }
        if !folders.isEmpty { f["restore_folders"] = JSON(folders) }
        return f
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 1800; c.timeoutIntervalForResource = 7200
        return URLSession(configuration: c)
    }()

    /// `step` : ce qui se passe, à montrer à la personne.
    static func restore(_ file: URL, on base: URL, password: String? = nil, step: @escaping @Sendable (String) async -> Void) async throws -> URL {
        // Un serveur qui a un compte refuse l'envoi sans le lire, et la connexion resterait en attente.
        guard case .new = try await HALogin(base: base).probe() else { throw HAError.server("Ce serveur a déjà un compte. Restaure plutôt depuis ses réglages.") }
        await step("Envoi de la sauvegarde…")
        let kind = (try? await HALogin.perform(URLRequest(url: base.appending(path: "api/onboarding/installation_type"))))?.0["installation_type"].string ?? ""
        let first = kind.contains("OS") || kind.contains("Supervised") ? ["hassio.local", "backup.local"] : ["backup.local", "hassio.local"]
        let body = try multipart(file)
        defer { try? FileManager.default.removeItem(at: body.url) }
        var id: String?, agent = "", code = 0
        // Un serveur qui finit de démarrer n'a pas encore cette route, ou accepte l'envoi sans jamais répondre : on recommence.
        let limit = Date().addingTimeInterval(300)
        var turn = 0
        repeat {
            let a = first[turn % first.count]
            turn += 1
            var q = URLRequest(url: base.appending(path: "api/onboarding/backup/upload").appending(queryItems: [.init(name: "agent_id", value: a)]))
            q.httpMethod = "POST"
            q.setValue("multipart/form-data; boundary=\(body.boundary)", forHTTPHeaderField: "Content-Type")
            // Compté sans aucun échange : un gros fichier peut prendre bien plus longtemps.
            q.timeoutInterval = turn == 1 ? 45 : 240
            do {
                let (d, r) = try await session.upload(for: q, fromFile: body.url)
                code = (r as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(code), let i = (try? JSON(data: d))?["backup_id"].string { id = i; agent = a; break }
            } catch let e as URLError where e.code == .cancelled { throw CancellationError() } catch { code = 0 }
            // 400 : cette réserve n'existe pas ici, l'autre est la bonne.
            if code != 400 || turn % first.count == 0 { try await Task.sleep(for: .seconds(3)) }
        } while Date() < limit
        guard let id else { throw HAError.server(code == 0 ? "Le nouveau serveur ne répond pas à l'envoi. Attends quelques minutes, puis réessaie." : "Le nouveau serveur a refusé la sauvegarde (\(code)).") }
        let info = try await HALogin.perform(URLRequest(url: base.appending(path: "api/onboarding/backup/info"))).0
        guard let b = info["backups"].array.first(where: { $0["backup_id"].string == id }) else { throw HAError.server("Le nouveau serveur ne reconnaît pas cette sauvegarde.") }
        var f = selection(b)
        f["backup_id"] = .string(id); f["agent_id"] = .string(agent)
        if let password, !password.isEmpty { f["password"] = .string(password) }
        await step("Restauration de la maison. Le serveur redémarre…")
        var q = URLRequest(url: base.appending(path: "api/onboarding/backup/restore"))
        q.httpMethod = "POST"; q.httpBody = try JSON.object(f).data(); q.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for n in 1...8 {
            // La réponse n'arrive pas toujours : le serveur redémarre avant.
            guard let (d, r) = try? await session.data(for: q), let c = (r as? HTTPURLResponse)?.statusCode, c >= 400, c != 502, c != 503 else { break }
            let j = (try? JSON(data: d)) ?? .null
            if j["code"].string == "incorrect_password" { throw HAError.server("La clé de cette sauvegarde n'est pas la bonne.") }
            // Le superviseur refuse tant qu'il n'a pas fini de démarrer Home Assistant.
            guard j["code"].string == "restore_failed", n < 8 else { throw HAError.server(j["message"].string ?? "La restauration a échoué (\(c)).") }
            try await Task.sleep(for: .seconds(10))
        }
        let end = Date().addingTimeInterval(3600)
        while Date() < end {
            // Une fois la maison restaurée, le compte existe : le serveur demande une connexion.
            if case .ready(let u) = await HASetup(base: base).phase() { return u }
            // Home Assistant OS quitte le port 8123 après la mise en route.
            if let f = try? await HALogin.find(base.absoluteString), case .ready(let u) = f { return u }
            try await Task.sleep(for: .seconds(3))
        }
        throw HAError.server("La restauration dure plus d'une heure. Laisse le serveur finir, puis cherche-le depuis l'écran d'accueil de HestiaVestia.")
    }

    private static func multipart(_ file: URL) throws -> (url: URL, boundary: String) {
        let b = "logis-\(UUID().uuidString)", out = FileManager.default.temporaryDirectory.appending(path: b)
        FileManager.default.createFile(atPath: out.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let w = try FileHandle(forWritingTo: out), r = try FileHandle(forReadingFrom: file)
        defer { try? w.close(); try? r.close() }
        try w.write(contentsOf: Data("--\(b)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"logis.tar\"\r\nContent-Type: application/x-tar\r\n\r\n".utf8))
        while let d = try r.read(upToCount: 1 << 20), !d.isEmpty { try w.write(contentsOf: d) }
        try w.write(contentsOf: Data("\r\n--\(b)--\r\n".utf8))
        return (out, b)
    }
}

#if os(macOS)
/// Copies gardées sur le Mac : si la machine virtuelle casse, la maison n'est pas perdue.
@MainActor @Observable
final class BackupCopies {
    static let shared = BackupCopies()
    struct Copy: Identifiable, Equatable { var id: String { url.path }; let url: URL; let date: Date; let size: Int }
    private(set) var list: [Copy] = []
    private(set) var copying = false
    private(set) var error: String?
    @ObservationIgnored private var loop: Task<Void, Never>?
    static let kept = 5
    var enabled: Bool {
        get { access(keyPath: \.enabled); return UserDefaults.standard.object(forKey: "backup.copies") as? Bool ?? true }
        set { withMutation(keyPath: \.enabled) { UserDefaults.standard.set(newValue, forKey: "backup.copies") } }
    }
    @ObservationIgnored let folder: URL

    init(folder: URL = Vault.folder.appending(path: "Sauvegardes", directoryHint: .isDirectory)) { self.folder = folder; read() }

    func read() {
        let f = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .creationDateKey])) ?? []
        list = f.filter { $0.pathExtension == "tar" }.compactMap { u in
            guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return Copy(url: u, date: v.contentModificationDate ?? .distantPast, size: v.fileSize ?? 0)
        }.sorted { $0.date > $1.date }
    }

    /// Une vérification par heure tant que HestiaVestia est ouverte.
    func follow(_ home: Home) {
        loop?.cancel()
        guard !home.isDemo else { return }
        loop = Task { [weak home] in
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled, let h = home {
                if enabled, h.isAdmin, h.status.isOnline { await sync(h) }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func sync(_ home: Home) async {
        guard !copying, let s = try? await home.backups(), !s.busy, let last = s.list.first(where: { $0.complete && !$0.locked }) else { return }
        await copy(last, home)
    }

    func copy(_ b: Backup, _ home: Home) async {
        guard !copying else { return }
        let to = folder.appending(path: "\(Self.stamp(b.date)) \(b.id).tar")
        if FileManager.default.fileExists(atPath: to.path) { return }
        copying = true; error = nil
        defer { copying = false; read() }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let part = folder.appending(path: "en-cours-\(b.id)")
            defer { try? FileManager.default.removeItem(at: part) }
            try await home.download(b, to: part)
            try FileManager.default.setAttributes([.posixPermissions: 0o600, .modificationDate: b.date], ofItemAtPath: part.path)
            try FileManager.default.moveItem(at: part, to: to)
            read()
            for old in list.dropFirst(Self.kept) { try? FileManager.default.removeItem(at: old.url) }
        } catch { self.error = "La copie sur ce Mac a échoué : \(error.localizedDescription)" }
    }

    static func stamp(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        return String(format: "%04d-%02d-%02d %02dh%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }
}
#endif
