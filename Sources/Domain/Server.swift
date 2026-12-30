import Foundation

/// Ce que HestiaVestia sait faire du serveur lui-même : réglages de départ, mises à jour, extensions, accès de l'extérieur.
extension Home {
    var components: [String] { config["components"].strings }
    /// Vrai avec Home Assistant OS : on peut alors installer des applications et mettre à jour tout le système.
    var hasSupervisor: Bool { components.contains("hassio") }
    var hasMarketplace: Bool { components.contains("marketplace") }

    func supervisor(_ method: String, _ path: String, _ data: [String: JSON] = [:], patience: Double = 60) async throws -> JSON {
        var f: [String: JSON] = ["method": .string(method), "endpoint": .string(path), "timeout": JSON(patience)]
        if !data.isEmpty { f["data"] = .object(data) }
        return try await backend.send("supervisor/api", f, patience: patience + 5)
    }

    // MARK: Premiers réglages

    /// Un serveur neuf est en anglais, en UTC et au large de l'Afrique : on lui donne les réglages de cet appareil.
    var needsBasics: Bool { !isDemo && isAdmin && !config.isNull && config["country"].isNull }
    private var hasPosition: Bool { config["latitude"].double.map { abs($0) > 0.001 } ?? true }
    var isPlaced: Bool { hasPosition && prefs.roughPlace != true }

    func applyBasics() async throws {
        let seen = (try? await backend.send("config/core/detect")) ?? .null
        let here = Locale.current
        var f: [String: JSON] = ["language": "fr", "time_zone": .string(TimeZone.current.identifier), "unit_system": "metric",
                                 "country": .string(seen["country"].string ?? here.region?.identifier ?? "FR"), "currency": .string(seen["currency"].string ?? here.currency?.identifier ?? "EUR")]
        if ["Home", ""].contains(config["location_name"].text) { f["location_name"] = "Maison" }
        // Approximatif (d'après la connexion Internet) : l'écran suivant demande le vrai endroit.
        if !hasPosition, let la = seen["latitude"].double, let lo = seen["longitude"].double { f["latitude"] = JSON(la); f["longitude"] = JSON(lo); prefs.roughPlace = true }
        _ = try await backend.send("config/core/update", f)
        await refreshConfig()
    }

    func place(latitude: Double, longitude: Double, radius: Double) async throws {
        _ = try await backend.send("config/core/update", ["latitude": JSON(latitude), "longitude": JSON(longitude), "radius": JSON(Int(radius))])
        prefs.roughPlace = nil
        await refreshConfig()
        Presence.shared.refreshRegions(self)
    }

    // MARK: Extensions de la Marketplace

    enum Extension: String, CaseIterable, Sendable {
        case dreame = "dreame_vacuum", xiaomiHome = "xiaomi_home"
        var repository: String { self == .dreame ? "Tasshack/dreame-vacuum" : "XiaoMi/ha_xiaomi_home" }
        var name: String { self == .dreame ? "Dreame Vacuum" : "Xiaomi Home" }
    }

    /// À n'appeler qu'après l'accord de la personne : ce code vient d'auteurs indépendants et tourne sur son serveur.
    func install(_ x: Extension) async throws {
        guard hasMarketplace else { throw HAError.server("Il faut Home Assistant 2026.11 ou plus récent. Mets-le à jour, puis reviens ici.") }
        // Juste après un démarrage, le catalogue se charge encore.
        for _ in 0..<45 {
            let i = try await backend.send("marketplace/info")
            if let why = i["disabled_reason"].string { throw HAError.server("La Marketplace de Home Assistant est arrêtée (\(why)).") }
            if i["startup"].bool == false { break }
            try await Task.sleep(for: .seconds(2))
        }
        _ = try await backend.send("marketplace/warning/accept")
        let list = try await backend.send("marketplace/repositories/list", ["categories": ["integration"]], patience: 60).array
        guard let r = list.first(where: { $0["full_name"].string?.lowercased() == x.repository.lowercased() }), let id = r["id"].string else {
            throw HAError.server("« \(x.name) » est introuvable dans la Marketplace pour l'instant. Réessaie plus tard.")
        }
        if r["installed"].bool != true { _ = try await backend.send("marketplace/repository/install", ["repository": .string(id)], patience: 240) }
    }

    func isInstalled(_ x: Extension) async -> Bool {
        !((try? await backend.send("integration/descriptions"))?["custom"]["integration"][x.rawValue].isNull ?? true)
    }

