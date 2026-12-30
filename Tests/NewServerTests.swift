import XCTest
@testable import HestiaVestia

/// Contre un Home Assistant OS tout neuf, sans compte. LOGIS_HAOS : adresse d'un port 8123 qui redirige, comme sur un vrai serveur.
final class NewServerTests: XCTestCase {
    private var address = ""
    override func setUpWithError() throws {
        guard let s = ProcessInfo.processInfo.environment["LOGIS_HAOS"] else { throw XCTSkip("pas de serveur neuf") }
        address = s; continueAfterFailure = false
        executionTimeAllowance = 3000
    }

    @MainActor private func open(_ c: Credentials) async throws -> Home {
        let h = Home(HAClient(c)); await h.start()
        try await until(60) { h.loaded && h.status.isOnline && !h.config.isNull }
        return h
    }
    @MainActor private func signIn() async throws -> (Home, Credentials) {
        let u = try await HALogin.find(address).url
        guard case .done(let c) = try await HALogin(base: u).start(user: "test", password: "test-logis") else { throw HAError.wrongCredentials }
        return (try await open(c), c)
    }

    @MainActor func test1CreatesTheHome() async throws {
        var phase = HASetup.Phase.silent
        let end = Date().addingTimeInterval(400)
        while Date() < end { phase = await HASetup(base: URL(string: address)!).phase(); if case .needsAccount = phase { break }; try await Task.sleep(for: .seconds(2)) }
        guard case .needsAccount(let u) = phase else { return XCTFail("\(phase)") }
        XCTAssertNotEqual(u.absoluteString, address, "la redirection doit être suivie")
        let c = try await HASetup(base: u).createOwner(name: "Test", user: "test", password: "test-logis")
        do { _ = try await HASetup(base: u).createOwner(name: "Autre", user: "autre", password: "test-logis"); XCTFail() } catch {}
        let h = try await open(c)
        XCTAssertTrue(h.isAdmin && h.hasSupervisor && h.hasMarketplace && h.needsBasics)
        try await h.applyBasics()
        XCTAssertFalse(h.needsBasics); XCTAssertFalse(h.isPlaced); XCTAssertEqual(h.config["location_name"].string, "Maison"); XCTAssertEqual(h.config["language"].string, "fr")
        try await h.place(latitude: 48.8584, longitude: 2.2945, radius: 120)
        XCTAssertTrue(h.isPlaced); XCTAssertEqual(h.config["latitude"].double!, 48.8584, accuracy: 0.0001); XCTAssertEqual(h.config["radius"].int, 120)
        let left = try await HALogin.perform(URLRequest(url: u.appending(path: "api/onboarding"))).0.array.filter { $0["done"].bool == false }; XCTAssertTrue(left.isEmpty, "étapes restantes : \(left)")
    }

    /// L'adresse enregistrée se met à rediriger après une mise à jour du serveur : la connexion doit suivre.
    @MainActor func test2FollowsARedirect() async throws {
        var (_, c) = try await signIn()
        c.localURL = URL(string: address)!
        let h = Home(HAClient(c)); await h.start()
        try await until(60) { h.status.isOnline && h.loaded }
    }

    /// L'iPhone et un Mac dont le serveur a changé d'adresse passent par là.
    @MainActor func test2IsFoundOnTheWiFi() async throws {
        let u = try await HALogin.find(address).url, found = await Discovery.scan(8)
        XCTAssertTrue(found.contains { $0.url == u && $0.server != nil }, "annoncés : \(found.map(\.url))")
    }

    @MainActor func test3InstallsExtensions() async throws {
        let (h, _) = try await signIn()
        for x in Home.Extension.allCases {
            try await h.install(x)
            let ok = await h.isInstalled(x); XCTAssertTrue(ok, x.name)
            if await h.restartNeeded() { try await h.restart() }
            let s = try await h.startFlow(x.rawValue); XCTAssertFalse(s.fields.isEmpty); h.cancelFlow(s.id)
        }
        try await h.install(.dreame) // Déjà là : rien ne casse.
        try await h.restart(); XCTAssertTrue(h.status.isOnline)
        let kept = await h.isInstalled(.dreame); XCTAssertTrue(kept)
    }

