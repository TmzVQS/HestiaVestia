import XCTest
import CoreLocation
@testable import Logis

final class UnitTests: XCTestCase {
    func testAddresses() {
        XCTAssertEqual(HAAddress.parse("192.168.1.20")?.absoluteString, "http://192.168.1.20:8123")
        XCTAssertEqual(HAAddress.parse(" http://maison.local:8123/lovelace?x=1 ")?.absoluteString, "http://maison.local:8123")
        XCTAssertEqual(HAAddress.parse("https://ha.exemple.fr/")?.absoluteString, "https://ha.exemple.fr")
        for bad in ["", "  ", "a b", "ftp://x", "http://"] { XCTAssertNil(HAAddress.parse(bad), bad) }
    }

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
}