    /// Redémarre Home Assistant et attend qu'il réponde de nouveau.
    func restart() async throws {
        do { _ = try await backend.send("call_service", ["domain": "homeassistant", "service": "restart", "service_data": [:]], patience: 60) } catch HAError.disconnected {} catch HAError.timeout {}
        try await waitBack(limit: 300)
    }

    /// Attend une coupure, puis le retour. Sans coupure au bout d'une minute, considère que tout va bien.
    func waitBack(limit: Double) async throws {
        let end = Date().addingTimeInterval(limit), quiet = Date().addingTimeInterval(60)
        while status.isOnline && Date() < quiet { try await Task.sleep(for: .milliseconds(500)) }
        while !status.isOnline {
            // De retour, mais il a oublié cette session (restauration) : attendre ne changerait rien.
            if status == .offline(.sessionExpired) { return }
            guard Date() < end else { throw HAError.server("Home Assistant n'est pas encore revenu. Laisse-lui quelques minutes.") }
            try await Task.sleep(for: .seconds(1))
        }
    }

    // MARK: Accès de l'extérieur (Tailscale)

    static let tailscale = "a0d7b954_tailscale"
    enum Remote: Equatable, Sendable { case starting, login(URL), connected(String) }

    /// Tant que personne n'est connecté, Home Assistant met deux à trois minutes à répondre « démarré ».
    /// Le lien de connexion est prêt bien avant : lire `tailscaleState()` en même temps.
    func installTailscale() async throws {
        guard hasSupervisor else { throw HAError.server("Cette étape demande Home Assistant OS. Avec une autre installation, mets Tailscale sur la machine qui l'héberge.") }
        let info = try? await supervisor("get", "/addons/\(Self.tailscale)/info")
        if info?["version"].string == nil {
            _ = try await supervisor("post", "/store/reload", patience: 120)
            _ = try await supervisor("post", "/store/addons/\(Self.tailscale)/install", patience: 900)
        }
        if info?["state"].string == "started", case .connected = try await tailscaleState() { return }
        _ = try await supervisor("post", "/addons/\(Self.tailscale)/options", ["boot": "auto", "watchdog": true])
        // Un redémarrage remet un lien de connexion tout neuf en tête du journal.
        _ = try await supervisor("post", "/addons/\(Self.tailscale)/\(info?["state"].string == "started" ? "restart" : "start")", patience: 420)
    }

    func tailscaleState() async throws -> Remote {
        Self.readTailscale(String(decoding: try await backend.data("api/hassio/addons/\(Self.tailscale)/logs"), as: UTF8.self))
    }

    /// Lit le journal de Tailscale : son adresse (100.64.0.0 à 100.127.255.255), sinon le dernier lien de connexion.
    nonisolated static func readTailscale(_ log: String) -> Remote {
        // Le journal garde les démarrages précédents : seul le dernier compte.
        let now = log.range(of: "Program starting:", options: .backwards).map { log[$0.lowerBound...] } ?? log[...]
        let login = now.matches(of: /https:\/\/login\.tailscale\.com\/a\/[0-9A-Za-z]+/).last
        let ip = now.matches(of: /\b100\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\b/).last { m in (64...127).contains(Int(m.1) ?? 0) && m.0 != "100.100.100.100" }
        if let ip, login.map({ $0.range.upperBound < ip.range.lowerBound }) ?? true { return .connected(String(ip.0)) }
        return login.flatMap { URL(string: String($0.0)) }.map { .login($0) } ?? .starting
    }
}

/// Une mise à jour proposée par Home Assistant.
@MainActor
struct Update: Identifiable {
    enum Kind: Int { case addon, extra, device, core, supervisor, os }
    let entity: Entity
    nonisolated var id: String { entity.id }
    var kind: Kind {
        switch entity.registry.platform {
        case "marketplace", "hacs": .extra
        case "hassio":
            if entity.id.contains("operating_system") { .os } else if entity.id.contains("supervisor") { .supervisor } else if entity["title"].text == "Home Assistant Core" { .core } else { .addon }
        default: .device
        }
    }
    var name: String {
        switch kind {
        case .core: "Home Assistant"
        case .os: "Système du serveur"
        case .supervisor: "Superviseur"
        default: entity["title"].string ?? entity.friendlyName
        }
    }
    var symbol: String { switch kind { case .core: "house.fill"; case .os, .supervisor: "server.rack"; case .addon: "square.stack.3d.up.fill"; case .extra: "puzzlepiece.extension.fill"; case .device: "cpu" } }
    var from: String { entity["installed_version"].text }
    var to: String { entity["latest_version"].text }
    var features: Int { entity["supported_features"].int ?? 0 }
    var canInstall: Bool { features & 1 != 0 }
    var canBackup: Bool { features & 8 != 0 }
    var hasNotes: Bool { features & 16 != 0 }
    var running: Bool { entity["in_progress"].bool ?? (entity["in_progress"].double != nil) }
    var progress: Double? { (entity["update_percentage"].double ?? entity["in_progress"].double).map { $0 / 100 } }
}