    @MainActor func test4OffersTailscaleLogin() async throws {
        let (h, _) = try await signIn()
        let work = Task { try await h.installTailscale() }
        defer { work.cancel() }
        var s = Home.Remote.starting
        for _ in 0..<90 { s = (try? await h.tailscaleState()) ?? .starting; if s != .starting { break }; try await Task.sleep(for: .seconds(1)) }
        guard case .login = s else { return XCTFail("\(s)") }
    }

    /// Revient à une ancienne version, puis met à jour depuis HestiaVestia, sauvegarde comprise.
    @MainActor func test5UpdatesHomeAssistant() async throws {
        let (h, _) = try await signIn()
        do { _ = try await h.supervisor("post", "/core/update", ["version": "2026.12.3"], patience: 1200) } catch HAError.disconnected {} catch HAError.timeout {}
        try await until(900) { h.status.isOnline && h.updates.contains { $0.kind == .core } }
        let u = h.updates.first { $0.kind == .core }!
        XCTAssertEqual(u.from, "2026.12.3"); XCTAssertTrue(u.canInstall && u.canBackup); XCTAssertEqual(u.name, "Home Assistant")
        let target = u.to
        h.updater.install([u]); h.updater.install([u]); XCTAssertTrue(h.updater.isBusy)
        try await until(1500) { !h.updater.isBusy }
        XCTAssertEqual(h.updater.failures, []); XCTAssertFalse(h.updates.contains { $0.kind == .core })
        await h.refreshConfig(); XCTAssertEqual(h.config["version"].string, target)
        let b = try await h.backend.send("backup/info"); XCTAssertFalse(b["backups"].array.isEmpty, "la sauvegarde doit exister")
    }

    /// Sauvegarde complète d'un Home Assistant OS. LOGIS_FILE : où la garder pour l'essai suivant.
    @MainActor func test6BacksUp() async throws {
        let (h, _) = try await signIn()
        print("étape : connecté")
        if !h.areas.contains(where: { $0.name == "Pièce déménagée" }) { _ = try await h.createArea("Pièce déménagée") }; try await Task.sleep(for: .seconds(15))
        let s = try await h.backups(); XCTAssertEqual(s.agent, "hassio.local")
        try await h.setAutomaticBackups(true, agent: s.agent)
        let on = try await h.backups(); XCTAssertTrue(on.automatic); XCTAssertNotNil(on.next)
        // Ce réglage n'est écrit sur le disque qu'au bout de 30 secondes.
        try await Task.sleep(for: .seconds(35))
        let b = try await h.backUp(name: "Essai"); XCTAssertTrue(b.complete); XCTAssertFalse(b.locked)
        let f = URL(filePath: ProcessInfo.processInfo.environment["LOGIS_FILE"] ?? NSTemporaryDirectory() + "logis-os.tar")
        try await h.download(b, to: f)
    }

    /// Sur une autre machine neuve : tout doit revenir, compte compris.
    @MainActor func test7RestoresOnAnotherMachine() async throws {
        guard let f = ProcessInfo.processInfo.environment["LOGIS_FILE"], FileManager.default.fileExists(atPath: f) else { throw XCTSkip("pas de sauvegarde") }
        var phase = HASetup.Phase.silent
        let end = Date().addingTimeInterval(900)
        while Date() < end { phase = await HASetup(base: URL(string: address)!).phase(); if case .needsAccount = phase { break }; try await Task.sleep(for: .seconds(2)) }
        guard case .needsAccount(let u) = phase else { throw XCTSkip("ce serveur n'est pas neuf") }
        let start = Date()
        let real = try await BackupFile.restore(URL(filePath: f), on: u) { print("étape :", $0) }
        print("étape : revenu à \(real) en \(Int(Date().timeIntervalSince(start))) s")
        guard case .done(let c) = try await HALogin(base: real).start(user: "test", password: "test-logis") else { return XCTFail() }
        let h = try await open(c)
        XCTAssertTrue(h.hasSupervisor); XCTAssertTrue(h.areas.contains { $0.name == "Pièce déménagée" }); XCTAssertEqual(h.config["location_name"].string, "Maison")
        let s = try await h.backups(); XCTAssertTrue(s.automatic)
    }
}
