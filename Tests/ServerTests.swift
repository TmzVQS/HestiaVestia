import XCTest
@testable import Logis

/// Contre un vrai Home Assistant : `TestServer/run.sh`, puis TEST_RUNNER_LOGIS_HA=http://127.0.0.1:18123.
final class ServerTests: XCTestCase {
    private var base: URL!
    override func setUpWithError() throws {
        guard let s = ProcessInfo.processInfo.environment["LOGIS_HA"], let u = URL(string: s) else { throw XCTSkip("pas de serveur de test") }
        base = u
        continueAfterFailure = false
    }

    @MainActor private func connect() async throws -> (Home, Credentials) {
        guard case .done(let c) = try await HALogin(base: base).start(user: "test", password: "test-logis") else { throw HAError.wrongCredentials }
        let h = Home(HAClient(c))
        await h.start()
        try await until { h.loaded && h.status.isOnline && h.devices.count >= 6 && !h.userID.isEmpty && !h.config.isNull }
        return (h, c)
    }

    func testWrongPasswordAndWrongServer() async throws {
        let f = try await HALogin(base: base).probe(); XCTAssertEqual(f, .ready(base))
        do { _ = try await HALogin(base: base).start(user: "test", password: "non"); XCTFail() } catch { XCTAssertEqual(error as? HAError, .wrongCredentials) }
        do { _ = try await HALogin.find("http://127.0.0.1:1"); XCTFail() } catch { XCTAssertEqual(error as? HAError, .unreachable) }
    }

    @MainActor func testDevicesAndCommands() async throws {
        let (h, _) = try await connect()
        XCTAssertEqual(Dictionary(grouping: h.devices, by: \.kind).mapValues(\.count), [.light: 2, .purifier: 1, .fan: 1, .vacuum: 1, .sensor: 1])
        let air = h.devices.first { $0.kind == .purifier }!
        XCTAssertEqual(air.pm25?.number, 9); XCTAssertEqual(air.humidity?.number, 47); XCTAssertEqual(air.consumables.count, 1)
        XCTAssertEqual(air.label(air.humidity!), "Humidity")
        let l = h.entity("light.ampoule_salon")!
        h.call(l, "turn_on", ["brightness_pct": 50, "hs_color": [120, 100]], expect: "on", ["brightness": 128])
        try await until { l.isOn && l["hs_color"][0].double == 120 }
        h.set(l, on: false)
        try await Task.sleep(for: .seconds(1)); XCTAssertFalse(l.isOn)
        // Commande refusée : l'affichage revient en arrière et l'erreur est montrée.
        h.call(l, "service_inconnu", expect: "on")
        try await until { h.toast?.isError == true && !l.isOn }
        // Pièces, réglages partagés, carte
        let a = try await h.createArea("Test \(Int.random(in: 0...99_999))")
        try await h.update(air, area: .some(a)); try await until { h.device(air.id)?.areaID == a }
        try await h.deleteArea(a); try await until { h.area(a) == nil }
        h.prefs.favorites = [air.id]
        try await Task.sleep(for: .seconds(1.2))
        let (h2, _) = try await connect(); try await until { h2.prefs.favorites == [air.id] }
        let m = h.vacuum!.map!
        XCTAssertEqual(VacuumMap(m)?.rooms.map(\.name), ["Salon", "Cuisine", "Chambre", "Salle de bain"])
        let png = try await h.backend.data("api/camera_proxy/\(m.id)"); XCTAssertGreaterThan(png.count, 500)
        XCTAssertNotNil(h.cleanService)
        h.cleanRooms(h.vacuum!, [1, 2]); try await until { h.vacuum!.primary.state == "cleaning" }
        try await Task.sleep(for: .seconds(1)); XCTAssertEqual(h.vacuum!.primary.state, "cleaning")
        h.set(h.vacuum!.primary, on: false)
        await h.energy.refresh(h, force: true); XCTAssertNotNil(h.energy.hours[air.id])
        let pm = try await h.series(air.pm25!.id, .day); XCTAssertGreaterThan(pm.count, 0)
    }