extension Home {
    /// Ce qui coupe le serveur passe en dernier.
    var updates: [Update] {
        entities.values.filter { $0.domain == "update" && $0.state == "on" }.map(Update.init).sorted { ($0.kind.rawValue, $0.name) < ($1.kind.rawValue, $1.name) }
    }

    /// Installe et attend la fin, même quand Home Assistant redémarre pendant l'opération.
    func install(_ u: Update) async throws {
        let id = u.id, target = u.to
        try await waitFree()
        if entity(id)?.state == "off" { return } // Installée entre-temps depuis un autre appareil.
        var data: [String: JSON] = [:]
        if u.canBackup { data["backup"] = true }
        do {
            _ = try await backend.send("call_service", ["domain": "update", "service": "install", "service_data": .object(data), "target": ["entity_id": .string(id)]], patience: 1800)
        } catch HAError.disconnected {} catch HAError.timeout {}
        let end = Date().addingTimeInterval(1800)
        while Date() < end {
            if status.isOnline, let e = entity(id), e.isKnown, e["installed_version"].text == target || e.state == "off" { try await waitFree(); return }
            // Revenu en ligne sans rien en cours : l'installation a échoué et l'ancienne version a été remise.
            if status.isOnline, let e = entity(id), e.state == "on", !Update(entity: e).running, Date() > end.addingTimeInterval(-1800 + 120) { throw HAError.server("\(u.name) n'a pas pu être mis à jour. L'ancienne version tourne toujours.") }
            try await Task.sleep(for: .seconds(2))
        }
        throw HAError.timeout
    }

    /// Home Assistant refuse une installation pendant qu'une autre se termine, même s'il répond déjà.
    private func waitFree() async throws {
        let end = Date().addingTimeInterval(900)
        var calm = 0
        while calm < 3 {
            let busy = !status.isOnline || entities.values.contains { $0.domain == "update" && Update(entity: $0).running }
            calm = busy ? 0 : calm + 1
            guard Date() < end else { throw HAError.server("Home Assistant est encore occupé par une autre installation. Réessaie plus tard.") }
            try await Task.sleep(for: .milliseconds(700))
        }
    }

    func releaseNotes(_ u: Update) async -> String? {
        if u.hasNotes, let t = try? await backend.send("update/release_notes", ["entity_id": .string(u.id)]).string { return t }
        return u.entity["release_summary"].string
    }

    /// La Marketplace demande parfois un redémarrage pour charger une nouvelle version.
    func restartNeeded() async -> Bool {
        ((try? await backend.send("repairs/list_issues"))?["issues"].array ?? []).contains { $0["translation_key"].text == "restart_required" && $0["ignored"].bool != true }
    }
}

/// Installe les mises à jour l'une après l'autre, même si l'écran est fermé.
@MainActor @Observable
final class Updater {
    @ObservationIgnored private unowned let home: Home
    private(set) var queue: [String] = []
    private(set) var current: String?
    private(set) var failures: [String] = []
    private(set) var needsRestart = false
    private(set) var restarting = false
    private var working = false
    init(_ home: Home) { self.home = home }
    var isBusy: Bool { working || restarting }

    func install(_ list: [Update]) {
        failures = []
        queue += list.map(\.id).filter { !queue.contains($0) && $0 != current }
        guard !working, !queue.isEmpty else { return }
        working = true
        // `home` reste en vie jusqu'à la fin du travail.
        Task { [home] in
            while !queue.isEmpty {
                let id = queue.removeFirst()
                guard let u = home.updates.first(where: { $0.id == id }) else { continue }
                current = id
                do { try await home.install(u) } catch { failures.append("\(u.name) : \(error.localizedDescription)") }
            }
            current = nil
            needsRestart = await home.restartNeeded()
            working = false
            if failures.isEmpty { home.say(needsRestart ? "Installé. Il reste à redémarrer Home Assistant." : "Tout est à jour") }
        }
    }

    func check() async { if !isBusy { needsRestart = await home.restartNeeded() } }

    func restart() {
        guard !isBusy else { return }
        restarting = true
        home.perform("Home Assistant a redémarré") { [self, home] in
            defer { restarting = false }
            try await home.restart()
            needsRestart = await home.restartNeeded()
        }
    }
}
