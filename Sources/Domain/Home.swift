import SwiftUI

/// L'état de la maison, partagé par tous les écrans.
@MainActor @Observable
final class Home {
    private(set) var entities: [String: Entity] = [:]
    private(set) var devices: [Device] = []
    private(set) var areas: [Area] = []
    private(set) var scenarios: [Scenario] = []
    private(set) var foreignAutomations: [Entity] = []
    private(set) var ambiances: [Entity] = []
    private(set) var persons: [Entity] = []
    private(set) var zones: [Entity] = []
    private(set) var status: ConnectionStatus = .connecting
    private(set) var loaded = false
    private(set) var isAdmin = true
    private(set) var userID = ""
    private(set) var config = JSON.null
    private(set) var notices: [Notice] = []
    /// Ce que l'extension du robot sait faire sur ce serveur.
    private(set) var robotServices: Set<String> = []
    var hasCleanService: Bool { robotServices.contains("vacuum_clean_segment") }
    /// Vrai quand aucune sauvegarde récente ne protège la maison. Vérifié à chaque connexion.
    var needsBackup = false
    /// Double masqué → appareil montré à sa place.
    private var twins: [String: String] = [:]
    private var wordsFor: Set<String> = []
    var toast: Toast?
    var prefs = Prefs() { didSet { if prefs != oldValue && prefsReady { savePrefs() } } }
    @ObservationIgnored private var prefsReady = false
    @ObservationIgnored private var prefsTask: Task<Void, Never>?

    struct Notice: Identifiable, Equatable { let id: String; let title: String; let message: String; let date: Date }
    struct Toast: Identifiable, Equatable { let id = UUID(); let text: String; let isError: Bool }

    @ObservationIgnored let backend: any HABackend
    @ObservationIgnored private var infos: [String: DeviceInfo] = [:]
    @ObservationIgnored private var registry: [String: RegistryEntry] = [:]
    @ObservationIgnored private var oldScenarios: Set<String> = []
    @ObservationIgnored private var regroup: Task<Void, Never>?
    @ObservationIgnored private var reload: Task<Void, Never>?
    @ObservationIgnored private var awaitingSnapshot = true
    @ObservationIgnored private var grace: Task<Void, Never>?
    @ObservationIgnored private var trouble = HAError.unreachable
    @ObservationIgnored private var asleep = false
    /// Durée d'une coupure avant d'annoncer « Hors ligne ».
    @ObservationIgnored var patience = Duration.seconds(10)
    @ObservationIgnored let energy: EnergyStore

    @ObservationIgnored private(set) lazy var updater = Updater(self)

    init(_ backend: any HABackend) {
        self.backend = backend
        energy = EnergyStore(folder: backend.isDemo || NSClassFromString("XCTestCase") != nil ? nil : Vault.folder)
    }

    var isDemo: Bool { backend.isDemo }

    private func loadPrefs() async {
        // En cas d'échec, on n'enregistre rien : ça effacerait les vrais réglages.
        guard let r = try? await backend.send("frontend/get_user_data", ["key": "logis"]) else { return }
        prefsReady = false
        prefs = Prefs(json: r["value"])
        energy.adopt(prefs)
        prefsReady = true
    }

