import XCTest
@testable import HestiaVestia

/// La maison de démonstration, avec le délai d'un vrai réseau à chaque demande.
private final class SlowBackend: HABackend, @unchecked Sendable {
    let isDemo = true
    let demo = DemoBackend(), delay: Duration
    init(_ d: Duration) { delay = d }
    func start(status: @escaping @Sendable (ConnectionStatus) async -> Void) async { await demo.start(status: status) }
    func stop() async { await demo.stop() }
    func wake() async { await demo.wake() }
    func send(_ type: String, _ fields: [String: JSON]) async throws -> JSON { try await Task.sleep(for: delay); return try await demo.send(type, fields) }
    func subscribe(_ type: String, _ fields: [String: JSON], _ handler: @escaping @Sendable (JSON) async -> Void) async throws { try await Task.sleep(for: delay); try await demo.subscribe(type, fields, handler) }
    func rest(_ method: String, _ path: String, _ body: JSON?) async throws -> JSON { try await Task.sleep(for: delay); return try await demo.rest(method, path, body) }
    func data(_ path: String) async throws -> Data { try await demo.data(path) }
}

final class SpeedTests: XCTestCase {
    /// Du lancement à la fin du chargement, sur une liaison lente (100 ms par demande).
    @MainActor func testStartupOnASlowLink() async throws {
        let h = Home(SlowBackend(.milliseconds(100))), t = Date()
        await h.start()
        try await until { !h.config.isNull && h.energy.updated != nil }
        let s = Date().timeIntervalSince(t)
        print("MESURE demarrage", s); XCTAssertLessThan(s, 1.3)
    }

    /// Une année d'historique et 15 appareils : ce que l'écran Énergie recalcule à chaque affichage.
    @MainActor func testYearOfEnergy() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "logis-vitesse-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        let cal = Calendar.current, end = EnergyStore.hour(Date()), range = cal.dateInterval(of: .year, for: Date())!
        struct Disk: Encodable { let hours: [String: [Int: Double]]; let tariff: Tariff; let custom: [String: PowerProfile]; var glows: [String: EnergyStore.Glow] = [:] }
        var tariff = Tariff(); tariff.offPeak = true
        var hours: [String: [Int: Double]] = [:]
        for d in 0..<15 { hours["d\(d)"] = Dictionary(uniqueKeysWithValues: (end - 9000...end).map { ($0, Double(($0 + d) % 7)) }) }
        try JSONEncoder().encode(Disk(hours: hours, tariff: tariff, custom: [:])).write(to: dir.appending(path: "energie.json"))
        let store = EnergyStore(folder: dir)
        let list = (0..<15).map { i in let e = Entity("light.l\(i)", compressed: ["s": "on"]); return Device(id: "d\(i)", name: "Lampe \(i)", maker: "", model: "", areaID: nil, kind: .light, primary: e, entities: [e], isRegistered: true) }
        let t = Date()
        let bars = store.bars(list, in: range, by: .month), totals = list.map { store.total($0, in: range) }
        let s = Date().timeIntervalSince(t)
        print("MESURE energie", s); XCTAssertLessThan(s, 0.25)
        // Les totaux par appareil et le graphique racontent la même chose, au tarif de chaque heure.
        XCTAssertEqual(bars.map(\.wh).reduce(0, +), totals.map(\.wh).reduce(0, +), accuracy: 0.01)
        XCTAssertEqual(bars.map(\.cost).reduce(0, +), totals.map(\.cost).reduce(0, +), accuracy: 0.0001)
        var wh = 0.0, cost = 0.0
        for (k, v) in hours["d3"]! { let at = Date(timeIntervalSince1970: Double(k) * 3600); if at >= range.start, at < range.end { wh += v; cost += v / 1000 * tariff.price(at: at) } }
        XCTAssertEqual(totals[3].wh, wh, accuracy: 0.01); XCTAssertEqual(totals[3].cost, cost, accuracy: 0.0001)
        XCTAssertEqual(Set(bars.map(\.date)).count, cal.component(.month, from: Date()))
    }

    /// Une maison comme la vraie : 5 appareils Xiaomi, 245 réglages. L'accueil refait ce calcul à chaque nouvelle mesure.
    @MainActor func testHomeAdviceIsCheap() {
        let names = ["brush_life_level_p_9_2", "filter_life_level_p_11_1", "clean_log_filename_p_4_9", "motor_favorite_p_10_7", "voice_change_state_p_7_3", "reset_brush_life_a_9_1"]
        let devices = (0..<5).map { d in
            let all = (0..<49).map { i in let x = Entity("sensor.dreame_de_\(d)_r2211o_x\(i)_\(names[i % 6])", compressed: ["s": "50", "a": ["friendly_name": "Robot réglage"]]); x.registry = RegistryEntry(deviceID: "\(d)", platform: "xiaomi_home"); return x }
            return Device(id: "\(d)", name: "Robot", maker: "", model: "", areaID: nil, kind: .vacuum, primary: all[0], entities: all, isRegistered: true)
        }
        func pass() -> Double { let t = Date(); for d in devices { _ = d.care; _ = d.pm25; for e in d.entities { _ = d.place(e) } }; return Date().timeIntervalSince(t) * 1000 }
        let first = pass(), again = (0..<20).map { _ in pass() }.sorted()[10]
        print("MESURE accueil", first, again); XCTAssertLessThan(again, 16)
    }
}
