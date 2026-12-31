import XCTest
import Network
@testable import HestiaVestia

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

    @MainActor func testPurifierSpeed() async throws {
        let (h, _) = try await connect()
        func air() -> Device { h.devices.first { $0.kind == .purifier }! }
        XCTAssertNotNil(air().fineSpeed)
        h.set(air().primary, on: false); try await until { !air().primary.isOn }
        try await Task.sleep(for: .seconds(1))
        for v in [3.0, 12] { // la première fois, il est éteint
            h.setFineSpeed(air(), v); try await Task.sleep(for: .seconds(9)) // passé 8 s, une valeur non confirmée serait annulée
            XCTAssertTrue(air().primary.isOn); XCTAssertEqual(air().fineSpeed?.number, v); XCTAssertEqual(air().primary["preset_mode"].string, "Manuel")
        }
    }

    /// Ambiance et scénario redonnent exactement ce qui a été réglé, sur des appareils qui se comportent comme les vrais.
    @MainActor func testAmbianceAndScenarioKeepTheSettings() async throws {
        let (h, _) = try await connect()
        func dev(_ k: DeviceKind) -> Device { h.devices.first { $0.kind == k }! }
        let lamp = h.entity("light.ampoule_salon")!, fan = dev(.fan).primary
        h.call(lamp, "turn_on", ["brightness_pct": 40, "hs_color": [120, 100]]); h.call(fan, "turn_on", ["percentage": 75]); h.setFineSpeed(dev(.purifier), 11)
        try await until { lamp["color_mode"].string == "rgb" && fan["percentage"].int == 75 && dev(.purifier).primary["preset_mode"].string == "Manuel" && dev(.purifier).fineSpeed?.number == 11 }
        try await h.saveAmbiance(id: "logis_audit", name: "Audit", icon: "mdi:sofa", devices: [h.device(owning: lamp.id)!, dev(.fan), dev(.purifier)])
        try await until { h.ambiances.contains { $0.friendlyName == "Audit" } }
        h.call(lamp, "turn_on", ["brightness_pct": 100, "color_temp_kelvin": 4000]); h.call(fan, "set_percentage", ["percentage": 25]); h.setPreset(dev(.purifier).primary, "Auto"); h.call(dev(.purifier).fineSpeed!, "set_value", ["value": 2])
        try await until { lamp["color_mode"].string == "color_temp" && fan["percentage"].int == 25 && dev(.purifier).primary["preset_mode"].string == "Auto" && dev(.purifier).fineSpeed?.number == 2 }
        let scene = h.ambiances.first { $0.friendlyName == "Audit" }!
        h.call(scene, "turn_on")
        try await until { lamp["color_mode"].string == "rgb" && lamp["hs_color"][0].double == 120 && lamp["brightness"].int == 102 && fan["percentage"].int == 75 && dev(.purifier).primary["preset_mode"].string == "Manuel" && dev(.purifier).fineSpeed?.number == 11 }
        try await h.deleteAmbiance(scene)
        // Un scénario écrit par une ancienne version (un pourcentage) est réécrit à la connexion suivante.
        let s = Scenario(name: "Audit air", icon: "aqi.medium", mode: .moment, triggers: [.nobodyHome], steps: [.fan(entity: dev(.purifier).primary.id, speed: 100, preset: nil)])
        var old = try s.automationJSON(cleanService: nil, summary: "x").object; old["variables"] = ["logis_scenario": old["variables"]!["logis_scenario"]]
        _ = try await h.backend.rest("POST", "api/config/automation/config/\(s.id)", .object(old)); try await until { h.automation(s) != nil }
        let (h2, _) = try await connect(); try await until { h2.scenarios.contains { $0.id == s.id } }
        var now = JSON.null
        for _ in 0..<40 { now = try await h.backend.rest("GET", "api/config/automation/config/\(s.id)", nil); if now["variables"]["logis_version"].int == 2 { break }; try await Task.sleep(for: .milliseconds(250)) }
        XCTAssertEqual(now["actions"].array.map { $0["action"].string }, ["number.set_value", "fan.turn_on"]); XCTAssertEqual(now["alias"].string, "Audit air")
        h.runNow(s, h.automation(s)!); try await until { dev(.purifier).fineSpeed?.number == 14 && dev(.purifier).primary["preset_mode"].string == "Manuel" }
        try await h.delete(s)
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

    /// Un autre appareil se connecte avec le code, puis le code ne vaut plus rien.
    @MainActor func testPairingByCode() async throws {
        let (h, c) = try await connect()
        let before = try await Pairing.paired(h.backend)
        let t = try await Pairing.issue(h.backend, local: base, remote: nil)
        let read = try XCTUnwrap(Ticket(text: t.text)); XCTAssertEqual(read, t)
        let mine = try await Pairing.redeem(read, name: "iPhone d'essai")
        XCTAssertNotEqual(mine.longLivedToken, t.t)
        let added = try await Pairing.paired(h.backend).filter { before[$0.key] == nil }
        XCTAssertEqual(Array(added.values), ["iPhone d'essai"])
        await Pairing.clear(h.backend)
        do { _ = try await Pairing.redeem(read, name: "Voleur"); XCTFail("un code effacé doit être refusé") } catch { XCTAssertNotNil(error as? HAError) }
        let other = Home(HAClient(mine)); await other.start()
        try await until { other.loaded && other.status.isOnline && other.userID == h.userID }
        await other.backend.stop()
        // À la déconnexion, l'accès disparaît du serveur ; la session par mot de passe reste.
        await Pairing.forget(mine)
        let left = try await Pairing.paired(h.backend); XCTAssertEqual(left.count, before.count)
        await Pairing.forget(c)
        _ = try await h.backend.send("auth/current_user")
    }

    @MainActor func testInviteRightsAndRemoval() async throws {
        let (h, _) = try await connect()
        let c = try await h.invite("Élodie", admin: false, homeOnly: false, local: base)
        let members = try await h.members(), m = try XCTUnwrap(members.first { $0.name == "Élodie" })
        XCTAssertEqual(m.username?.hasPrefix("elodie"), true); XCTAssertFalse(m.admin); XCTAssertTrue(members.contains { $0.owner })
        let g = Home(HAClient(c)); await g.start()
        try await until { g.loaded && g.devices.count >= 6 && !g.userID.isEmpty && g.me != nil }
        XCTAssertFalse(g.isAdmin); XCTAssertEqual(g.me?.friendlyName, "Élodie")
        // Elle commande, mais ne règle pas.
        let l = g.entity("light.ampoule_salon")!
        g.set(l, on: true); try await until { h.entity("light.ampoule_salon")!.isOn }; g.set(l, on: false)
        do { _ = try await g.backups(); XCTFail() } catch { XCTAssertEqual(error as? HAError, .http(403)) }
        do { _ = try await g.members(); XCTFail() } catch { XCTAssertEqual(error as? HAError, .http(403)) }
        // Le code fait d'elle le deuxième appareil sans mot de passe.
        let t = try await Pairing.issue(g.backend, local: base, remote: nil)
        let phone = try await Pairing.redeem(t, name: "iPhone"); XCTAssertNotNil(phone.longLivedToken)
        try await h.setRights(m, admin: true, homeOnly: true)
        let after = try await h.members().first { $0.id == m.id }; XCTAssertEqual(after?.admin, true); XCTAssertEqual(after?.homeOnly, true)
        _ = try await h.reinvite(m, local: base)
        try await h.remove(m)
        let gone = try await h.members(); XCTAssertFalse(gone.contains { $0.name == "Élodie" })
        do { _ = try await Pairing.redeem(Ticket(u: base, r: nil, t: phone.longLivedToken!), name: "x"); XCTFail("compte effacé") } catch {}
        await g.backend.stop()
        let owner = try XCTUnwrap(gone.first { $0.owner })
        do { try await h.remove(owner); XCTFail() } catch {}
    }

    @MainActor func testBackupsAndCopies() async throws {
        let (h, _) = try await connect()
        let s0 = try await h.backups()
        try await h.setAutomaticBackups(true, agent: s0.agent)
        let s1 = try await h.backups(); XCTAssertTrue(s1.automatic); XCTAssertNotNil(s1.next); h.note(s1); XCTAssertFalse(h.needsBackup)
        try await h.setAutomaticBackups(false, agent: s0.agent)
        let s2 = try await h.backups(); XCTAssertFalse(s2.automatic)
        #if os(macOS)
        // Le Mac garde les plus récentes seulement, sans reprendre deux fois la même.
        let dir = FileManager.default.temporaryDirectory.appending(path: "logis-copies-\(UUID().uuidString)"), copies = BackupCopies(folder: dir)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for n in 1...6 { let u = dir.appending(path: "vieille\(n).tar"); try Data([1]).write(to: u); try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(Double(-n) * 86_400)], ofItemAtPath: u.path) }
        let b = try await h.backUp(name: "Copie")
        await copies.sync(h); await copies.sync(h)
        XCTAssertNil(copies.error); XCTAssertEqual(copies.list.count, BackupCopies.kept); XCTAssertTrue(copies.list[0].url.lastPathComponent.contains(b.id)); XCTAssertEqual(copies.list[0].size, b.size)
        #endif
        try await h.delete(b)
        let s3 = try await h.backups(); XCTAssertFalse(s3.list.contains { $0.id == b.id })
    }

    #if os(macOS)
    /// Toute la maison sur un serveur neuf, avec la même session.
    @MainActor func testMovesToANewServer() async throws {
        guard let n = ProcessInfo.processInfo.environment["LOGIS_HA_NEW"], let new = URL(string: n) else { throw XCTSkip("pas de serveur neuf") }
        guard case .new = try await HALogin(base: new).probe() else { throw XCTSkip("serveur déjà utilisé : relance TestServer/run.sh") }
        let (h, c) = try await connect()
        let area = "Atelier \(Int.random(in: 0...99_999))"
        _ = try await h.createArea(area)
        let file = FileManager.default.temporaryDirectory.appending(path: "logis-essai-\(UUID().uuidString).tar")
        defer { try? FileManager.default.removeItem(at: file) }
        let real = try await Mover.transfer(h, c, to: new, by: file) { print("étape :", $0) }
        // Home Assistant n'enregistre les sessions ouvertes que cinq minutes après son démarrage : ici, on se reconnecte.
        guard case .done(let again) = try await HALogin(base: real).start(user: "test", password: "test-logis") else { return XCTFail() }
        let h2 = Home(HAClient(again)); await h2.start()
        try await until(60) { h2.loaded && h2.status.isOnline && h2.devices.count >= 6 && !h2.userID.isEmpty }
        let moved = h2.areas.contains { $0.name == area }; XCTAssertTrue(moved); XCTAssertEqual(h2.userID, h.userID)
        await h2.backend.stop()
        // Un serveur qui a déjà un compte ne se laisse pas remplacer.
        do { _ = try await BackupFile.restore(file, on: base) { _ in }; XCTFail() } catch { XCTAssertNotNil(error as? HAError) }
    }
    #endif

    /// Les commandes des fiches, sur un appareil de chaque genre (ALL=1 TestServer/run.sh).
    @MainActor func testEveryKindOfDevice() async throws {
        let (h, _) = try await connect()
        func e(_ d: String, _ ok: (Entity) -> Bool = { _ in true }) -> Entity? { h.entities.values.filter { $0.domain == d && $0.isKnown && ok($0) }.min { $0.id < $1.id } }
        guard let climate = e("climate", { $0["temperature"].double != nil }) else { throw XCTSkip("serveur sans tous les genres") }
        let kinds = Set(h.devices.map(\.kind)); print("étape : genres", kinds.map(\.rawValue).sorted())
        var calls: [(Entity?, String, [String: JSON])] = [(climate, "set_temperature", ["temperature": 21]), (climate, "set_hvac_mode", ["hvac_mode": "off"])]
        let cover = e("cover", { $0["current_position"].double != nil })
        calls += [(cover, "open_cover", [:]), (cover, "stop_cover", [:]), (cover, "set_cover_position", ["position": 40]), (cover, "close_cover", [:])]
        let media = e("media_player", { $0["volume_level"].double != nil })
        calls += [(media, "media_play_pause", [:]), (media, "volume_set", ["volume_level": 0.3])]
        let hum = e("humidifier", { $0["humidity"].double != nil }); calls += [(hum, "set_humidity", ["humidity": 50])]
        calls += [(e("lock"), "lock", [:]), (e("lawn_mower"), "start_mowing", [:]), (e("lawn_mower"), "pause", [:]), (e("lawn_mower"), "dock", [:])]
        calls += [(e("valve", { ($0["supported_features"].int ?? 0) & 4 != 0 }), "set_valve_position", ["position": 30]), (e("valve"), "open_valve", [:]), (e("valve"), "close_valve", [:])]
        calls += [(e("alarm_control_panel"), "alarm_arm_away", ["code": "1234"]), (e("alarm_control_panel"), "alarm_disarm", ["code": "1234"])]
        calls += [(e("time"), "set_value", ["time": "07:30:00"]), (e("water_heater"), "set_temperature", ["temperature": 50]), (e("vacuum"), "start", [:])]
        for (x, s, d) in calls {
            guard let x else { print("étape : absent", s); continue }
            do { try await h.backend.callService(x.domain, s, d, entities: [x.id]) } catch { print("étape : REFUS", x.id, s, error.localizedDescription) }
        }
        if let t = cover { h.set(t, on: true); try await until { t.state == "opening" || t.state == "open" } }
        if let m = e("lawn_mower") { h.set(m, on: true); try await until { m.isOn } }
        if let c = e("camera") { let d = try await h.backend.data("api/camera_proxy/\(c.id)"); XCTAssertGreaterThan(d.count, 500) }
        // Les mots viennent de Home Assistant : aucune marque à traduire à la main.
        try await until { !Labels.server.isEmpty }
        let s = try XCTUnwrap(e("select", { $0.registry.translationKey != nil })); let word = Labels.option(s, s["options"].strings.first ?? ""); print("étape : mot", s.id, word); XCTAssertNotEqual(word, Labels.word(s["options"].strings.first ?? ""))
        for d in h.devices { for x in d.entities { XCTAssertFalse(d.label(x).isEmpty); _ = Labels.state(x) } }
    }

    /// Revenir en arrière sur le même serveur : ce qui a été ajouté depuis disparaît.
    @MainActor func testRestoreInPlace() async throws {
        let (h, _) = try await connect()
        let b = try await h.backUp(name: "Avant")
        let area = "Erreur \(Int.random(in: 0...99_999))"
        _ = try await h.createArea(area)
        // Home Assistant écrit ses pièces avec quelques secondes de retard.
        try await Task.sleep(for: .seconds(12))
        try await h.restore(b)
        let (h2, _) = try await connect()
        XCTAssertFalse(h2.areas.contains { $0.name == area })
        try await h2.delete(b)
    }

    /// Home Assistant valide chaque scénario à l'enregistrement : toutes les formes possibles doivent passer.
    @MainActor func testEveryShapeIsAccepted() async throws {
        let (h, _) = try await connect()
        let me = h.me!.id, lamp = "light.ampoule_salon"
        let all: [Criterion] = [.inZone(person: me, zone: "zone.home"), .inZone(person: nil, zone: "zone.home"), .nobodyHome, .window(from: .clock(60), to: .clock(120), days: [1, 2]), .window(from: .sunset(-30), to: .sunrise(15), days: [6, 7]),
                                .occupied(sensor: "binary_sensor.presence_salon", grace: 2), .isOn(entity: "fan.ventilateur", on: false), .level(entity: "sensor.mi_air_purifier_3h_humidity", above: false, value: 40.5, minutes: 3)]
        let steps: [HestiaVestia.Step] = [.power(entities: [lamp, "fan.ventilateur", "vacuum.robot_vacuum_s10"], on: true), .light(entities: [lamp], brightness: 5, color: .white(kelvin: 2700)), .light(entities: [lamp], brightness: 5, color: .color(hue: 10, sat: 50)), .light(entities: [lamp], brightness: 9, color: nil),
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
        let r = try await h.backend.rest("POST", "api/mobile_app/registrations", ["device_id": .string(id), "app_id": "io.github.tmzvqs.logis", "app_name": "HestiaVestia", "app_version": "1", "device_name": .string("iPhone test"), "manufacturer": "Apple", "model": "iPhone", "os_name": "iOS", "os_version": "27", "supports_encryption": false])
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
        try await h.backend.callService("persistent_notification", "create", ["title": "HestiaVestia", "message": "Bonjour"], entities: [])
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
        // Coupé en plein chargement, puis une fois tout chargé : l'app s'en rend compte tout de suite.
        await client.dropForTests()
        try await until(5) { !h.status.isOnline }
        try await until { h.status.isOnline && h.energy.updated != nil && !h.energy.loading }
        try await Task.sleep(for: .seconds(1))
        // Une connexion établie qui saute (retour d'arrière-plan) revient sans jamais afficher « Hors ligne ».
        try await Task.sleep(for: .seconds(3))
        let l = h.entity("light.ampoule_salon")!; let was = l.isOn
        await client.dropForTests()
        var seen: [ConnectionStatus] = []
        for _ in 0..<150 { if seen.last != h.status { seen.append(h.status) }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(h.status.isOnline, "\(seen)")
        XCTAssertFalse(seen.contains { if case .offline = $0 { true } else { false } }, "\(seen)")
        // Une commande envoyée pendant la coupure attend la reconnexion.
        try await Task.sleep(for: .seconds(2))
        await client.dropForTests()
        try await Task.sleep(for: .milliseconds(5))
        h.toggle(l); try await Task.sleep(for: .seconds(1)); XCTAssertEqual(l.isOn, !was)
    }
}

extension ServerTests {
    /// À la demande, avec l'extension Dreame Vacuum installée sur le serveur d'essai (LOGIS_DREAME=1).
    /// Accepte la connexion puis se tait : c'est ce que voit l'app quand une connexion est morte pendant la veille.
    private func blackHole() async throws -> (NWListener, URL) {
        let l = try NWListener(using: .tcp)
        l.newConnectionHandler = { c in c.start(queue: .global()); DispatchQueue.global().asyncAfter(deadline: .now() + 60) { c.cancel() } }
        l.start(queue: .global())
        while l.port == nil || l.port == .any { try await Task.sleep(for: .milliseconds(20)) }
        return (l, URL(string: "http://127.0.0.1:\(l.port!.rawValue)")!)
    }

    @MainActor func testADeadAddressDoesNotDelayTheOther() async throws {
        let (h, c) = try await connect(); await h.backend.stop()
        let (hole, dead) = try await blackHole(); defer { hole.cancel() }
        for remote in [true, false] {
            var x = c
            if remote { x.localURL = dead; x.remoteURL = base } else { x.remoteURL = dead }
            let home = Home(HAClient(x)), t = ContinuousClock.now
            await home.start()
            try await until(6) { home.status.isOnline }
            let took = ContinuousClock.now - t
            XCTAssertLessThan(took, .seconds(4), "\(took)")
            if case .online(let r, _) = home.status { XCTAssertEqual(r, remote) }
            await home.backend.stop()
        }
    }

    /// Un essai gelé par iOS : revenir dans l'app en refait un tout de suite, sans attendre la fin du premier.
    @MainActor func testOpeningReplacesAStuckAttempt() async throws {
        let (h, c) = try await connect(); await h.backend.stop()
        let (hole, dead) = try await blackHole(); defer { hole.cancel() }
        var x = c; x.localURL = dead
        let client = HAClient(x), home = Home(client)
        await home.start()
        try await Task.sleep(for: .seconds(4.5))
        await client.adopt(c)
        let t = ContinuousClock.now
        await home.resume()
        try await until(3) { home.status.isOnline }
        XCTAssertLessThan(ContinuousClock.now - t, .seconds(2))
        await home.backend.stop()
    }

    @MainActor func testTidyRobotMap() async throws {
        guard ProcessInfo.processInfo.environment["LOGIS_DREAME"] != nil else { throw XCTSkip("à la demande") }
        let (h, _) = try await connect()
        try await h.tidyRobotMap()
        XCTAssertEqual(h.prefs.tidyMap, true)
    }
}

extension ServerTests {
    /// Les commandes du robot, contrôlées par le serveur avec les règles de la vraie extension.
    @MainActor func testRobotCommands() async throws {
        let (h, _) = try await connect()
        try await until { h.canRobot("split_segments") }
        let v = h.vacuum!, cam = v.map!
        func last(_ s: String) async throws -> JSON { try await until { cam["last_call"]["service"].string == "vacuum_" + s }; return cam["last_call"]["data"] }
        // Une zone de plus : celle qui existait reste.
        let m = try XCTUnwrap(VacuumMap(cam)), old = m.zones.list; XCTAssertEqual(old.map(\.box), [[6000, 500, 7000, 1500]])
        let d = m.start(.frame, in: 1), wall = m.start(.line, in: 3)
        try await h.robot(v, "set_restricted_zone", RobotZones(old + [.init(kind: .noMop, box: m.box(d)), .init(kind: .wall, box: m.box(wall))]).payload)
        try await until { VacuumMap(cam)?.zones.list.count == 3 }
        XCTAssertEqual(VacuumMap(cam)?.zones.list.first, old.first)
        // Le cadre revient au même endroit sur l'image.
        let back = VacuumMap(cam)!, z = back.draft(back.zones.list[1]).rect; XCTAssertEqual(z.midX, d.rect.midX, accuracy: 1); XCTAssertEqual(z.width, d.rect.width, accuracy: 1)
        try await h.robot(v, "rename_segment", ["segment_id": 2, "segment_name": "Coin repas"]); try await until { VacuumMap(cam)?.rooms.contains { $0.name == "Coin repas" } == true }
        try await h.robot(v, "split_segments", ["map_id": 1, "segment": 1, "line": .array(m.box(m.start(.line, in: 1)).map { JSON($0) })]); let cut = try await last("split_segments"); XCTAssertEqual(cut["line"].array.count, 4)
        try await h.robot(v, "set_cleaning_sequence", ["cleaning_sequence": [2, 1, 3]]); _ = try await last("set_cleaning_sequence")
        try await h.robot(v, "remote_control_move_step", ["velocity": 100, "rotation": 0]); _ = try await last("remote_control_move_step")
        try await h.robot(v, "merge_segments", ["segments": [3, 4]]); try await until { VacuumMap(cam)?.rooms.count == 3 }
        h.cleanZone(v, m.box(d), passes: 2); let area = try await last("clean_zone"); XCTAssertEqual(area["repeats"].int, 2); try await until { v.primary.state == "cleaning" }
        h.set(v.primary, on: false)
        h.cleanRooms(v, [1, 2], passes: 3); let rooms = try await last("clean_segment"); XCTAssertEqual(rooms["repeats"].int, 3); XCTAssertEqual(rooms["segments"].array.count, 2)
        // Trop petite : le message du serveur arrive jusqu'à la personne.
        h.cleanZone(v, [0, 0, 50, 50], passes: 1); try await until { h.toast?.text.contains("trop petite") == true }
        h.set(v.primary, on: false)
        // Revenir à la copie remet la carte d'avant, pour les tests suivants aussi.
        try await h.robot(v, "restore_map", ["recovery_map_index": 1, "map_id": 1]); try await until { VacuumMap(cam)?.rooms.count == 4 && VacuumMap(cam)?.zones.list == old }
    }
}
