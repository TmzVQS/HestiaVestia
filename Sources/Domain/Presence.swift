import Foundation
import CoreLocation
#if os(iOS)
import UIKit
#endif

/// Envoie les arrivées et les départs de l'iPhone au serveur, même quand l'app est fermée.
/// iOS surveille des zones à la place de l'app : aucune position n'est suivie en continu.
@MainActor @Observable
final class Presence: NSObject {
    static let shared = Presence()

    struct Registration: Codable, Equatable { var webhook: String; var deviceID: String; var name: String }
    struct Report: Codable, Equatable { var date: Date; var text: String; var ok: Bool }
    struct Zone: Codable, Equatable { var id: String; var name: String; var lat: Double; var lon: Double; var radius: Double }

    private(set) var registration: Registration?
    private(set) var lastReport: Report?
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    private(set) var busy = false
    private(set) var monitored: [Zone] = []

    @ObservationIgnored private var manager: CLLocationManager?
    /// Gestionnaire à part pour le GPS : l'arrêter sur le premier couperait aussi la surveillance des déplacements.
    @ObservationIgnored private var gps: CLLocationManager?
    @ObservationIgnored private var fixWaiters: [CheckedContinuation<CLLocation?, Never>] = []
    @ObservationIgnored private var fixTimer: Task<Void, Never>?
    @ObservationIgnored private var best: CLLocation?
    @ObservationIgnored private var lastInside: [String: Bool]
    @ObservationIgnored private let store = UserDefaults.standard

