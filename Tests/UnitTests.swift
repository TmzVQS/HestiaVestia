import XCTest
import CoreImage
import CoreLocation
@testable import HestiaVestia

final class UnitTests: XCTestCase {
    func testAddresses() {
        XCTAssertEqual(HAAddress.parse("192.168.1.20")?.absoluteString, "http://192.168.1.20:8123")
        XCTAssertEqual(HAAddress.parse(" http://maison.local:8123/lovelace?x=1 ")?.absoluteString, "http://maison.local:8123")
        XCTAssertEqual(HAAddress.parse("https://ha.exemple.fr/")?.absoluteString, "https://ha.exemple.fr")
        for bad in ["", "  ", "a b", "ftp://x", "http://"] { XCTAssertNil(HAAddress.parse(bad), bad) }
        // Home Assistant OS répond sur le port 80, les autres sur le 8123 : sans port, on essaie les deux.
        XCTAssertEqual(HAAddress.candidates("192.168.1.20").map(\.absoluteString), ["http://192.168.1.20:8123", "http://192.168.1.20"])
        XCTAssertEqual(HAAddress.candidates("http://192.168.1.20:8123").map(\.absoluteString), ["http://192.168.1.20:8123", "http://192.168.1.20"])
        XCTAssertEqual(HAAddress.candidates("maison.local:9000").map(\.absoluteString), ["http://maison.local:9000"])
        XCTAssertEqual(HAAddress.candidates("https://ha.exemple.fr").map(\.absoluteString), ["https://ha.exemple.fr", "https://ha.exemple.fr:8123"])
        XCTAssertEqual(HAAddress.origin(URL(string: "http://192.168.1.20:80/auth/providers")!)?.absoluteString, "http://192.168.1.20")
        XCTAssertTrue(HAAddress.candidates("").isEmpty)
    }

    func testTailscaleLog() {
        let login = "Program starting: v1\nTo authenticate, visit:\n\thttps://login.tailscale.com/a/19f3ab\ndns 100.100.100.100\n"
        XCTAssertEqual(Home.readTailscale(login), .login(URL(string: "https://login.tailscale.com/a/19f3ab")!))
        XCTAssertEqual(Home.readTailscale(login + "2026/12/30 peerapi: serving on http://100.101.102.103:41234\n"), .connected("100.101.102.103"))
        // Une ancienne adresse, d'avant le redémarrage, ne compte plus.
        XCTAssertEqual(Home.readTailscale("peerapi: serving on http://100.101.102.103:1\n" + login), .login(URL(string: "https://login.tailscale.com/a/19f3ab")!))
        XCTAssertEqual(Home.readTailscale("route 100.20.1.1 et 100.100.100.100"), .starting)
    }

    func testVersions() {
        XCTAssertTrue(AppVersion.isNewer("1.10.0", than: "1.9.2")); XCTAssertFalse(AppVersion.isNewer("1.1.0", than: "1.1.0")); XCTAssertFalse(AppVersion.isNewer("1.0.9", than: "1.1.0"))
    }

    #if os(macOS)
    func testMacServerParsing() {
        XCTAssertEqual(MacServer.usableIP("172.30.32.1\n172.30.232.1\nfe80::1\n127.0.0.1\n192.168.1.42"), "192.168.1.42")
        XCTAssertNil(MacServer.usableIP("169.254.3.4 fd00::1")); XCTAssertEqual(MacServer.usableIP("172.30.5.6"), "172.30.5.6")
    }

    /// Le cas qui bloquait l'installation : VPN actif, prise Ethernet branchée sans box, vrai réseau en Wi-Fi.
    func testPicksTheCardThatReachesTheBox() {
        typealias L = MacServer.Link
        let vpn = L(service: "V", name: "utun5", addresses: ["10.2.0.2"], router: "10.2.0.2"), dead = L(service: "E", name: "en0", addresses: ["169.254.10.20"], router: nil)
        let wifi = L(service: "W", name: "en1", addresses: ["192.168.1.20"], router: "192.168.1.1"), wired = L(service: "E", name: "en0", addresses: ["192.168.1.30"], router: "192.168.1.1")
        let order = ["E", "W", "V"]
        XCTAssertEqual(MacServer.usable([vpn, wifi, dead], order: order), ["en1"])
        XCTAssertEqual(MacServer.usable([vpn, wifi, wired], order: order), ["en0", "en1"])
        XCTAssertEqual(MacServer.usable([vpn, dead], order: order), [])
        XCTAssertEqual(MacServer.usable([L(service: "E", name: "en0", addresses: ["169.254.1.2"], router: "192.168.1.1")], order: order), [])
        XCTAssertFalse(MacServer.cards().contains { !$0.name.hasPrefix("en") })
    }

    /// Avant la 1.1.3, l'attente se figeait pour toujours après 10 à 30 programmes.
    func testManyToolsNeverHang() async throws {
        try await HAClient.withTimeout(60) {
            try await withThrowingTaskGroup(of: Void.self) { g in
                for _ in 0..<4 { g.addTask { for _ in 0..<250 { let r = try await Tool.run("/usr/bin/true", []); XCTAssertEqual(r.code, 0) } } }
                try await g.waitForAll()
            }
        }
    }

    func testStoppingAScriptIsImmediate() async throws {
        let t = Task { try await Tool.script("delay 30") }, start = Date()
        try await Task.sleep(for: .milliseconds(400)); t.cancel()
        do { _ = try await t.value; XCTFail() } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        do { _ = try await Tool.run("/n/existe/pas", []); XCTFail() } catch {}
    }

    func testToolsReportFailures() async throws {
        let r = try await Tool.run("/bin/echo", ["a b", "$HOME"]); XCTAssertEqual(r.out, "a b $HOME")
        let slow = try await Tool.run("/bin/sleep", ["20"], limit: 0.3); XCTAssertEqual(slow.code, -1)
        let echoed = try await Tool.script("on run {a, b}\nreturn b & a\nend run", ["x\" & (do shell script \"id\")", "y"]); XCTAssertEqual(echoed, "yx\" & (do shell script \"id\")")
        XCTAssertThrowsError(try MacServer.verify(URL(filePath: "/System/Applications/Calculator.app")))
        if let p = ProcessInfo.processInfo.environment["LOGIS_UTM"] { XCTAssertNoThrow(try MacServer.verify(URL(filePath: p)))
            // Un seul fichier changé : refusée.
            let copy = FileManager.default.temporaryDirectory.appending(path: "logis-utm-test/UTM.app"); defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            _ = try await Tool.run("/usr/bin/ditto", [p, copy.path]); XCTAssertNoThrow(try MacServer.verify(copy))
            try Data("x".utf8).write(to: copy.appending(path: "Contents/Resources/ajout.txt")); XCTAssertThrowsError(try MacServer.verify(copy)) { print("REFUS", $0.localizedDescription) }
        }
    }