    private func savePrefs() {
        prefsTask?.cancel()
        prefsTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            if Task.isCancelled { return }
            do { _ = try await backend.send("frontend/set_user_data", ["key": "logis", "value": prefs.json]) } catch { show(error) }
        }
    }

    func isFavorite(_ d: Device) -> Bool { prefs.favorites.contains { (twins[$0] ?? $0) == d.id } }
    var favorites: [Device] {
        var seen: Set<String> = []
        return prefs.favorites.compactMap { device($0) }.filter { seen.insert($0.id).inserted }
    }
    func toggleFavorite(_ d: Device) {
        if isFavorite(d) { prefs.favorites.removeAll { (twins[$0] ?? $0) == d.id } } else { prefs.favorites.append(d.id) }
    }
    func setTariff(_ t: Tariff) { energy.tariff = t; prefs.tariff = t }
    func setProfile(_ p: PowerProfile?, for d: Device) {
        energy.setProfile(p, for: d, home: self)
        prefs.profiles = energy.custom
    }

    func start() async {
        await backend.start { [weak self] s in await self?.statusChanged(s) }
    }

    /// Retour dans l'app ou « Réessayer » : on repart sur « Connexion… », l'ancienne erreur n'est peut-être plus vraie.
    func resume() async {
        asleep = false
        if case .offline(let e) = status, e != .sessionExpired { trouble = e; wait() }
        // Lancée en arrière-plan (arrivée, départ, alertes) puis gelée par iOS : ce délai-là courait depuis longtemps.
        else if grace != nil { wait() }
        await backend.wake()
    }

    /// iOS coupe la connexion en arrière-plan : rien à annoncer, et le délai ne doit pas s'écouler pendant ce temps.
    func pause() {
        asleep = true
        grace?.cancel(); grace = nil
        if case .offline(let e) = status, e != .sessionExpired { trouble = e; status = .connecting }
    }

    private func wait() {
        status = .connecting
        grace?.cancel(); grace = nil
        if asleep { return }
        grace = Task {
            let since = ContinuousClock.now
            try? await Task.sleep(for: patience)
            if Task.isCancelled { return }
            grace = nil
            // Bien plus long que prévu : l'app était gelée, personne n'a vraiment essayé pendant ce temps.
            if .now - since > patience + .seconds(3) { wait(); return }
            status = .offline(trouble == .disconnected ? .unreachable : trouble)
        }
    }

    private func statusChanged(_ s: ConnectionStatus) async {
        // Pendant une reconnexion, on garde l'erreur affichée au lieu de clignoter.
        if s == .connecting, case .offline = status { return }
        // Une coupure ou un premier essai raté au lancement se répare seul : on n'annonce « Hors ligne » que si ça dure.
        var shown = false
        if case .offline = status { shown = true }
        if case .offline(let e) = s, e != .sessionExpired, !shown {
            trouble = e
            if grace == nil { wait() }
            return
        }
        if s != .connecting { grace?.cancel(); grace = nil }
        status = s
        guard s.isOnline else { return }
        do {
            awaitingSnapshot = true
            try await loadRegistries()
            try await backend.subscribe("subscribe_entities", [:]) { [weak self] e in await self?.receive(e) }
            // Le reste ne dépend de rien : tout part en même temps au lieu d'attendre chaque réponse.
            async let changes: Void = watchRegistries()
            async let messages: Void? = try? backend.subscribe("persistent_notification/subscribe", [:]) { [weak self] e in await self?.receiveNotice(e) }
            async let settings: Void = loadPrefs()
            async let services = try? backend.send("get_services")
            async let general: Void = refreshConfig()
            async let words: Void = loadWords()
            _ = await (changes, messages, settings, general, words)
            robotServices = Set((await services?["dreame_vacuum"].object ?? [:]).keys)
            Presence.shared.connected(self)
            if isAdmin, !isDemo, components.contains("backup"), let b = try? await backups() { note(b) }
            await energy.refresh(self)
            await refreshOldScenarios()
        } catch HAError.disconnected { // déjà affiché : « Hors ligne »
        } catch { show(error) }
    }

    /// Les mots français des états, demandés à Home Assistant pour les extensions vraiment utilisées.
    private func loadWords() async {
        let used = Set(registry.values.filter { $0.translationKey != nil }.map(\.platform)).subtracting([""])
        guard !isDemo, !used.isEmpty, used != wordsFor else { return }
        guard let r = try? await backend.send("frontend/get_translations", ["language": "fr", "category": "entity", "integration": .array(used.sorted().map { .string($0) })]) else { return }
        wordsFor = used
        Labels.server = r["resources"].object.compactMapValues(\.string).filter { $0.key.contains(".state.") }
    }

    private func watchRegistries() async {
        await withTaskGroup(of: Void.self) { g in
            for type in ["entity_registry_updated", "device_registry_updated", "area_registry_updated"] {
                g.addTask { [backend, weak self] in try? await backend.subscribe("subscribe_events", ["event_type": .string(type)]) { [weak self] _ in await self?.scheduleReload() } }
            }
        }
    }

    func refreshConfig() async { config = (try? await backend.send("get_config")) ?? config }

    private func loadRegistries() async throws {
        async let user = backend.send("auth/current_user")
        async let e = backend.send("config/entity_registry/list_for_display")
        async let d = backend.send("config/device_registry/list")
        async let a = backend.send("config/area_registry/list")
        let (u, ents, devs, ars) = try await (user, e, d, a)
        isAdmin = u["is_admin"].bool ?? true
        userID = u["id"].string ?? ""
        let cats = ents["entity_categories"].object
        registry = Dictionary(ents["entities"].array.compactMap { r in
            guard let id = r["ei"].string else { return nil }
            return (id, RegistryEntry(deviceID: r["di"].string, areaID: r["ai"].string, category: r["ec"].int.flatMap { cats[String($0)]?.string },
                                      platform: r["pl"].string ?? "", hidden: r["hb"].bool ?? false, translationKey: r["tk"].string))
        }, uniquingKeysWith: { $1 })
        infos = Dictionary(devs.array.compactMap { r in
            guard let id = r["id"].string, r["entry_type"].string != "service" else { return nil }
            return (id, DeviceInfo(id: id, name: r["name_by_user"].string ?? r["name"].string ?? "Appareil", maker: r["manufacturer"].string ?? "",
                                   model: r["model_id"].string ?? r["model"].string ?? "", areaID: r["area_id"].string))
        }, uniquingKeysWith: { $1 })
        areas = ars.array.compactMap { r in r["area_id"].string.map { Area(id: $0, name: r["name"].string ?? $0, floor: r["floor_id"].string) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for (id, e) in entities { e.registry = registry[id] ?? RegistryEntry() }
        scheduleRegroup()
    }

    private func scheduleReload() {
        reload?.cancel()
        reload = Task { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { try? await loadRegistries(); await loadWords() } }
    }

    private func receive(_ e: JSON) {
        var structure = false
        let added = e["a"].object
        if !added.isEmpty {
            // Le premier envoi après une connexion contient tout : ce qui manque n'existe plus.
            if awaitingSnapshot { entities = entities.filter { added[$0.key] != nil }; awaitingSnapshot = false }
            for (id, c) in added {
                if let x = entities[id] { x.replace(c) } else {
                    let x = Entity(id, compressed: c)
                    x.registry = registry[id] ?? RegistryEntry()
                    entities[id] = x
                }
            }
            structure = true
        }
        for (id, c) in e["c"].object {
            guard let x = entities[id] else { continue }
            let before = x.friendlyName
            x.apply(c)
            if x.friendlyName != before { structure = true }
        }
        for id in e["r"].strings { entities[id] = nil; structure = true }
        if structure { scheduleRegroup() }
    }

    private func scheduleRegroup() {
        regroup?.cancel()
        regroup = Task {
            // Au démarrage de Home Assistant, les entités arrivent par rafales.
            if loaded { try? await Task.sleep(for: .milliseconds(80)); if Task.isCancelled { return } }
            rebuild()
        }
    }

    private func rebuild() {
        guard !entities.isEmpty else { return }
        let all = Array(entities.values)
        let merged = Device.merge(Device.group(all, infos: infos))
        devices = merged.shown
        twins = merged.twins
        let byName = { (d: String) in all.filter { $0.domain == d }.sorted { $0.friendlyName.localizedStandardCompare($1.friendlyName) == .orderedAscending } }
        persons = byName("person")
        zones = byName("zone")
        ambiances = byName("scene")
        let autos = byName("automation")
        foreignAutomations = autos.filter { !($0["id"].text.hasPrefix(Scenario.prefix)) }
        let first = !loaded
        loaded = true
        let ids = Set(autos.map { $0["id"].text }.filter { $0.hasPrefix(Scenario.prefix) })
        if first || ids != Set(scenarios.map(\.id)) { Task { await loadScenarios(ids) } }
    }

    // MARK: Accès

    func entity(_ id: String?) -> Entity? { id.flatMap { entities[$0] } }
    func device(_ id: String) -> Device? { let id = twins[id] ?? id; return devices.first { $0.id == id } }
    func device(owning entity: String) -> Device? {
        devices.first { $0.entities.contains { $0.id == entity } } ?? entities[entity]?.registry.deviceID.flatMap { twins[$0] }.flatMap { device($0) }
    }
    func area(_ id: String?) -> Area? { areas.first { $0.id == id } }
    func devices(in area: String?) -> [Device] { devices.filter { d in area == nil ? self.area(d.areaID) == nil : d.areaID == area } }
    var controllable: [Device] { devices.filter { $0.primary.canToggle } }
    /// La personne qui utilise l'app. À plusieurs, ne jamais prendre quelqu'un d'autre à sa place.
    var me: Entity? { persons.first { $0["user_id"].string == userID } ?? (persons.count == 1 && persons[0]["user_id"].string == nil ? persons[0] : nil) }
    var weather: Entity? { entities.values.filter { $0.domain == "weather" && $0.isKnown }.min { $0.id < $1.id } }
    /// Capteurs capables de dire si quelqu'un est dans une pièce.
    func occupancy(in area: String?) -> [Entity] {
        entities.values.filter { e in
            e.domain == "binary_sensor" && ["occupancy", "motion", "presence", "moving"].contains(e.deviceClass) &&
            (area == nil || (e.registry.areaID ?? e.registry.deviceID.flatMap { infos[$0]?.areaID }) == area)
        }.sorted { $0.id < $1.id }
    }

    // MARK: Commandes

    func show(_ error: Error) {
        if error is CancellationError { return }
        toast = Toast(text: error.localizedDescription, isError: true)
    }
    func say(_ text: String) { toast = Toast(text: text, isError: false) }

    /// Envoie une commande et affiche tout de suite le résultat attendu.
    @discardableResult
    func call(_ e: Entity, _ service: String, _ data: [String: JSON] = [:], expect state: String? = nil, _ attrs: [String: JSON] = [:], domain: String? = nil) -> Task<Void, Never> {
        let waits = state != nil || !attrs.isEmpty
        if waits { e.expect(state, attrs) }
        return Task {
            do { try await backend.callService(domain ?? e.domain, service, data, entities: [e.id]); if waits { e.confirm() } } catch { e.rollback(); show(error) }
        }
    }

    func toggle(_ e: Entity) { set(e, on: !e.isOn) }

    func set(_ e: Entity, on: Bool) {
        switch e.domain {
        case "vacuum": call(e, on ? "start" : "return_to_base", expect: on ? "cleaning" : "returning")
        case "cover": call(e, on ? "open_cover" : "close_cover", expect: on ? "opening" : "closing")
        case "lock": call(e, on ? "unlock" : "lock", expect: on ? "unlocking" : "locking")
        case "valve": call(e, on ? "open_valve" : "close_valve", expect: on ? "opening" : "closing")
        case "lawn_mower": call(e, on ? "start_mowing" : "dock", expect: on ? "mowing" : "returning")
        case "climate", "media_player": call(e, on ? "turn_on" : "turn_off")
        default: call(e, on ? "turn_on" : "turn_off", expect: on ? "on" : "off")
        }
    }

    func turnOff(_ list: [Device]) {
        for d in list where d.primary.isOn { set(d.primary, on: false) }
    }

    func perform(_ success: String? = nil, _ work: @escaping () async throws -> Void) {
        Task { do { try await work(); if let success { say(success) } } catch { show(error) } }
    }

    // MARK: Pièces et appareils

    func createArea(_ name: String) async throws -> String {
        let r = try await backend.send("config/area_registry/create", ["name": .string(name)])
        try await loadRegistries()
        guard let id = r["area_id"].string else { throw HAError.server("La pièce n'a pas été créée.") }
        return id
    }
    func renameArea(_ id: String, _ name: String) async throws {
        _ = try await backend.send("config/area_registry/update", ["area_id": .string(id), "name": .string(name)])
        try await loadRegistries()
    }
    func deleteArea(_ id: String) async throws {
        _ = try await backend.send("config/area_registry/delete", ["area_id": .string(id)])
        try await loadRegistries()
    }
    func update(_ d: Device, name: String? = nil, area: String?? = nil) async throws {
        guard d.isRegistered else { throw HAError.server("Cet appareil se modifie dans Home Assistant.") }
        var f: [String: JSON] = ["device_id": .string(d.id)]
        if let name { f["name_by_user"] = .string(name) }
        if let area { f["area_id"] = area.map { .string($0) } ?? .null }
        _ = try await backend.send("config/device_registry/update", f)
        try await loadRegistries()
    }

    // MARK: Scénarios et ambiances

    private func loadScenarios(_ ids: Set<String>) async {
        var out: [Scenario] = [], old: Set<String> = []
        await withTaskGroup(of: (Scenario, Bool)?.self) { g in
            for id in ids {
                g.addTask { [backend] in
                    guard let j = try? await backend.rest("GET", "api/config/automation/config/\(id)", nil) else { return nil }
                    return Scenario(automation: j).map { ($0, j["variables"][Scenario.versionKey].int ?? 1 < Scenario.version) }
                }
            }
            for await s in g { if let s { out.append(s.0); if s.1 { old.insert(s.0.id) } } }
        }
        scenarios = out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        oldScenarios = old
    }

    /// Une version précédente de l'app écrivait certaines actions autrement : on les réécrit une fois, sans rien changer à ce que l'utilisateur voit.
    /// Appelé une fois les services connus : sans eux, un ménage par pièce deviendrait un ménage complet.
    private func refreshOldScenarios() async {
        guard isAdmin, !isDemo, status.isOnline else { return }
        for s in scenarios where oldScenarios.contains(s.id) && s.steps.contains(where: \.changedInVersion2) {
            // L'enregistrer pendant qu'il tourne couperait ses attentes : ce sera pour la prochaine fois.
            guard let a = automation(s), a["current"].int ?? 0 == 0, let j = try? s.automation(home: self) else { continue }
            if s.steps.contains(where: { if case .clean(_, let r) = $0 { !r.isEmpty } else { false } }), cleanService == nil { continue }
            if (try? await backend.rest("POST", "api/config/automation/config/\(s.id)", j)) != nil { oldScenarios.remove(s.id) }
        }
    }

    /// Recharge les scénarios modifiés depuis un autre appareil.
    func reloadScenarios() async { await loadScenarios(Set(entities.values.filter { $0.domain == "automation" }.map { $0["id"].text }.filter { $0.hasPrefix(Scenario.prefix) })) }

    func automation(_ s: Scenario) -> Entity? { entities.values.first { $0.domain == "automation" && $0["id"].text == s.id } }

    func save(_ s: Scenario) async throws {
        let isNew = automation(s) == nil
        _ = try await backend.rest("POST", "api/config/automation/config/\(s.id)", try s.automation(home: self))
        if let i = scenarios.firstIndex(where: { $0.id == s.id }) { scenarios[i] = s } else { scenarios.append(s) }
        if isNew { Presence.shared.refreshRegions(self) }
    }

    func delete(_ s: Scenario) async throws {
        _ = try await backend.rest("DELETE", "api/config/automation/config/\(s.id)", nil)
        scenarios.removeAll { $0.id == s.id }
        Presence.shared.refreshRegions(self)
    }

    /// Garde l'état actuel des appareils choisis sous un nom.
    func saveAmbiance(id: String?, name: String, icon: String, devices: [Device]) async throws {
        var ents: [String: JSON] = [:]
        for d in devices {
            let e = d.primary
            guard e.isKnown else { continue }
            var v: [String: JSON] = ["state": .string(e.isOn ? "on" : "off")]
            if e.isOn {
                switch e.domain {
                case "light":
                    v["brightness"] = e["brightness"]
                    // Home Assistant refuse toute la lampe si le mode est écrit sans la couleur qui va avec.
                    let mode = e["color_mode"].text, key = mode == "color_temp" ? "color_temp_kelvin" : mode + "_color"
                    if e.isWhite == (mode == "color_temp"), !e[key].isNull { v["color_mode"] = .string(mode); v[key] = e[key] }
                case "fan":
                    v["oscillating"] = e["oscillating"]
                    v["preset_mode"] = e["preset_mode"]
                    if let n = d.fineSpeed {
                        // Un pourcentage ferait quitter « Manuel » au purificateur : on retient sa vitesse fine.
                        if e["preset_mode"].string == d.manualPreset, n.isKnown { ents[n.id] = .object(["state": .string(n.state)]) }
                        else if e["preset_mode"].string == d.fixedPreset { v["percentage"] = e["percentage"] }
                    } else if d.kind != .purifier || e["preset_mode"].isNull { v["percentage"] = e["percentage"] }
                default: break
                }
            }
            ents[e.id] = .object(v.filter { !$0.value.isNull })
        }
        guard !ents.isEmpty else { throw HAError.server("Aucun de ces appareils n'est joignable pour l'instant.") }
        let key = id ?? "logis_\(UUID().uuidString.lowercased().prefix(8))"
        _ = try await backend.rest("POST", "api/config/scene/config/\(key)", ["name": .string(name), "icon": .string(icon), "entities": .object(ents)])
    }
    func deleteAmbiance(_ e: Entity) async throws {
        _ = try await backend.rest("DELETE", "api/config/scene/config/\(e["id"].text)", nil)
    }

    // MARK: Messages

    private func receiveNotice(_ e: JSON) {
        let list = e["notifications"].object
        switch e["type"].string {
        case "current": notices = list.values.compactMap(Self.notice)
        case "added", "updated":
            for n in list.values.compactMap(Self.notice) { notices.removeAll { $0.id == n.id }; notices.append(n) }
        case "removed": notices.removeAll { list[$0.id] != nil }
        default: break
        }
        notices.sort { $0.date > $1.date }
    }
    private static func notice(_ n: JSON) -> Notice? {
        guard let id = n["notification_id"].string else { return nil }
        // Xiaomi Home y met des identifiants et des consignes pour son propre écran ; HestiaVestia montre déjà les appareils injoignables.
        guard !id.hasSuffix("dev_list_changed") else { return nil }
        return Notice(id: id, title: n["title"].string ?? "Message", message: n["message"].string ?? "", date: Dates.parse(n["created_at"].string) ?? Date())
    }
    func dismiss(_ n: Notice) {
        notices.removeAll { $0.id == n.id }
        perform { [backend] in try await backend.callService("persistent_notification", "dismiss", ["notification_id": .string(n.id)], entities: []) }
    }
}

enum Dates {
    static func parse(_ s: String?) -> Date? {
        guard let s else { return nil }
        return (try? Date(s, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .colon)))
            ?? (try? Date(s, strategy: .iso8601))
    }
    static func iso(_ d: Date) -> String { d.formatted(.iso8601) }
}