    /// Home Assistant valide chaque scénario à l'enregistrement : toutes les formes possibles doivent passer.
    @MainActor func testEveryShapeIsAccepted() async throws {
        let (h, _) = try await connect()
        let me = h.me!.id, lamp = "light.ampoule_salon"
        let all: [Criterion] = [.inZone(person: me, zone: "zone.home"), .inZone(person: nil, zone: "zone.home"), .nobodyHome, .window(from: .clock(60), to: .clock(120), days: [1, 2]), .window(from: .sunset(-30), to: .sunrise(15), days: [6, 7]),
                                .occupied(sensor: "binary_sensor.presence_salon", grace: 2), .isOn(entity: "fan.ventilateur", on: false), .level(entity: "sensor.mi_air_purifier_3h_humidity", above: false, value: 40.5, minutes: 3)]
        let steps: [Logis.Step] = [.power(entities: [lamp, "fan.ventilateur", "vacuum.robot_vacuum_s10"], on: true), .light(entities: [lamp], brightness: 5, color: .white(kelvin: 2700)), .light(entities: [lamp], brightness: 5, color: .color(hue: 10, sat: 50)), .light(entities: [lamp], brightness: 9, color: nil),
                             .fan(entity: "fan.ventilateur", speed: 30, preset: nil), .fan(entity: "fan.mi_air_purifier_3h", speed: nil, preset: "Auto"), .clean(entity: "vacuum.robot_vacuum_s10", rooms: [1, 3]), .clean(entity: "vacuum.robot_vacuum_s10", rooms: []), .wait(minutes: 90), .message("{{ 1 + 1 }} et « ça »")]
        for mode in [Scenario.Mode.always, .moment] {
            var s = Scenario(name: "Tout \(mode.rawValue)", icon: "house.fill", mode: mode, triggers: all, criteria: all, steps: steps, undoAfter: 10)
            try await h.save(s)
            try await until { h.automation(s) != nil }
            XCTAssertEqual(h.automation(s)?.state, "on", "Home Assistant a refusé le scénario")
            XCTAssertFalse(s.summary(h).contains("supprimé"), s.summary(h))
            s.name = "Renommé"; try await h.save(s)
            try await until { h.automation(s)?.friendlyName == "Renommé" }
            await h.reloadScenarios()
            XCTAssertTrue(h.scenarios.contains(s))
            try await h.delete(s)
            try await until { h.automation(s) == nil }
        }
    }

    /// Le cas demandé : dans le périmètre et dans la plage horaire, ça s'allume ; je m'éloigne, ça s'éteint.
    @MainActor func testArrivalAndDeparture() async throws {
        let (h, c) = try await connect()
        let l = h.entity("light.ampoule_chambre")!, id = UUID().uuidString
        let r = try await h.backend.rest("POST", "api/mobile_app/registrations", ["device_id": .string(id), "app_id": "io.github.tmzvqs.logis", "app_name": "Logis", "app_version": "1", "device_name": .string("iPhone test"), "manufacturer": "Apple", "model": "iPhone", "os_name": "iOS", "os_version": "27", "supports_encryption": false])
        let hook = r["webhook_id"].string!
        var tracker: String?
        for _ in 0..<20 where tracker == nil {
            let dev = try await h.backend.send("config/device_registry/list").array.first { $0["identifiers"].array.contains { $0[1].string == id } }?["id"].string
            tracker = try await h.backend.send("config/entity_registry/list").array.first { dev != nil && $0["device_id"].string == dev && $0["entity_id"].text.hasPrefix("device_tracker.") }?["entity_id"].string
            try await Task.sleep(for: .milliseconds(200))
        }
        let p = try await h.backend.send("person/list")["storage"][0]
        _ = try await h.backend.send("person/update", ["person_id": p["id"], "name": p["name"], "user_id": p["user_id"], "picture": p["picture"], "device_trackers": [.string(tracker!)]])
        let zone = Presence.Zone(id: "zone.home", name: "Maison", lat: 48.8584, lon: 2.2945, radius: 100)
        func go(_ inside: Bool) async throws {
            let q = Presence.settle(nil, zone: zone, inside: inside)
            _ = try await HAClient(c).webhook(hook, ["type": "update_location", "data": ["gps": [JSON(q.lat), JSON(q.lon)], "gps_accuracy": JSON(Int(q.accuracy))]])
            try await until { h.me?.state == (inside ? "home" : "not_home") }
        }
        try await go(false)
        h.set(l, on: false)
        let m = Calendar.current.dateComponents([.hour, .minute], from: Date()), now = m.hour! * 60 + m.minute!
        func window(_ a: Int, _ b: Int) -> Criterion { .window(from: .clock((now + a + 1440) % 1440), to: .clock((now + b + 1440) % 1440), days: Criterion.everyDay) }
        // Hors de la plage horaire : rien ne doit s'allumer.
        var s = Scenario(name: "Arrivée", icon: "house.fill", mode: .always, criteria: [.inZone(person: h.me!.id, zone: "zone.home"), window(120, 240)], steps: [.light(entities: [l.id], brightness: 70, color: nil)])
        try await h.save(s); try await until { h.automation(s) != nil }
        try await go(true); try await Task.sleep(for: .seconds(1.5)); XCTAssertFalse(l.isOn, "allumé hors plage")
        // Allumée à la main puis arrivée hors plage : elle ne doit pas s'éteindre.
        try await go(false); try await Task.sleep(for: .seconds(1)); h.set(l, on: true); try await Task.sleep(for: .seconds(1))
        try await go(true); try await Task.sleep(for: .seconds(1.5)); XCTAssertTrue(l.isOn, "éteint à l'arrivée")
        try await go(false); try await until { !l.isOn }
        // Dans la plage.
        s.criteria[1] = window(-60, 120); try await h.save(s); try await Task.sleep(for: .seconds(1))
        try await go(true); try await until { l.isOn }
        XCTAssertEqual(l.brightness, 0.7, accuracy: 0.02)
        try await go(false); try await until { !l.isOn }
        try await h.delete(s)
        // Déjà à la maison quand la plage commence : ça s'allume à l'heure, et s'éteint à la fin.
        try await go(true)
        let sec = Calendar.current.component(.second, from: Date())
        if sec > 50 { try await Task.sleep(for: .seconds(62 - sec)) }
        let n = Calendar.current.dateComponents([.hour, .minute], from: Date()), nn = n.hour! * 60 + n.minute!
        s = Scenario(name: "À l'heure", icon: "clock.fill", mode: .always, criteria: [.inZone(person: h.me!.id, zone: "zone.home"), .window(from: .clock((nn + 1) % 1440), to: .clock((nn + 2) % 1440), days: Criterion.everyDay)], steps: [.power(entities: [l.id], on: true)])
        try await h.save(s)
        try await until(75) { l.isOn }; try await until(75) { !l.isOn }
        try await h.delete(s)
    }