    /// Remplace une ancienne copie de l'app par la dernière version publiée, comme le fait le bouton « Mettre à jour ».
    func testSelfUpdate() async throws {
        guard let p = ProcessInfo.processInfo.environment["LOGIS_OLD_APP"] else { throw XCTSkip("à la demande") }
        let app = URL(filePath: p), r = try await SelfUpdate.latest(repo: "TmzVQS/HestiaVestia")
        XCTAssertTrue(SelfUpdate.isNewer(r.version, than: "1.0.5"))
        try await SelfUpdate.install(r, replacing: app)
        let v = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String; XCTAssertEqual(v, r.version)
        // La même version est refusée. Copie ailleurs : macOS garde en mémoire ce qu'il a lu au premier emplacement.
        let a = app.deletingLastPathComponent().appending(path: "A.app"), b = app.deletingLastPathComponent().appending(path: "B.app")
        for c in [a, b] { try? FileManager.default.removeItem(at: c); try FileManager.default.copyItem(at: app, to: c) }
        XCTAssertThrowsError(try SelfUpdate.verify(a, against: b))
    }

    /// Vrai téléchargement de l'image officielle : long, à la demande.
    func testRealImage() async throws {
        guard let p = ProcessInfo.processInfo.environment["LOGIS_XZ"] else { throw XCTSkip("à la demande") }
        let a = try await Download.github("home-assistant/operating-system", tag: "18.4", name: "haos_generic-aarch64-18.4.qcow2.xz")
        let real = try await Tool.sha256(URL(filePath: p)); XCTAssertEqual(real, a.sha256)
        let out = FileManager.default.temporaryDirectory.appending(path: "logis-test.qcow2"); defer { try? FileManager.default.removeItem(at: out) }
        try await Tool.unxz(URL(filePath: p), to: out)
        let mine = try await Tool.sha256(out), ref = try await Tool.sha256(URL(filePath: ProcessInfo.processInfo.environment["LOGIS_QCOW"]!)); XCTAssertEqual(mine, ref)
        // Petit fichier réel, puis empreinte fausse : refusé et effacé.
        let small = try await Download.github("TmzVQS/HestiaVestia", tag: "v1.0.0", name: "Logis-mac.zip"), f = FileManager.default.temporaryDirectory.appending(path: "logis-test.zip")
        try await Download.fetch(small, to: f) { _ in }; XCTAssertTrue(FileManager.default.fileExists(atPath: f.path)); try FileManager.default.removeItem(at: f)
        do { try await Download.fetch(.init(url: small.url, sha256: "00", size: 0), to: f) { _ in }; XCTFail() } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.path))
    }
    #endif

    func testJSONKeepsTypes() throws {
        let j = try JSON(data: Data(#"{"a":true,"b":1,"c":1.5,"d":"2","e":null,"f":[1,"x"]}"#.utf8))
        XCTAssertEqual(j["a"], .bool(true)); XCTAssertEqual(j["b"], 1); XCTAssertEqual(j["d"].double, 2); XCTAssertTrue(j["e"].isNull)
        XCTAssertEqual(try JSON(data: j.data()), j)
        XCTAssertEqual(String(decoding: try JSON(3).data(), as: UTF8.self), "3")
        XCTAssertNil(JSON.number(.infinity).int)
    }

    func testScenarioRoundTrip() throws {
        let s = Scenario(name: "Été {{ test }} « là »", icon: "house.fill", mode: .always,
                         criteria: [.inZone(person: "person.a", zone: "zone.home"), .window(from: .sunset(-30), to: .clock(120), days: [5, 6]), .occupied(sensor: "binary_sensor.x", grace: 3)],
                         steps: [.light(entities: ["light.a"], brightness: 40, color: .color(hue: 20, sat: 80)), .wait(minutes: 2), .message("ok")])
        var j = try s.automationJSON(cleanService: nil, summary: "x").object
        j["id"] = .string(s.id)
        XCTAssertEqual(Scenario(automation: .object(j)), s)
        XCTAssertNil(Scenario(automation: ["alias": "autre"]))
    }

    /// Une plage du vendredi 18 h à 2 h doit encore être vraie le samedi à 1 h, mais pas le vendredi à 1 h.
    func testNightWindowDays() {
        let c = Criterion.window(from: .clock(18 * 60), to: .clock(2 * 60), days: [5]).condition
        XCTAssertEqual(c["condition"].string, "or")
        XCTAssertEqual(c["conditions"][0]["conditions"][1]["weekday"].strings, ["fri"])
        XCTAssertEqual(c["conditions"][1]["conditions"][1]["weekday"].strings, ["sat"])
        let sunday = Criterion.window(from: .clock(18 * 60), to: .clock(2 * 60), days: [7]).condition
        XCTAssertEqual(sunday["conditions"][1]["conditions"][1]["weekday"].strings, ["mon"])
        XCTAssertEqual(Criterion.window(from: .clock(480), to: .clock(600), days: [1]).condition["condition"].string, "and")
    }

    func testProblems() {
        var s = Scenario()
        XCTAssertNotNil(s.problem)
        s.name = "x"; s.criteria = [.nobodyHome]; s.steps = [.power(entities: [], on: true)]
        XCTAssertNotNil(s.problem)
        s.steps = [.power(entities: ["light.a"], on: true)]
        XCTAssertNil(s.problem)
        s.criteria = [.window(from: .clock(60), to: .clock(60), days: [1])]
        XCTAssertNotNil(s.problem)
    }

    func testEnergy() {
        let p = PowerProfile(max: 10, standby: 1), t0 = Date(timeIntervalSince1970: 3600 * 1000)
        let rows: [JSON] = [["s": "off", "a": [:], "lu": JSON(3600.0 * 1000)], ["s": "on", "a": [:], "lu": JSON(3600.0 * 1000 + 1800)], ["s": "unavailable", "a": [:], "lu": JSON(3600.0 * 1001 + 1800)]]
        let h = EnergyStore.integrate(rows, .outlet, p, from: t0, to: t0.addingTimeInterval(3 * 3600))
        XCTAssertEqual(h[1000]!, 5.5, accuracy: 0.001); XCTAssertEqual(h[1001]!, 5, accuracy: 0.001); XCTAssertEqual(h[1002] ?? 0, 0, accuracy: 0.001)
        let bulb = PowerProfile.standard(.light)!
        let full = bulb.watts(.light, state: "on", ["brightness": 255, "color_temp_kelvin": 6500]), low = bulb.watts(.light, state: "on", ["brightness": 25, "color_temp_kelvin": 2700])
        XCTAssertEqual(full, 9.3, accuracy: 0.1); XCTAssertLessThan(low, 3); XCTAssertEqual(bulb.watts(.light, state: "off", [:]), 1.1)
        XCTAssertEqual(PowerProfile.standard(.purifier)!.watts(.purifier, state: "on", ["percentage": 100]), 38, accuracy: 0.1)
    }

    func testTariff() {
        var t = Tariff(); t.offPeak = true
        let cal = Calendar.current
        func at(_ h: Int) -> Double { t.price(at: cal.date(bySettingHour: h, minute: 10, second: 0, of: Date())!) }
        XCTAssertEqual(at(23), t.low); XCTAssertEqual(at(5), t.low); XCTAssertEqual(at(6), t.peak); XCTAssertEqual(at(21), t.peak)
    }

    func testMapTransform() {
        let pts: [JSON] = [["vacuum": ["x": 0, "y": 0], "map": ["x": 40, "y": 800]], ["vacuum": ["x": 1000, "y": 0], "map": ["x": 140, "y": 800]], ["vacuum": ["x": 0, "y": 1000], "map": ["x": 40, "y": 700]]]
        let p = CGPoint(x: 2000, y: 3000).applying(VacuumMap.transform(pts)!)
        XCTAssertEqual(p.x, 240, accuracy: 0.001); XCTAssertEqual(p.y, 500, accuracy: 0.001)
        XCTAssertNil(VacuumMap.transform([pts[0], pts[0], pts[0]]))
    }

    func testPresenceSettles() {
        let z = Presence.Zone(id: "zone.home", name: "Maison", lat: 48.85, lon: 2.29, radius: 100), c = CLLocation(latitude: 48.85, longitude: 2.29)
        func dist(_ p: (lat: Double, lon: Double, accuracy: Double)) -> Double { CLLocation(latitude: p.lat, longitude: p.lon).distance(from: c) }
        let border = CLLocation(coordinate: .init(latitude: 48.8508, longitude: 2.29), altitude: 0, horizontalAccuracy: 60, verticalAccuracy: 0, timestamp: Date())
        for fix in [nil, border] {
            let out = Presence.settle(fix, zone: z, inside: false)
            XCTAssertGreaterThan(dist(out) - out.accuracy, 100)
            XCTAssertLessThan(dist(Presence.settle(fix, zone: z, inside: true)), 100)
        }
    }

    func testZoneMembershipNeedsCertainty() {
        let z = [Presence.Zone(id: "h", name: "", lat: 48.85, lon: 2.29, radius: 100)]
        func at(_ m: Double, _ acc: Double) -> Bool? { Presence.membership(CLLocation(coordinate: .init(latitude: 48.85 + m / 111_320, longitude: 2.29), altitude: 0, horizontalAccuracy: acc, verticalAccuracy: 0, timestamp: Date()), z)["h"] }
        XCTAssertEqual(at(10, 30), true); XCTAssertEqual(at(500, 50), false); XCTAssertNil(at(150, 100)); XCTAssertNil(at(400, 1000))
    }

    func testFlowParsing() {
        let s = FlowStep(["type": "form", "flow_id": "f", "handler": "h", "step_id": "user", "data_schema": [
            ["type": "string", "name": "host", "required": true], ["type": "select", "options": [["de", "de"]], "name": "r"],
            ["name": "p", "selector": ["text": ["type": "password"]]], ["name": "loc", "required": true, "selector": ["location": [:]]]]])
        XCTAssertEqual(s.fields.count, 4); XCTAssertEqual(s.fields[2].kind, .text(secret: true)); XCTAssertTrue(s.needsBrowser)
    }

    func testVersionWarning() {
        XCTAssertTrue(SettingsView.isOld("2026.12.1")); XCTAssertTrue(SettingsView.isOld("2025.1.0"))
        XCTAssertFalse(SettingsView.isOld("2026.12.2")); XCTAssertFalse(SettingsView.isOld("2027.1.0b1")); XCTAssertFalse(SettingsView.isOld("démo"))
    }

    @MainActor func testDemoHome() async throws {
        let h = Home(DemoBackend())
        await h.start()
        try await until { h.loaded && h.scenarios.count == 2 && !h.energy.hours.isEmpty && !h.energy.loading }
        XCTAssertEqual(h.devices.count, 6)
        XCTAssertEqual(h.vacuum.flatMap { $0.map }.flatMap { VacuumMap($0) }?.rooms.count, 4)
        XCTAssertGreaterThan(h.energy.total(h.device("d_air")!, in: DateInterval(start: Date().addingTimeInterval(-86_400), end: Date())).wh, 10)
        let l = h.entity("light.salon")!
        h.set(l, on: false)
        XCTAssertFalse(l.isOn)
        let day = try await h.series("sensor.purificateur_pm2_5", .day)
        XCTAssertGreaterThan(day.count, 100)
    }
}

@MainActor func until(_ s: Double = 15, _ line: UInt = #line, _ test: () -> Bool) async throws {
    let end = Date().addingTimeInterval(s)
    while !test() { if Date() > end { XCTFail("délai dépassé", line: line); throw HAError.timeout }; try await Task.sleep(for: .milliseconds(50)) }

    func testXiaomiLoginComesBackToTheServer() throws {
        let s = FlowStep(["type": "progress", "flow_id": "f", "handler": "xiaomi_home", "step_id": "oauth", "progress_action": "oauth",
                          "description_placeholders": ["link_left": "<a href=\"https://account.xiaomi.com/oauth2/authorize?a=1&state=2\" target=\"_blank\">", "link_right": "</a>"]])
        XCTAssertEqual(s.login?.absoluteString, "https://account.xiaomi.com/oauth2/authorize?a=1&state=2")
        let server = URL(string: "http://192.168.1.20")!
        func back(_ u: String) -> String? { LoginPage.comeback(URL(string: u)!, server: server)?.absoluteString }
        XCTAssertEqual(back("http://homeassistant.local:8123/api/webhook/12?code=a%2Bb&state=2"), "http://192.168.1.20/api/webhook/12?code=a%2Bb&state=2")
        XCTAssertNil(back("https://account.xiaomi.com/api/webhook/12"))
        XCTAssertNil(back("http://homeassistant.local:8123/lovelace"))
    }
}

final class CatalogTests: XCTestCase {
    /// Les noms viennent d'un vrai robot S10+, d'un purificateur 3H et d'un ventilateur ajoutés avec l'extension Xiaomi Home.
    @MainActor func testXiaomiNamesAreFrenchAndSorted() throws {
        func e(_ id: String, _ state: String, _ name: String, _ more: [String: JSON] = [:]) -> Entity {
            let x = Entity(id, compressed: ["s": .string(state), "a": .object(["friendly_name": .string(name)].merging(more) { $1 })])
            x.registry = RegistryEntry(deviceID: "d", platform: "xiaomi_home"); return x
        }
        let r = "dreame_de_1_r2211o_", n = "Robot S10+ "
        let all = [e("vacuum.dreame_de_1_r2211o", "docked", "Robot S10+"),
                   e("sensor.\(r)brush_life_level_p_9_2", "0", n + " Brosse principale Brush Life Level"), e("sensor.\(r)brush_life_level_p_10_2", "40", n + " Brosse latérale Brush Life Level"),
                   e("sensor.\(r)filter_life_level_p_11_1", "0", n + " Filtre Filter Life Level"), e("sensor.\(r)mop_life_level_p_18_1", "78", n + "* mop mop-life-level"),
                   e("button.\(r)reset_brush_life_a_9_1", "unknown", n + " Brosse principale Reset Brush Life"), e("button.\(r)reset_brush_life_a_10_1", "2026-12-01T10:00:00+00:00", n + " Brosse latérale Reset Brush Life"),
                   e("button.\(r)reset_filter_life_a_11_1", "unknown", n + " Filtre Reset Filter Life"), e("button.\(r)reset_mop_life_a_18_1", "unknown", n + "* mop reset-mop-life"),
                   e("select.\(r)cleaning_mode_p_4_4", "Standard", n + "* vacuum-extend Mode de nettoyage"), e("select.\(r)mode_p_2_3", "Standard", n + " Robot Cleaner Modes"),
                   e("select.\(r)laser_switch_p_4_21", "Open", n + "* vacuum-extend laser-switch"), e("sensor.\(r)fault_p_2_2", "0", n + " Robot Cleaner Erreur"),
                   e("sensor.\(r)total_clean_time_p_12_2", "14315", n + "* clean-logs total-clean-time"), e("sensor.\(r)waterbox_status_p_4_6", "HasBox-NoMop", n + "* vacuum-extend waterbox-status"),
                   e("sensor.\(r)battery_level_p_3_1", "100", n + " Battery Battery Level", ["device_class": "battery", "unit_of_measurement": "%"])]
        let d = try XCTUnwrap(Device.group(all, infos: ["d": DeviceInfo(id: "d", name: "Robot S10+", maker: "", model: "")]).first)
        XCTAssertEqual(d.kind, .vacuum)
        XCTAssertEqual(d.care.map(\.name), ["Brosse principale", "Filtre", "Brosse latérale", "Serpillière"])
        XCTAssertEqual(d.care.compactMap { $0.reset?.id.suffix(5) }, ["a_9_1", "_11_1", "_10_1", "_18_1"])
        XCTAssertNil(d.care[0].lastReset); XCTAssertNotNil(d.care[2].lastReset)
        func label(_ k: String) -> String { all.first { $0.id.contains(k) }.map(d.label) ?? "" }
        func place(_ k: String) -> Catalog.Place { all.first { $0.id.contains(k) }.map(d.place) ?? .hidden }
        XCTAssertEqual(label("cleaning_mode"), "Aspiration"); XCTAssertEqual(place("cleaning_mode"), .setting)
        XCTAssertEqual(place("_mode_p_2_3"), .hidden); XCTAssertEqual(place("laser_switch"), .advanced); XCTAssertEqual(label("laser_switch"), "Laser switch")
        XCTAssertEqual(Labels.state(all.first { $0.id.contains("fault") }!), "Aucun")
        XCTAssertEqual(Labels.state(all.first { $0.id.contains("total_clean_time") }!), "239\u{202F}h")
        XCTAssertEqual(Labels.state(all.first { $0.id.contains("waterbox") }!), "En place, sans serpillière")
        XCTAssertNotNil(d.xiaomi("cleaning_mode"))
    }

    /// Purificateur 3H : « Manuel » suit la vitesse fine, « Mode » est le mode à trois vitesses où il part dès qu'on envoie un pourcentage.
    @MainActor func testPurifierKeepsManualAndFineSpeed() async throws {
        let h = Home(DemoBackend()); await h.start(); try await until { h.loaded && h.devices.contains { $0.kind == .purifier } }
        func air() -> Device { h.devices.first { $0.kind == .purifier }! }
        XCTAssertEqual(air().shownPresets, ["Auto", "Nuit", "Manuel"]); XCTAssertEqual(air().shownPreset, "Auto"); XCTAssertEqual(air().fineRange, 0...14)
        XCTAssertEqual(air().place(air().fineSpeed!), .hidden)
        for v in [1.0, 6, 11, 14] {
            h.setFineSpeed(air(), v); try await Task.sleep(for: .milliseconds(400))
            XCTAssertEqual(air().fineSpeed?.number, v); XCTAssertEqual(air().fineValue, v); XCTAssertEqual(air().primary["preset_mode"].string, "Manuel")
        }
        // Réglé ailleurs sur trois vitesses : montré comme « Manuel », à la vitesse équivalente.
        h.call(air().primary, "set_percentage", ["percentage": 66]); try await until { air().primary["preset_mode"].string == "Mode" }
        XCTAssertEqual(air().shownPreset, "Manuel"); XCTAssertEqual(air().fineValue, 9)
        // Éteint, choisir un mode l'allume.
        h.set(air().primary, on: false); try await Task.sleep(for: .milliseconds(400)); XCTAssertNil(air().shownPreset)
        h.setPreset(air().primary, "Nuit"); try await Task.sleep(for: .milliseconds(400)); XCTAssertTrue(air().primary.isOn); XCTAssertEqual(air().shownPreset, "Nuit")
        // Un ventilateur garde tous ses modes et ses pourcentages.
        let fan = h.devices.first { $0.kind == .fan }!; XCTAssertNil(fan.fineSpeed); XCTAssertEqual(fan.shownPresets, fan.presets)
    }

    @MainActor func testResetButtonsOfOtherBrands() {
        func e(_ id: String) -> Entity { Entity(id, compressed: ["s": "5", "a": [:]]) }
        let b = [e("button.robot_reset_main_brush"), e("button.robot_reset_side_brush"), e("button.robot_reset_filter")]
        XCTAssertEqual(Care.reset(for: e("sensor.robot_side_brush_left"), among: b)?.id, "button.robot_reset_side_brush")
        XCTAssertEqual(Care.reset(for: e("sensor.robot_filter_left"), among: b)?.id, "button.robot_reset_filter")
        XCTAssertNil(Care.reset(for: e("sensor.robot_mop_life"), among: b))
    }

    /// Le code affiché doit se relire, avec un jeton de taille réelle et deux adresses.
    @MainActor func testCodeCanBeScanned() throws {
        let t = Ticket(u: URL(string: "http://192.168.1.20")!, r: URL(string: "http://100.101.102.103"), t: String((0..<183).map { _ in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.".randomElement()! }))
        let image = CIImage(cgImage: try XCTUnwrap(PairingView.code(t.text))), white = CIImage(color: .white).cropped(to: image.extent.insetBy(dx: -40, dy: -40))
        let read = CIDetector(ofType: CIDetectorTypeQRCode, context: nil)?.features(in: image.composited(over: white)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
        XCTAssertEqual(read.flatMap(Ticket.init(text:)), t)
    }

    /// « Remplacé » appuie sur le bon bouton, et l'avertissement disparaît.
    @MainActor func testReplacingAPart() async throws {
        let h = Home(DemoBackend()); await h.start(); try await until { h.loaded && !h.care.isEmpty }
        let filter = try XCTUnwrap(h.care.first { $0.level == .warning })
        XCTAssertTrue(Alerts.problems(h).contains { $0.id == filter.id }); XCTAssertFalse(Alerts.problems(h).contains { $0.id == "updates" })
        h.reset(filter)
        try await until { h.care.first { $0.id == filter.id }?.percent == 100 && h.care.first { $0.id == filter.id }?.lastReset != nil }
        XCTAssertFalse(Alerts.problems(h).contains { $0.id == filter.id })
    }

    @MainActor func testDangersComeFirst() {
        func e(_ id: String, _ st: String, _ c: String) -> Entity { Entity(id, compressed: ["s": .string(st), "a": ["device_class": .string(c)]]) }
        func danger(_ x: Entity) -> Insight? { Insight.danger(x, in: Device(id: "d", name: "Détecteur", maker: "", model: "", areaID: nil, kind: .sensor, primary: x, entities: [x], isRegistered: true)) }
        XCTAssertEqual(danger(e("binary_sensor.a", "on", "smoke"))?.title, "Fumée détectée")
        XCTAssertEqual(danger(e("binary_sensor.b", "on", "moisture"))?.level, .alert)
        XCTAssertNil(danger(e("binary_sensor.a", "off", "smoke"))); XCTAssertNil(danger(e("binary_sensor.a", "unavailable", "smoke"))); XCTAssertNil(danger(e("binary_sensor.c", "on", "motion")))
        XCTAssertNotNil(danger(e("alarm_control_panel.a", "triggered", ""))); XCTAssertNil(danger(e("alarm_control_panel.a", "armed_away", "")))
    }

    /// Le robot ajouté par Xiaomi puis par Dreame n'apparaît qu'une fois, avec sa carte, et garde sa pièce.
    @MainActor func testSameRobotIsShownOnce() {
        func robot(_ id: String, _ platform: String, model: String = "dreame.vacuum.r2211o", area: String? = nil) -> Device {
            let e = Entity("vacuum." + id, compressed: ["s": "docked"]); e.registry.platform = platform
            return Device(id: id, name: id, maker: "", model: model, areaID: area, kind: .vacuum, primary: e, entities: [e], isRegistered: true)
        }
        let one = Device.merge([robot("x", "xiaomi_home", area: "salon"), robot("d", "dreame_vacuum")])
        XCTAssertEqual(one.shown.map(\.id), ["d"]); XCTAssertEqual(one.shown[0].areaID, "salon"); XCTAssertEqual(one.twins, ["x": "d"])
        XCTAssertEqual(Device.merge([robot("x", "xiaomi_home")]).shown.count, 1)
        XCTAssertEqual(Device.merge([robot("x", "xiaomi_home", model: "autre"), robot("d", "dreame_vacuum")]).shown.count, 2)
        XCTAssertEqual(Device.merge([robot("x", "xiaomi_home"), robot("y", "xiaomi_home"), robot("d", "dreame_vacuum")]).shown.count, 3)
    }

    /// Les étapes de l'extension Dreame Vacuum : compte Xiaomi choisi d'avance, captcha visible, choix multiple vide accepté.
    func testDreameSteps() {
        func step(_ id: String, _ fields: [JSON]) -> FlowStep { FlowStep(["type": "form", "flow_id": "f", "handler": "dreame_vacuum", "step_id": .string(id), "data_schema": .array(fields)]) }
        let user = step("user", [["name": "configuration_type", "required": true, "default": "dreame", "selector": ["select": ["options": ["dreame", "mi", "local"]]]]])
        XCTAssertEqual(user.start["configuration_type"]?.string, "mi")
        let o = step("options", [["name": "hidden", "required": true, "default": [], "selector": ["select": ["options": ["a", "b"], "multiple": true]]], ["name": "name", "required": true, "default": "Robot", "type": "string"]])
        XCTAssertTrue(o.complete(o.start)); XCTAssertFalse(o.complete([:]))
        XCTAssertTrue(o.extras.isEmpty)
        let toggles: [JSON] = (0..<5).map { ["name": .string("t\($0)"), "required": true, "default": false, "type": "boolean"] }
        let long = step("options", [["name": "name", "required": true, "default": "Robot", "type": "string"], ["name": "pays", "required": true, "selector": ["select": ["options": ["a"]]]]] + toggles)
        XCTAssertEqual(long.extras.map(\.name), (0..<5).map { "t\($0)" })
        let c = FlowStep.split("## Vérification du captcha requise.\n![captcha](data:image/jpeg;base64,/9j/4AAQ)")
        XCTAssertEqual(c.text, "Vérification du captcha requise."); XCTAssertEqual(c.image, Data(base64Encoded: "/9j/4AAQ"))
        XCTAssertNil(FlowStep.split("Rien à voir").image)
    }

    @MainActor func testRobotZonesAndDrafts() {
        // La carte tournée d'un quart de tour : les cadres restent droits et les coins dans le bon ordre.
        let cal: JSON = [["vacuum": ["x": 0, "y": 0], "map": ["x": 100, "y": 50]], ["vacuum": ["x": 1000, "y": 0], "map": ["x": 100, "y": 150]], ["vacuum": ["x": 0, "y": 1000], "map": ["x": 200, "y": 50]]]
        let e = Entity("camera.r_map", compressed: ["s": "x", "a": ["calibration_points": cal, "rooms": ["1": ["room_id": 1, "x0": 0, "y0": 0, "x1": 4000, "y1": 2000, "name": "Salon", "cleaning_times": 2]],
            "no_go_areas": [["x0": 100, "y0": 200, "x1": 900, "y1": 200, "x2": 900, "y2": 700, "x3": 100, "y3": 700, "angle": .null]], "virtual_walls": [["x0": 0, "y0": 0, "x1": 500, "y1": 0]]]])
        let m = VacuumMap(e)!; XCTAssertEqual(m.rooms[0].passes, 2)
        for z in m.zones.list { XCTAssertEqual(m.box(m.draft(z)), z.box) }
        XCTAssertEqual(m.zones.payload["zones"], [[100, 200, 900, 700]]); XCTAssertEqual(m.zones.payload["walls"], [[0, 0, 500, 0]]); XCTAssertEqual(m.zones.payload["no_mops"], [])
        // Un cadre tourné garde son angle, et tous les cadres prennent alors la même forme.
        let turned = RobotZones(m.zones.list + [.init(kind: .noGo, box: [1, 2, 3, 4], angle: 30)]); XCTAssertEqual(turned.payload["zones"], [[100, 200, 900, 700, 0], [1, 2, 3, 4, 30]])
        let line = m.start(.line, in: 1), r = m.rooms[0].rect; XCTAssertTrue(line.a.x < r.minX && line.b.x > r.maxX || line.a.y < r.minY && line.b.y > r.maxY)
    }

    @MainActor func testDreameRobotEntities() {
        func e(_ id: String, _ k: String, _ st: String = "x") -> Entity { let x = Entity(id, compressed: ["s": .string(st)]); x.registry.platform = "dreame_vacuum"; x.registry.translationKey = k; return x }
        let room = e("select.robot_room_3_suction_level", "suction_level"), all = e("select.robot_suction_level", "suction_level")
        XCTAssertEqual(Catalog.robotRoom(room.id), 3); XCTAssertNil(Catalog.robotRoom(all.id)); XCTAssertNil(Catalog.robotRoom("sensor.robot_current_room"))
        XCTAssertEqual(Catalog.place(room, label: "x"), .hidden); XCTAssertEqual(Catalog.place(all, label: "x"), .setting); XCTAssertEqual(Catalog.place(e("sensor.robot_task_status", "task_status"), label: "x"), .advanced)
        Labels.server = ["component.dreame_vacuum.entity.sensor.water_tank.state.installed": "Installée"]; defer { Labels.server = [:] }
        XCTAssertEqual(Labels.state(e("sensor.robot_water_tank", "water_tank", "installed")), "Installée")
        XCTAssertEqual(FlowStep.tidyMap(["name", "path"]).strings.filter { $0 == "name" }.count, 1); XCTAssertTrue(FlowStep.tidyMap(["path"]).strings.contains("path"))
    }

    func testTicketRefusesAnythingElse() {
        let t = Ticket(u: URL(string: "http://192.168.1.20")!, r: nil, t: "abc.def")
        XCTAssertEqual(Ticket(text: t.text), t)
        for bad in ["", "https://exemple.fr", "logis1.", "logis1.%%%", "logis1.e30"] { XCTAssertNil(Ticket(text: bad), bad) }
        XCTAssertEqual(Home.slug("Élodie B."), "elodieb"); XCTAssertEqual(Home.slug("日本"), "invite")
    }
}

/// Ce que l'audit des vrais appareils a trouvé (décembre 2026).
final class DeviceAuditTests: XCTestCase {
    @MainActor private func e(_ id: String, _ s: String, _ a: [String: JSON] = [:], platform: String = "xiaomi_home") -> Entity {
        let x = Entity(id, compressed: ["s": .string(s), "a": .object(a)]); x.registry = RegistryEntry(deviceID: "d", platform: platform); return x
    }
    private func news(_ s: String? = nil, _ a: [String: JSON] = [:]) -> JSON { ["+": .object(["a": .object(a)].merging(s.map { ["s": .string($0)] } ?? [:]) { $1 })] }

    @MainActor func testWhatWasAskedDoesNotJumpBack() {
        let l = e("light.x", "on", ["brightness": 50, "rssi": 1])
        l.expect("on", ["brightness": 100]); l.expect("on", ["brightness": 200])
        l.apply(news(nil, ["rssi": 2])); XCTAssertEqual(l["brightness"].int, 200); XCTAssertEqual(l["rssi"].int, 2)
        l.apply(news(nil, ["brightness": 100])); XCTAssertEqual(l["brightness"].int, 200, "la réponse de la commande précédente ne compte pas")
        l.confirm(); l.confirm()
        l.apply(news(nil, ["brightness": 198])); XCTAssertEqual(l["brightness"].int, 198, "l'appareil a le dernier mot")
        // Refusée : retour à l'état réel, nouvelles comprises.
        l.expect("off"); XCTAssertFalse(l.isOn); l.apply(news(nil, ["brightness": 60])); l.rollback(); XCTAssertTrue(l.isOn); XCTAssertEqual(l["brightness"].int, 60)
        // Injoignable : on le montre tout de suite.
        l.expect("on", ["brightness": 9]); l.apply(news("unavailable")); XCTAssertFalse(l.isAvailable)
    }

    @MainActor func testCommandsStayInOrder() async throws {
        let t = Throttle(); var sent: [Int] = [], running = 0, most = 0
        for i in 1...12 {
            t.run { Task { running += 1; most = max(most, running); try? await Task.sleep(for: .milliseconds(i == 1 ? 300 : 20)); sent.append(i); running -= 1 } }
            try await Task.sleep(for: .milliseconds(20))
        }
        try await until { sent.last == 12 }
        XCTAssertEqual(most, 1); XCTAssertEqual(sent, sent.sorted()); XCTAssertLessThan(sent.count, 5)
    }

    /// Après un redémarrage, l'extension Xiaomi annonce une couleur alors que la lampe est blanche.
    @MainActor func testXiaomiLampTellsWhiteFromColor() {
        XCTAssertTrue(e("light.a", "on", ["color_mode": "rgb", "effect": "Day", "hs_color": [10, 90]]).isWhite)
        XCTAssertFalse(e("light.a", "on", ["color_mode": "color_temp", "effect": "Color"]).isWhite)
        XCTAssertFalse(e("light.a", "on", ["color_mode": "hs", "effect": "Day"], platform: "hue").isWhite)
        XCTAssertEqual(Catalog.key("light.zhimi_de_1_mb3_s_6_indicator_light"), "indicator_light"); XCTAssertNil(Catalog.key("light.yeelink_de_1_color3_s_2_light"))
    }

    @MainActor func testFanSpeeds() {
        func fan(_ step: Double) -> Device { let f = e("fan.x", "on", ["percentage_step": JSON(step), "preset_modes": ["Straight Wind"]]); return Device(id: "d", name: "", maker: "", model: "", areaID: nil, kind: .fan, primary: f, entities: [f], isRegistered: true) }
        XCTAssertEqual([1.0, 40, 60, 100].map { fan(25).speed(near: $0) }, [25, 50, 50, 100]); XCTAssertEqual(fan(1).speed(near: 37), 37)
    }

    func testScenarioSpeaksToTheRealDevices() {
        let f = FineTarget(number: "number.v", preset: "Manuel", low: 0, high: 14)
        let a = Step.fan(entity: "fan.p", speed: 100, preset: nil).actions(cleanService: nil, fine: ["fan.p": f])
        XCTAssertEqual(a.map { $0["action"].string }, ["number.set_value", "fan.turn_on"]); XCTAssertEqual(a[0]["data"]["value"].int, 14); XCTAssertEqual(a[1]["data"]["preset_mode"].string, "Manuel")
        XCTAssertEqual(Step.fan(entity: "fan.q", speed: 50, preset: nil).actions(cleanService: nil, fine: ["fan.p": f])[0]["data"]["percentage"].int, 50)
        XCTAssertEqual(Step.clean(entity: "vacuum.r", rooms: [2]).actions(cleanService: "dreame_vacuum.vacuum_clean_segment")[0]["data"]["repeats"], .array([]))
        XCTAssertEqual(Step.power(entities: ["valve.v", "lawn_mower.m"], on: false).actions(cleanService: nil).map { $0["action"].string }, ["lawn_mower.dock", "valve.close_valve"])
    }

    func testMapZoomKeepsThePointAndStaysInside() {
        var z = MapZoom()
        let p = CGPoint(x: 0.25, y: 0.75)
        z.zoom(by: 3, at: p)
        XCTAssertEqual(z.onMap(p).x, 0.25, accuracy: 1e-9); XCTAssertEqual(z.onMap(p).y, 0.75, accuracy: 1e-9)
        z.pan(CGSize(width: 9, height: -9))
        XCTAssertEqual(z.visible.minX, 0, accuracy: 1e-9); XCTAssertEqual(z.visible.maxY, 1, accuracy: 1e-9)
        z.zoom(by: 100, at: p); XCTAssertEqual(z.scale, MapZoom.most)
        z.zoom(by: 0.001, at: p); XCTAssertEqual(z, MapZoom())
        z.zoom(by: .nan, at: p); XCTAssertEqual(z, MapZoom())
    }
    func testEnergyFollowsTheRealSettings() {
        let p = PowerProfile(max: 38, standby: 1.5)
        XCTAssertLessThan(p.watts(.purifier, state: "on", ["preset_mode": "Nuit", "percentage": 100]), 5)
        let f = FineTarget(number: "n", preset: "Manuel", low: 0, high: 14), rows: [JSON] = [["s": "on", "lu": 0, "a": ["preset_mode": "Manuel", "percentage": 100]]], levels: [JSON] = [["s": "0", "lu": 0], ["s": "14", "lu": 1800]]
        let h = EnergyStore.integrate(EnergyStore.follow(rows, levels, f), .purifier, p, from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 3600))
        XCTAssertEqual(h[0]!, (p.watts(.purifier, state: "on", ["percentage": 0]) + 38) / 2, accuracy: 0.01)
        // Home Assistant n'enregistre pas l'intensité d'une lampe : la dernière vue sert à sa place.
        let l = PowerProfile(max: 9.3, standby: 1.1), on: [JSON] = [["s": "on", "lu": 0, "a": [:]]], end = Date(timeIntervalSince1970: 3600)
        let full = EnergyStore.integrate(on, .light, l, from: Date(timeIntervalSince1970: 0), to: end)[0]!, dim = EnergyStore.integrate(on, .light, l, glow: .init(brightness: 26, kelvin: 2700), from: Date(timeIntervalSince1970: 0), to: end)[0]!
        XCTAssertEqual(full, 9.3, accuracy: 0.05); XCTAssertLessThan(dim, 3)
    }
}

#if os(macOS)
final class OldNameTests: XCTestCase {
    func testOnlyTheOldFileIsRenamed() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: dir) }
        let old = dir.appending(path: "Logis.app", directoryHint: .isDirectory), new = dir.appending(path: "HestiaVestia.app", directoryHint: .isDirectory)
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        XCTAssertEqual(OldName.destination(for: old)?.path, new.path)
        XCTAssertNil(OldName.destination(for: new))
        try fm.createDirectory(at: new, withIntermediateDirectories: true)
        XCTAssertNil(OldName.destination(for: old), "ne jamais écraser une app déjà là")
    }
}
#endif

/// Une coupure brève reste discrète, une vraie panne s'affiche.
final class OutageTests: XCTestCase {
    private actor Line: HABackend {
        nonisolated let isDemo = false
        private var status: (@Sendable (ConnectionStatus) async -> Void)?
        func start(status: @escaping @Sendable (ConnectionStatus) async -> Void) async { self.status = status }
        func say(_ s: ConnectionStatus) async { await status?(s) }
        func stop() async {}
        func wake() async {}
        func send(_ type: String, _ fields: [String: JSON]) async throws -> JSON { throw HAError.disconnected }
        func subscribe(_ type: String, _ fields: [String: JSON], _ handler: @escaping @Sendable (JSON) async -> Void) async throws { throw HAError.disconnected }
        func rest(_ method: String, _ path: String, _ body: JSON?) async throws -> JSON { throw HAError.disconnected }
        func data(_ path: String) async throws -> Data { throw HAError.disconnected }
    }

    @MainActor func testShortCutIsQuietAndRealOutageShows() async throws {
        let line = Line(), h = Home(line), on = ConnectionStatus.online(remote: false, version: "x")
        XCTAssertEqual(h.patience, .seconds(10)); h.patience = .seconds(1)
        await h.start()
        // Premier essai raté au lancement : on réessaie avant d'annoncer quoi que ce soit.
        await line.say(.offline(.unreachable)); XCTAssertEqual(h.status, .connecting)
        await line.say(on); XCTAssertEqual(h.status, on)
        // Coupure puis retour : jamais « Hors ligne », même une fois le délai passé.
        await line.say(.offline(.disconnected)); XCTAssertEqual(h.status, .connecting)
        await line.say(on); try await Task.sleep(for: .seconds(1.5)); XCTAssertEqual(h.status, on)
        // Panne qui dure.
        await line.say(.offline(.disconnected)); await line.say(.connecting); await line.say(.offline(.unreachable))
        XCTAssertEqual(h.status, .connecting)
        try await Task.sleep(for: .seconds(1.5)); XCTAssertEqual(h.status, .offline(.unreachable))
        await h.resume(); XCTAssertEqual(h.status, .connecting)
        // Arrière-plan : le délai ne s'écoule pas, ni pour une coupure en cours ni pour une nouvelle.
        h.pause(); await line.say(.offline(.disconnected))
        try await Task.sleep(for: .seconds(1.5)); XCTAssertEqual(h.status, .connecting)
        await h.resume(); await line.say(.offline(.unreachable)); XCTAssertEqual(h.status, .connecting)
        try await Task.sleep(for: .seconds(1.5)); XCTAssertEqual(h.status, .offline(.unreachable))
        h.pause(); XCTAssertEqual(h.status, .connecting); await h.resume()
        // Session expirée : pas d'attente.
        await line.say(.offline(.sessionExpired)); XCTAssertEqual(h.status, .offline(.sessionExpired))
        try await Task.sleep(for: .seconds(1.5)); XCTAssertEqual(h.status, .offline(.sessionExpired))
    }

    /// Réveillée en arrière-plan puis gelée : le délai déjà entamé ne doit pas annoncer « injoignable » à l'ouverture.
    @MainActor func testOpeningRestartsTheDelay() async throws {
        let line = Line(), h = Home(line); h.patience = .seconds(1)
        await h.start()
        await line.say(.offline(.unreachable))
        try await Task.sleep(for: .seconds(0.8)); await h.resume()
        try await Task.sleep(for: .seconds(0.6)); XCTAssertEqual(h.status, .connecting)
        try await Task.sleep(for: .seconds(0.8)); XCTAssertEqual(h.status, .offline(.unreachable))
    }
}

final class WidgetTests: XCTestCase {
    func testCommands() {
        XCTAssertEqual(Quick.service("cover.a", on: false), "close_cover")
        XCTAssertEqual(Quick.service("valve.a", on: true), "open_valve")
        XCTAssertEqual(Quick.service("lock.a", on: true), "unlock")
        XCTAssertEqual(Quick.service("lock.a", on: false), "lock")
        XCTAssertEqual(Quick.service("alarm_control_panel.a", on: false), "alarm_disarm")
        XCTAssertEqual(Quick.service("alarm_control_panel.a", on: true, features: 3), "alarm_arm_away")
        XCTAssertEqual(Quick.service("alarm_control_panel.a", on: true, features: 1), "alarm_arm_home")
        XCTAssertEqual(Quick.service("alarm_control_panel.a", on: true, features: 4), "alarm_arm_night")
        XCTAssertEqual(Quick.service("light.a", on: true), "turn_on")
    }
    func testStates() {
        XCTAssertFalse(Quick.isOn("lock.a", "locked")); XCTAssertTrue(Quick.isOn("lock.a", "jammed"))
        XCTAssertFalse(Quick.isOn("cover.a", "closing")); XCTAssertTrue(Quick.isOn("cover.a", "open"))
        XCTAssertFalse(Quick.isOn("cover.a", "unknown")); XCTAssertTrue(Quick.isOn("alarm_control_panel.a", "armed_away"))
        XCTAssertTrue(Quick.isSensitive("lock.a")); XCTAssertFalse(Quick.isSensitive("light.a"))
        XCTAssertTrue(Quick.needsCode("alarm_control_panel.a", codeFormat: "number")); XCTAssertFalse(Quick.needsCode("lock.a", codeFormat: .null))
    }
    func testTapOnAnOldPicture() {
        XCTAssertEqual(Quick.wanted(asked: true, actual: false, sent: nil), true)
        XCTAssertEqual(Quick.wanted(asked: true, actual: true, sent: true), false) // deuxième appui, image en retard
        XCTAssertNil(Quick.wanted(asked: false, actual: false, sent: nil)) // éteint ailleurs : ne pas rallumer
        XCTAssertNil(Quick.wanted(asked: false, actual: false, sent: true))
        XCTAssertEqual(Quick.wanted(asked: false, actual: nil, sent: nil), false) // état illisible
    }
    func testChoiceThenFavorites() throws {
        // Un plan écrit par la 2.3.0 n'a pas de liste de choix : il doit rester lisible.
        var p = try JSONDecoder().decode(WidgetPlan.self, from: Data(#"{"house":"M","lights":[],"items":[{"id":"light.a","name":"A","symbol":"x"}]}"#.utf8))
        XCTAssertEqual(p.shown(["lock.b"]).map(\.id), ["light.a"])
        p.choices = [.init(id: "lock.b", name: "B", symbol: "x"), .init(id: "light.a", name: "A", symbol: "x")]
        XCTAssertEqual(p.shown(["light.a", "lock.b", "light.a", "gone.c"]).map(\.id), ["light.a", "lock.b"])
        XCTAssertEqual(p.shown([]).map(\.id), ["light.a"])
    }
}