    var isSupported: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }
    var isEnabled: Bool { registration != nil }
    var isReady: Bool { isEnabled && authorization == .authorizedAlways }

    private override init() {
        lastInside = UserDefaults.standard.dictionary(forKey: "presence.inside") as? [String: Bool] ?? [:]
        super.init()
        registration = Vault.load(Registration.self, "presence")
        lastReport = store.data(forKey: "presence.last").flatMap { try? JSONDecoder().decode(Report.self, from: $0) }
        monitored = store.data(forKey: "presence.zones").flatMap { try? JSONDecoder().decode([Zone].self, from: $0) } ?? []
    }

    /// À appeler dès le lancement : c'est ainsi qu'iOS remet l'événement qui a réveillé l'app.
    func launch() {
        guard isSupported, registration != nil else { return }
        prepare()
        if hasPending { Task { await report(nil) } }
    }

    private func prepare() {
        guard manager == nil else { return }
        let m = CLLocationManager()
        m.delegate = self
        manager = m
        let g = CLLocationManager()
        g.delegate = self
        g.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        gps = g
        authorization = m.authorizationStatus
    }

    // MARK: Activation

    func enable(_ home: Home) async throws {
        #if os(iOS)
        guard !home.isDemo else { throw HAError.server("La localisation se règle avec ta vraie maison, pas dans la démo.") }
        busy = true
        defer { busy = false }
        prepare()
        if authorization == .notDetermined { manager?.requestWhenInUseAuthorization() }
        let id = store.string(forKey: "presence.device") ?? UUID().uuidString
        store.set(id, forKey: "presence.device")
        let name = UIDevice.current.name
        let r = try await home.backend.rest("POST", "api/mobile_app/registrations", [
            "device_id": .string(id), "app_id": "io.github.tmzvqs.logis", "app_name": "HestiaVestia",
            "app_version": .string(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"),
            "device_name": .string(name), "manufacturer": "Apple", "model": .string(UIDevice.current.model),
            "os_name": "iOS", "os_version": .string(UIDevice.current.systemVersion), "supports_encryption": false])
        guard let hook = r["webhook_id"].string else { throw HAError.server("Home Assistant n'a pas accepté cet iPhone.") }
        let reg = Registration(webhook: hook, deviceID: id, name: name)
        Vault.save(reg, "presence")
        registration = reg
        refreshRegions(home)
        try await linkPerson(home)
        Task { await report(nil) }
        #endif
    }

    /// Rattache le suivi de cet iPhone à la personne connectée.
    private func linkPerson(_ home: Home) async throws {
        // Home Assistant fait déjà ce lien à l'inscription ; seul un administrateur peut le corriger.
        guard home.isAdmin, let reg = registration else { return }
        // L'entité de suivi apparaît juste après l'inscription.
        for _ in 0..<10 {
            let list = try await home.backend.send("config/device_registry/list").array
            let dev = list.first { $0["identifiers"].array.contains { $0[1].string == reg.deviceID } }?["id"].string
            let ents = try await home.backend.send("config/entity_registry/list").array
            if let dev, let t = ents.first(where: { $0["device_id"].string == dev && ($0["entity_id"].string ?? "").hasPrefix("device_tracker.") })?["entity_id"].string {
                let persons = try await home.backend.send("person/list")["storage"].array
                guard let p = persons.first(where: { $0["user_id"].string == home.userID }), let pid = p["id"].string else {
                    throw HAError.server("Ton compte n'est lié à aucune personne dans Home Assistant (Paramètres › Personnes).")
                }
                let have = p["device_trackers"].strings
                if !have.contains(t) {
                    _ = try await home.backend.send("person/update", ["person_id": .string(pid), "name": p["name"], "user_id": p["user_id"], "picture": p["picture"],
                                                                      "device_trackers": JSON(have + [t])])
                }
                return
            }
            try await Task.sleep(for: .milliseconds(600))
        }
        throw HAError.server("Home Assistant n'a pas encore créé le suivi de cet iPhone. Réessaie dans un instant.")
    }

    func askAlways() { prepare(); manager?.requestAlwaysAuthorization() }

    func disable() {
        manager?.monitoredRegions.forEach { manager?.stopMonitoring(for: $0) }
        #if os(iOS)
        manager?.stopMonitoringSignificantLocationChanges()
        #endif
        Vault.save(Registration?.none, "presence")
        registration = nil
        monitored = []
        lastInside = [:]
        ["presence.zones", "presence.last", "presence.pending", "presence.inside"].forEach { store.removeObject(forKey: $0) }
        lastReport = nil
    }

    // MARK: Zones

    func connected(_ home: Home) {
        guard isEnabled, !home.isDemo else { return }
        refreshRegions(home)
        Task { await report(nil) }
    }

    func refreshRegions(_ home: Home) {
        #if os(iOS)
        guard isEnabled, isSupported, !home.isDemo, let manager else { return }
        let used = Set(home.scenarios.flatMap(\.usedEntities))
        // iOS accepte 20 zones au plus : la maison et celles des scénarios passent en premier.
        let zones = home.zones.compactMap { z -> Zone? in
            guard let la = z["latitude"].double, let lo = z["longitude"].double, let r = z["radius"].double else { return nil }
            return Zone(id: z.id, name: z.friendlyName, lat: la, lon: lo, radius: r)
        }
        .sorted { a, b in
            func rank(_ z: Zone) -> Int { z.id == "zone.home" ? 0 : used.contains(z.id) ? 1 : 2 }
            return (rank(a), a.id) < (rank(b), b.id)
        }
        .prefix(20)
        monitored = Array(zones)
        store.set(try? JSONEncoder().encode(monitored), forKey: "presence.zones")
        let keep = Set(zones.map(\.id))
        for r in manager.monitoredRegions where !keep.contains(r.identifier) { manager.stopMonitoring(for: r) }
        for z in zones {
            // En dessous de 100 m, iOS détecte mal les passages.
            let r = CLCircularRegion(center: .init(latitude: z.lat, longitude: z.lon), radius: max(100, z.radius), identifier: z.id)
            r.notifyOnEntry = true
            r.notifyOnExit = true
            manager.startMonitoring(for: r)
        }
        // Filet de sécurité : renvoie un départ resté bloqué dès que le réseau revient.
        manager.startMonitoringSignificantLocationChanges()
        #endif
    }

    // MARK: Envoi

    private var hasPending: Bool { store.bool(forKey: "presence.pending") }

    private static func granted(_ s: CLAuthorizationStatus) -> Bool {
        #if os(iOS)
        s == .authorizedAlways || s == .authorizedWhenInUse
        #else
        s == .authorizedAlways
        #endif
    }

    private func locate() async -> CLLocation? {
        guard let gps, Self.granted(gps.authorizationStatus) else { return nil }
        return await withCheckedContinuation { c in
            fixWaiters.append(c)
            guard fixWaiters.count == 1 else { return }
            best = nil
            #if os(iOS)
            gps.allowsBackgroundLocationUpdates = true
            #endif
            gps.startUpdatingLocation()
            fixTimer = Task { try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { deliver(best) } }
        }
    }

    /// Le GPS s'affine en quelques secondes : on s'arrête dès que c'est assez précis.
    private func refine(_ l: CLLocation) {
        guard l.horizontalAccuracy >= 0, abs(l.timestamp.timeIntervalSinceNow) < 60 else { return }
        if best == nil || l.horizontalAccuracy <= best!.horizontalAccuracy { best = l }
        if l.horizontalAccuracy <= 50 { deliver(l) }
    }

    /// Deuxième détecteur, indépendant des zones d'iOS : compare chaque déplacement important au dernier envoi.
    private func moved(_ l: CLLocation) async {
        let now = Self.membership(l, monitored)
        if hasPending || now.contains(where: { lastInside[$0.key] != $0.value }) { await report(nil) }
    }

    /// Zones dont on est sûr d'être dedans ou dehors, compte tenu de la précision.
    nonisolated static func membership(_ l: CLLocation, _ zones: [Zone]) -> [String: Bool] {
        var out: [String: Bool] = [:]
        for z in zones {
            let d = l.distance(from: CLLocation(latitude: z.lat, longitude: z.lon)), a = max(0, l.horizontalAccuracy)
            if d + min(a, z.radius / 2) <= z.radius { out[z.id] = true } else if d - a > z.radius { out[z.id] = false }
        }
        return out
    }

    /// Point cohérent avec ce qu'iOS vient d'annoncer, même si le GPS hésite à la limite de la zone.
    nonisolated static func settle(_ fix: CLLocation?, zone: Zone, inside: Bool) -> (lat: Double, lon: Double, accuracy: Double) {
        let center = CLLocation(latitude: zone.lat, longitude: zone.lon)
        let d = fix.map { $0.distance(from: center) }
        if inside {
            if let fix, let d, d < zone.radius { return (fix.coordinate.latitude, fix.coordinate.longitude, max(1, fix.horizontalAccuracy)) }
            return (zone.lat, zone.lon, 10)
        }
        // Home Assistant tient compte de la précision : il faut être nettement dehors.
        if let fix, let d, d - max(0, fix.horizontalAccuracy) > zone.radius { return (fix.coordinate.latitude, fix.coordinate.longitude, max(1, fix.horizontalAccuracy)) }
        let away = zone.radius * 1.3 + 50
        return (zone.lat + away / 111_320, zone.lon, 10)
    }

    /// `event` : la zone qu'iOS vient de signaler. Sans événement, on envoie simplement la position actuelle.
    func report(_ event: (zone: Zone, inside: Bool)?) async {
        #if os(iOS)
        guard let reg = registration, let cred = Vault.load(Credentials.self, "session") else { return }
        store.set(true, forKey: "presence.pending")
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        task = app.beginBackgroundTask { app.endBackgroundTask(task); task = .invalid }
        defer { if task != .invalid { app.endBackgroundTask(task) } }

        let fix = await locate()
        let p: (lat: Double, lon: Double, accuracy: Double)
        if let event { p = Self.settle(fix, zone: event.zone, inside: event.inside) }
        else if let fix { p = (fix.coordinate.latitude, fix.coordinate.longitude, max(1, fix.horizontalAccuracy)) }
        else {
            finish(Report(date: Date(), text: "Position introuvable pour l'instant", ok: false))
            return
        }
        let text = event.map { "\($0.inside ? "Arrivée" : "Départ") : \($0.zone.name)" } ?? "Position envoyée"
        do {
            _ = try await HAClient(cred).webhook(reg.webhook, ["type": "update_location", "data": [
                "gps": [JSON(p.lat), JSON(p.lon)], "gps_accuracy": JSON(Int(p.accuracy.rounded(.up)))]])
            store.set(false, forKey: "presence.pending")
            lastInside.merge(Self.membership(CLLocation(coordinate: .init(latitude: p.lat, longitude: p.lon), altitude: 0, horizontalAccuracy: p.accuracy, verticalAccuracy: 0, timestamp: Date()), monitored)) { $1 }
            store.set(lastInside, forKey: "presence.inside")
            finish(Report(date: Date(), text: text, ok: true))
        } catch HAError.http(410) {
            disable()
            finish(Report(date: Date(), text: "Cet iPhone a été retiré de Home Assistant", ok: false))
        } catch {
            finish(Report(date: Date(), text: text + " : serveur injoignable, nouvel essai au prochain déplacement", ok: false))
        }
        #endif
    }

    private func finish(_ r: Report) {
        lastReport = r
        store.set(try? JSONEncoder().encode(r), forKey: "presence.last")
    }

    private func deliver(_ l: CLLocation?) {
        fixTimer?.cancel()
        #if os(iOS)
        gps?.stopUpdatingLocation()
        gps?.allowsBackgroundLocationUpdates = false
        #endif
        let w = fixWaiters
        fixWaiters = []
        w.forEach { $0.resume(returning: l) }
    }
}

extension Presence: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let s = m.authorizationStatus
        Task { @MainActor in
            let was = authorization
            authorization = s
            if was == .notDetermined, Self.granted(s), isEnabled { await report(nil) }
        }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        Task { @MainActor in
            guard let last = l.last else { return }
            if fixWaiters.isEmpty { await moved(last) } else { refine(last) }
        }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError e: Error) {
        // « Position inconnue » est passager : iOS continue de chercher.
        if (e as? CLError)?.code == .locationUnknown { return }
        Task { @MainActor in deliver(best) }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didEnterRegion r: CLRegion) { cross(r.identifier, true) }
    nonisolated func locationManager(_ m: CLLocationManager, didExitRegion r: CLRegion) { cross(r.identifier, false) }
    nonisolated private func cross(_ id: String, _ inside: Bool) {
        Task { @MainActor in if let z = monitored.first(where: { $0.id == id }) { await report((z, inside)) } }
    }
}