    @MainActor func testRoomPresence() async throws {
        let (h, _) = try await connect()
        let l = h.entity("light.ampoule_salon")!, occ = "binary_sensor.presence_salon"
        h.set(l, on: false)
        let s = Scenario(name: "Pièce", icon: "figure.walk.motion", mode: .always, criteria: [.occupied(sensor: occ, grace: 0)], steps: [.power(entities: [l.id], on: true)])
        try await h.save(s); try await until { h.automation(s) != nil }
        func presence(_ v: String) async throws { _ = try await h.backend.rest("POST", "api/states/\(occ)", ["state": .string(v), "attributes": ["device_class": "occupancy", "friendly_name": "Présence salon"]]) }
        try await presence("on"); try await until { l.isOn }
        try await presence("off"); try await until { !l.isOn }
        try await h.delete(s)
    }

    @MainActor func testAmbianceZoneAndMessage() async throws {
        let (h, _) = try await connect()
        let l = h.entity("light.ampoule_salon")!
        h.call(l, "turn_on", ["brightness_pct": 30, "color_temp_kelvin": 2700]); try await until { l.isOn && abs(l.brightness - 0.3) < 0.02 }
        try await h.saveAmbiance(id: nil, name: "Soirée", icon: "mdi:sofa", devices: h.devices.filter { $0.kind == .light })
        try await until { h.ambiances.contains { $0.friendlyName == "Soirée" } }
        h.call(l, "turn_on", ["brightness_pct": 100]); try await until { l.brightness > 0.95 }
        let sc = h.ambiances.first { $0.friendlyName == "Soirée" }!
        h.call(sc, "turn_on", ["transition": 1]); try await until { abs(l.brightness - 0.3) < 0.02 }
        try await h.deleteAmbiance(sc); try await until { !h.ambiances.contains { $0.id == sc.id } }
        let z = try await h.createZone("Autour \(Int.random(in: 0...9999))", radius: 500)
        XCTAssertEqual(h.entity(z)?["radius"].double, 500)
        try await h.backend.callService("persistent_notification", "create", ["title": "Logis", "message": "Bonjour"], entities: [])
        try await until { h.notices.contains { $0.message == "Bonjour" } }
        h.dismiss(h.notices.first { $0.message == "Bonjour" }!); try await Task.sleep(for: .seconds(1)); XCTAssertFalse(h.notices.contains { $0.message == "Bonjour" })
    }

    @MainActor func testAddDeviceForms() async throws {
        let (h, _) = try await connect()
        let list = try await h.integrations()
        for id in ["yeelight", "xiaomi_miio", "logis_sim", "hue", "shelly"] { XCTAssertTrue(list.contains { $0.id == id }, id) }
        let y = try await h.startFlow("yeelight"); XCTAssertEqual(y.fields.map(\.name), ["host"]); h.cancelFlow(y.id)
        let x = try await h.startFlow("xiaomi_miio"); XCTAssertFalse(x.needsBrowser); XCTAssertEqual(x.fields.count, 4)
        let manual = try await h.submitFlow(x.id, ["cloud_country": "de", "manual": true]); XCTAssertEqual(Set(manual.fields.map(\.name)), ["host", "token"]); h.cancelFlow(x.id)
        let f = try await h.startFlow("logis_sim")
        let bad = try await h.submitFlow(f.id, ["host": "1.1.1.1", "token": "faux", "region": "de", "local": true]); XCTAssertEqual(bad.errors["token"], "invalid_auth"); h.cancelFlow(f.id)
        let t = await h.translations("xiaomi_miio"); XCTAssertNotNil(x.text(t, "error.cannot_connect"))
    }

    /// Coupure du serveur : l'app doit revenir seule, avec un état à jour.
    @MainActor func testReconnects() async throws {
        let (h, _) = try await connect()
        let client = h.backend as! HAClient
        await client.dropForTests()
        try await until { !h.status.isOnline }
        try await until { h.status.isOnline }
        try await Task.sleep(for: .seconds(1))
        let l = h.entity("light.ampoule_salon")!; let was = l.isOn
        h.toggle(l); try await Task.sleep(for: .seconds(1)); XCTAssertEqual(l.isOn, !was)
    }
}
