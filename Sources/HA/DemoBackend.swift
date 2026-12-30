import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Maison de démonstration : répond aux mêmes demandes que Home Assistant, sans réseau.
actor DemoBackend: HABackend {
    nonisolated let isDemo = true
    private var states: [String: JSON] = [:]
    private var push: (@Sendable (JSON) async -> Void)?
    private var registryPush: [@Sendable (JSON) async -> Void] = []
    private var automations: [String: JSON] = [:]
    private var userData: JSON = .null
    private var areas: [(String, String)] = [("salon", "Salon"), ("cuisine", "Cuisine"), ("chambre", "Chambre"), ("sdb", "Salle de bain")]
    private var devices: [String: (name: String, maker: String, model: String, area: String?)] = [
        "d_lamp1": ("Lampe du salon", "Yeelight", "yeelink.light.color3", "salon"),
        "d_lamp2": ("Lampe de chevet", "Yeelight", "yeelink.light.color3", "chambre"),
        "d_air": ("Purificateur 3H", "Xiaomi", "zhimi.airpurifier.mb3", "salon"),
        "d_fan": ("Ventilateur", "Xiaomi", "zhimi.fan.za3", "chambre"),
        "d_vac": ("Robot S10+", "Dreame", "dreame.vacuum.r2211o", "cuisine"),
        "d_occ": ("Présence du salon", "Démo", "", "salon"),
    ]
    private let owner: [(String, String, String?)] = [
        ("light.salon", "d_lamp1", nil), ("light.chevet", "d_lamp2", nil), ("fan.purificateur", "d_air", nil),
        ("sensor.purificateur_pm2_5", "d_air", nil), ("sensor.purificateur_humidity", "d_air", nil), ("sensor.purificateur_temperature", "d_air", nil),
        ("sensor.purificateur_filter_life", "d_air", "diagnostic"), ("switch.purificateur_child_lock", "d_air", "config"), ("select.purificateur_led", "d_air", "config"), ("number.purificateur_favorite_fan_level", "d_air", nil),
        ("fan.ventilateur", "d_fan", nil), ("vacuum.robot", "d_vac", nil), ("camera.robot_map", "d_vac", nil), ("sensor.robot_battery", "d_vac", nil),
        ("sensor.robot_main_brush_life", "d_vac", "diagnostic"), ("sensor.robot_side_brush_life", "d_vac", "diagnostic"), ("sensor.robot_mop_life", "d_vac", "diagnostic"),
        ("sensor.robot_total_area", "d_vac", "diagnostic"), ("binary_sensor.presence_salon", "d_occ", nil),
        ("button.robot_reset_main_brush", "d_vac", "config"), ("button.robot_reset_side_brush", "d_vac", "config"), ("button.robot_reset_mop", "d_vac", "config"), ("button.purificateur_reset_filter", "d_air", "config"),
        ("number.robot_volume", "d_vac", "config"), ("switch.robot_dnd", "d_vac", "config"),
    ] + robotParts.map { ($0.id, "d_vac", nil) }
    /// Les réglages du robot, comme l'extension Dreame Vacuum les donne.
    private struct Part { let id: String, key: String, state: String; var a: [String: JSON] = [:] }
    private static let robotParts: [Part] = {
        func sw(_ k: String, _ on: Bool) -> Part { Part(id: "switch.robot_\(k)", key: k, state: on ? "on" : "off") }
        var l = [sw("customized_cleaning", true), sw("cleaning_sequence", true), sw("carpet_boost", true), sw("carpet_recognition", true), sw("carpet_avoidance", false), sw("resume_cleaning", true),
                 sw("obstacle_avoidance", true), sw("child_lock", false), sw("tight_mopping", false), sw("multi_floor_map", true),
                 Part(id: "time.robot_dnd_start", key: "dnd_start", state: "22:00:00"), Part(id: "time.robot_dnd_end", key: "dnd_end", state: "08:00:00"),
                 Part(id: "sensor.robot_error", key: "error", state: "no_error"), Part(id: "sensor.robot_water_tank", key: "water_tank", state: "installed"),
                 Part(id: "select.robot_selected_map", key: "selected_map", state: "Appartement", a: ["options": ["Appartement", "Étage"], "map_id": 1]),
                 Part(id: "select.robot_map_rotation", key: "map_rotation", state: "0", a: ["options": ["0", "90", "180", "270"]]),
                 Part(id: "button.robot_start_fast_mapping", key: "start_fast_mapping", state: "unknown"), Part(id: "button.robot_backup_saved_map", key: "backup_saved_map", state: "unknown")]
        var past: [String: JSON] = [:]
        for (i, d) in [(0, "42 m²"), (1, "40 m²"), (3, "18 m²"), (4, "42 m²"), (5, "41 m²"), (6, "42 m²")].enumerated() {
            let day = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(-(d.0 + 1)) * 86_400 + 36_000)
            past["\(i)"] = ["timestamp": JSON(day.timeIntervalSince1970), "cleaning_time": .string(i == 2 ? "21 min" : "\(52 + i) min"), "cleaned_area": .string(d.1), "completed": JSON.bool(i != 2)]
        }
        l.append(Part(id: "sensor.robot_cleaning_history", key: "cleaning_history", state: "ok", a: past))
        for (n, passes, suction, water) in [(1, "2x", "strong", "medium"), (2, "2x", "turbo", "high"), (3, "1x", "standard", "low"), (4, "1x", "standard", "high")] {
            l += [Part(id: "select.robot_room_\(n)_cleaning_times", key: "cleaning_times", state: passes, a: ["options": ["1x", "2x", "3x"]]),
                  Part(id: "select.robot_room_\(n)_suction_level", key: "suction_level", state: suction, a: ["options": ["quiet", "standard", "strong", "turbo"]]),
                  Part(id: "select.robot_room_\(n)_water_volume", key: "water_volume", state: water, a: ["options": ["low", "medium", "high"]]),
                  Part(id: "select.robot_room_\(n)_order", key: "order", state: "\(n)", a: ["options": ["1", "2", "3", "4"]])]
        }
        return l
    }()

    init() {
        let now = Date().timeIntervalSince1970
        var made: [String: JSON] = [:]
        func s(_ id: String, _ st: String, _ a: [String: JSON], ago: Double = 3600) { made[id] = ["s": .string(st), "a": .object(a), "lc": JSON(now - ago), "lu": JSON(now - ago)] }
        s("light.salon", "on", ["friendly_name": "Lampe du salon", "brightness": 178, "color_mode": "color_temp", "color_temp_kelvin": 2900, "supported_color_modes": ["color_temp", "hs"], "min_color_temp_kelvin": 1700, "max_color_temp_kelvin": 6500], ago: 5400)
        s("light.chevet", "off", ["friendly_name": "Lampe de chevet", "supported_color_modes": ["color_temp", "hs"], "min_color_temp_kelvin": 1700, "max_color_temp_kelvin": 6500], ago: 40000)
        s("fan.purificateur", "on", ["friendly_name": "Purificateur 3H", "percentage": 33, "percentage_step": 33.333, "preset_mode": "Auto", "preset_modes": ["Auto", "Nuit", "Manuel", "Mode"]], ago: 20000)
        s("number.purificateur_favorite_fan_level", "5", ["friendly_name": "Purificateur 3H * motor-speed favorite-fan-level", "min": 0, "max": 14, "step": 1])
        s("sensor.purificateur_pm2_5", "8", ["friendly_name": "Purificateur 3H PM2,5", "unit_of_measurement": "µg/m³", "device_class": "pm25", "state_class": "measurement"])
        s("sensor.purificateur_humidity", "46", ["friendly_name": "Purificateur 3H Humidité", "unit_of_measurement": "%", "device_class": "humidity", "state_class": "measurement"])
        s("sensor.purificateur_temperature", "20.4", ["friendly_name": "Purificateur 3H Température", "unit_of_measurement": "°C", "device_class": "temperature", "state_class": "measurement"])
        s("sensor.purificateur_filter_life", "14", ["friendly_name": "Purificateur 3H Filtre restant", "unit_of_measurement": "%", "state_class": "measurement"])
        s("switch.purificateur_child_lock", "off", ["friendly_name": "Purificateur 3H Verrou enfant"])
        s("select.purificateur_led", "dim", ["friendly_name": "Purificateur 3H Luminosité de l'écran", "options": ["bright", "dim", "off"]])
        s("fan.ventilateur", "off", ["friendly_name": "Ventilateur", "percentage": 50, "percentage_step": 25, "oscillating": false, "preset_modes": ["Straight Wind", "Natural Wind"], "preset_mode": "Natural Wind"], ago: 90000)
        s("vacuum.robot", "docked", ["friendly_name": "Robot S10+", "fan_speed": "Standard", "fan_speed_list": ["Silent", "Standard", "Strong", "Turbo"], "supported_features": 15932], ago: 30000)
        let (rooms, cal) = Self.plan
        s("camera.robot_map", "idle", ["friendly_name": "Robot S10+ Carte", "entity_picture": "/demo/map", "calibration_points": cal,
                                       "rooms": rooms, "charger_position": ["x": 350, "y": 350], "vacuum_position": ["x": 450, "y": 420],
                                       "no_go_areas": [["x0": 6900, "y0": 1500, "x1": 8100, "y1": 1500, "x2": 8100, "y2": 2600, "x3": 6900, "y3": 2600]]])
        for p in Self.robotParts { s(p.id, p.state, p.a.merging(["friendly_name": .string("Robot S10+ \(p.key == "water_tank" ? "Réservoir d'eau" : p.key)")]) { a, _ in a }) }
        s("sensor.robot_battery", "100", ["friendly_name": "Robot S10+ Batterie", "unit_of_measurement": "%", "device_class": "battery", "state_class": "measurement"])
        for (k, n, v) in [("main_brush", "Brosse principale", "71"), ("side_brush", "Brosse latérale", "58"), ("mop", "Serpillière", "34")] {
            s("sensor.robot_\(k)_life", v, ["friendly_name": .string("Robot S10+ \(n)"), "unit_of_measurement": "%", "state_class": "measurement"])
            s("button.robot_reset_\(k)", "unknown", ["friendly_name": .string("Robot S10+ Remise à zéro \(n)")])
        }
        s("button.purificateur_reset_filter", "unknown", ["friendly_name": "Purificateur 3H Remise à zéro du filtre"])
        s("number.robot_volume", "55", ["friendly_name": "Robot S10+ Volume de la voix", "min": 0, "max": 100, "step": 1])
        s("switch.robot_dnd", "on", ["friendly_name": "Robot S10+ Ne pas déranger"])
        s("sensor.robot_total_area", "1284", ["friendly_name": "Robot S10+ Surface totale", "unit_of_measurement": "m²", "state_class": "total_increasing"])
        s("binary_sensor.presence_salon", "on", ["friendly_name": "Présence du salon", "device_class": "occupancy"])
        s("person.moi", "home", ["friendly_name": "Camille", "user_id": "demo"])
        s("zone.home", "1", ["friendly_name": "Maison", "latitude": 48.8584, "longitude": 2.2945, "radius": 100])
        s("weather.maison", "partlycloudy", ["friendly_name": "Maison", "temperature": 7.4, "humidity": 81, "temperature_unit": "°C"])
        s("update.home_assistant_core_update", "on", ["friendly_name": "Home Assistant Core Update", "title": "Home Assistant Core", "installed_version": "2026.12.3", "latest_version": "2026.12.4", "supported_features": 11, "in_progress": false, "release_summary": "Corrections de sécurité et de stabilité."])
        s("update.dreame_vacuum", "on", ["friendly_name": "Dreame Vacuum", "title": "Dreame Vacuum", "installed_version": "v2.0.4", "latest_version": "v2.0.5", "supported_features": 3, "in_progress": false, "release_summary": "Carte plus rapide à charger."])
        s("scene.soiree", "unknown", ["friendly_name": "Soirée", "id": "demo_soiree", "icon": "mdi:sofa", "entity_id": ["light.salon", "light.chevet"]])
        s("scene.lecture", "unknown", ["friendly_name": "Lecture", "id": "demo_lecture", "icon": "mdi:book-open-variant", "entity_id": ["light.chevet"]])
        let evening = Scenario(name: "Retour le soir", icon: "house.fill", mode: .always,
                               criteria: [.inZone(person: "person.moi", zone: "zone.home"), .window(from: .clock(18 * 60), to: .clock(23 * 60 + 30), days: Criterion.everyDay)],
                               steps: [.light(entities: ["light.salon"], brightness: 70, color: .white(kelvin: 2700))])
        let clean = Scenario(name: "Ménage quand je pars", icon: "robotic.vacuum.fill", mode: .moment, triggers: [.nobodyHome],
                             criteria: [.window(from: .clock(9 * 60), to: .clock(18 * 60), days: [1, 2, 3, 4, 5])], steps: [.clean(entity: "vacuum.robot", rooms: [])])
        for x in [evening, clean] {
            guard let a = try? x.automationJSON(cleanService: nil, summary: x.name) else { continue }
            automations[x.id] = Self.with(a, "id", .string(x.id))
            made["automation.\(x.id)"] = ["s": "on", "a": ["friendly_name": .string(x.name), "id": .string(x.id), "last_triggered": .string(Dates.iso(Date().addingTimeInterval(-50000)))], "lc": JSON(now)]
        }
        states = made
    }

    private static func with(_ j: JSON, _ k: String, _ v: JSON) -> JSON { var o = j.object; o[k] = v; return .object(o) }

    func start(status: @escaping @Sendable (ConnectionStatus) async -> Void) async { await status(.online(remote: false, version: "démo")) }
    func stop() {}
    func wake() {}

    func subscribe(_ type: String, _ f: [String: JSON], _ h: @escaping @Sendable (JSON) async -> Void) async throws {
        switch type {
        case "subscribe_entities": push = h; await h(["a": .object(states)])
        case "subscribe_events": registryPush.append(h)
        default: break
        }
    }

    private func set(_ id: String, _ st: String?, _ a: [String: JSON] = [:]) async {
        guard var o = states[id]?.object else { return }
        let now = JSON(Date().timeIntervalSince1970)
        var plus: [String: JSON] = ["a": .object(a), "lu": now]
        if let st, o["s"]?.string != st { plus["s"] = .string(st); plus["lc"] = now; o["s"] = .string(st); o["lc"] = now }
        o["a"] = .object((o["a"]?.object ?? [:]).merging(a) { $1 })
        states[id] = .object(o)
        await push?(["c": [:].merging([id: ["+": .object(plus)]]) { $1 }.json])
    }

    func send(_ type: String, _ f: [String: JSON]) async throws -> JSON {
        switch type {
        case "auth/current_user": return ["id": "demo", "is_admin": true]
        case "get_config": return ["version": "démo", "location_name": "Maison", "latitude": 48.8584, "longitude": 2.2945]
        case "get_services": return ["dreame_vacuum": .object(Dictionary(uniqueKeysWithValues: ["clean_segment", "clean_zone", "rename_segment", "merge_segments", "split_segments", "set_restricted_zone", "set_cleaning_sequence", "rename_map", "delete_map", "remote_control_move_step"].map { ("vacuum_" + $0, JSON.object([:])) }))]
        case "frontend/get_user_data": return ["value": userData.isNull ? Prefs.demo.json : userData]
        case "frontend/set_user_data": userData = f["value"] ?? .null; return .null
        case "config/entity_registry/list_for_display":
            return ["entity_categories": ["0": "config", "1": "diagnostic"], "entities": .array(owner.map { e, d, c in
                var o: [String: JSON] = ["ei": .string(e), "di": .string(d), "pl": "demo"]
                if let c { o["ec"] = JSON(c == "config" ? 0 : 1) }
                if let k = Self.robotParts.first(where: { $0.id == e })?.key ?? ["number.robot_volume": "volume", "switch.robot_dnd": "dnd"][e] { o["pl"] = "dreame_vacuum"; o["tk"] = .string(k) }
                return .object(o)
            } + [["ei": "update.home_assistant_core_update", "pl": "hassio"], ["ei": "update.dreame_vacuum", "pl": "marketplace"]])]
        case "config/device_registry/list":
            return .array(devices.map { id, d in ["id": .string(id), "name": .string(d.name), "manufacturer": .string(d.maker), "model": .string(d.model), "area_id": d.area.map { .string($0) } ?? .null] })
        case "config/area_registry/list": return .array(areas.map { ["area_id": .string($0.0), "name": .string($0.1)] })
        case "config/area_registry/create":
            let id = "a\(areas.count)", n = f["name"]?.string ?? "Pièce"
            areas.append((id, n))
            return ["area_id": .string(id), "name": .string(n)]
        case "config/area_registry/update":
            if let i = areas.firstIndex(where: { $0.0 == f["area_id"]?.string }) { areas[i].1 = f["name"]?.string ?? areas[i].1 }
            return .null
        case "config/area_registry/delete": areas.removeAll { $0.0 == f["area_id"]?.string }; return .null
        case "config/device_registry/update":
            guard let id = f["device_id"]?.string else { return .null }
            if let n = f["name_by_user"]?.string { devices[id]?.name = n }
            if let a = f["area_id"] { devices[id]?.area = a.string }
            return .null
        case "person/list": return ["storage": [["id": "moi", "name": "Camille", "user_id": "demo"], ["id": "alex", "name": "Alex", "user_id": "demo2"]], "config": []]
        case "config/auth/list": return [["id": "demo", "username": "camille", "name": "Camille", "is_owner": true, "group_ids": ["system-admin"]], ["id": "demo2", "username": "alex", "name": "Alex", "is_owner": false, "group_ids": ["system-users"]]]
        case "history/history_during_period": return history(f)
        case "recorder/statistics_during_period": return statistics(f)
        case "call_service": try await service(f); return .null
        case "zone/create":
            let id = "zone.z\(states.count)"
            let z: JSON = ["s": "0", "a": ["friendly_name": f["name"] ?? "Zone", "latitude": f["latitude"] ?? 0, "longitude": f["longitude"] ?? 0, "radius": f["radius"] ?? 100, "editable": true], "lc": JSON(Date().timeIntervalSince1970)]
            states[id] = z
            await push?(["a": .object([id: z])])
            return ["id": .string(String(id.dropFirst(5)))]
        default: return .null
        }
    }

    private func service(_ f: [String: JSON]) async throws {
        let s = f["service"]?.string ?? "", data = f["service_data"]?.object ?? [:]
        let target = f["target"]?["entity_id"] ?? .null
        for id in target.strings {
            let dom = String(id.prefix { $0 != "." })
            switch (dom, s) {
            case ("light", "turn_on"):
                var a: [String: JSON] = [:]
                if let b = data["brightness_pct"]?.double { a["brightness"] = JSON((b * 2.55).rounded()) }
                if let k = data["color_temp_kelvin"] { a["color_temp_kelvin"] = k; a["color_mode"] = "color_temp"; a["hs_color"] = .null }
                if let h = data["hs_color"] { a["hs_color"] = h; a["color_mode"] = "hs"; a["color_temp_kelvin"] = .null }
                if states[id]?["a"]["brightness"].double == nil && a["brightness"] == nil { a["brightness"] = 200; a["color_mode"] = "color_temp"; a["color_temp_kelvin"] = 2700 }
                await set(id, "on", a)
            case ("fan", "set_percentage"): await set(id, (data["percentage"]?.double ?? 0) > 0 ? "on" : "off", ["percentage": data["percentage"] ?? 0, "preset_mode": id.contains("purif") ? "Mode" : states[id]?["a"]["preset_mode"] ?? .null])
            case ("fan", "set_preset_mode"): await set(id, "on", ["preset_mode": data["preset_mode"] ?? .null])
            case ("fan", "turn_on") where data["preset_mode"] != nil: await set(id, "on", ["preset_mode": data["preset_mode"] ?? .null])
            case ("fan", "oscillate"): await set(id, nil, ["oscillating": data["oscillating"] ?? false])
            case ("vacuum", "start"), ("vacuum", "vacuum_clean_segment"), ("vacuum", "vacuum_clean_zone"): await set(id, "cleaning")
            case ("vacuum", "vacuum_rename_segment"):
                var rooms = states["camera.robot_map"]?["a"]["rooms"].object ?? [:]
                let k = data["segment_id"]?.int.map(String.init) ?? ""
                rooms[k] = Self.with(rooms[k] ?? .null, "custom_name", data["segment_name"] ?? .null)
                await set("camera.robot_map", nil, ["rooms": .object(rooms)])
            case ("vacuum", "vacuum_set_restricted_zone"):
                func areas(_ k: String) -> JSON { .array((data[k]?.array ?? []).map { ["x0": $0[0], "y0": $0[1], "x2": $0[2], "y2": $0[3]] }) }
                await set("camera.robot_map", nil, ["no_go_areas": areas("zones"), "no_mopping_areas": areas("no_mops"), "virtual_walls": .array((data["walls"]?.array ?? []).map { ["x0": $0[0], "y0": $0[1], "x1": $0[2], "y1": $0[3]] })])
            case ("vacuum", "vacuum_set_cleaning_sequence"):
                for (i, r) in (data["cleaning_sequence"]?.array ?? []).enumerated() { await set("select.robot_room_\(r.int ?? 0)_order", String(i + 1)) }
            case ("vacuum", "vacuum_merge_segments"), ("vacuum", "vacuum_split_segments"), ("vacuum", "vacuum_delete_map"), ("vacuum", "vacuum_rename_map"):
                throw HAError.server("Disponible avec un vrai robot : la carte de la démo est fixe.")
            case ("vacuum", "pause"): await set(id, "paused")
            case ("vacuum", "return_to_base"):
                await set(id, "returning")
                Task { try? await Task.sleep(for: .seconds(4)); await self.set(id, "docked") }
            case ("vacuum", "set_fan_speed"): await set(id, nil, ["fan_speed": data["fan_speed"] ?? .null])
            case ("select", "select_option"): await set(id, data["option"]?.string)
            case ("scene", "turn_on"):
                let reading = id == "scene.lecture"
                for l in states[id]?["a"]["entity_id"].strings ?? [] where l.hasPrefix("light.") {
                    await set(l, "on", ["brightness": reading ? 230 : 110, "color_mode": "color_temp", "color_temp_kelvin": reading ? 4000 : 2200, "hs_color": .null])
                }
            case ("automation", "trigger"): await set(id, nil, ["last_triggered": .string(Dates.iso(Date()))])
            case ("button", "press"):
                await set(id, Dates.iso(Date()))
                let worn = id.contains("purificateur") ? "sensor.purificateur_filter_life" : id.replacingOccurrences(of: "button.robot_reset_", with: "sensor.robot_") + "_life"
                if states[worn] != nil { await set(worn, "100") }
            case ("number", "set_value"): await set(id, data["value"]?.text)
            case (_, "turn_on"): await set(id, "on", data)
            case (_, "turn_off"): await set(id, "off")
            default: break
            }
        }
    }

    func rest(_ method: String, _ path: String, _ body: JSON?) async throws -> JSON {
        let id = String(path.split(separator: "/").last ?? "")
        if path.contains("automation/config") {
            switch method {
            case "GET": guard let a = automations[id] else { throw HAError.http(404) }; return a
            case "DELETE": automations[id] = nil; states["automation.\(id)"] = nil; await push?(["r": [.string("automation.\(id)")]])
            default:
                let new = states["automation.\(id)"] == nil
                automations[id] = Self.with(body ?? .null, "id", .string(id))
                if new {
                    let s: JSON = ["s": "on", "a": ["friendly_name": body?["alias"] ?? "", "id": .string(id)], "lc": JSON(Date().timeIntervalSince1970)]
                    states["automation.\(id)"] = s
                    await push?(["a": .object(["automation.\(id)": s])])
                } else { await set("automation.\(id)", nil, ["friendly_name": body?["alias"] ?? ""]) }
            }
            return ["result": "ok"]
        }
        if path.contains("scene/config") {
            let e = states.first { $0.key.hasPrefix("scene.") && $0.value["a"]["id"].string == id }?.key ?? "scene.\(id)"
            if method == "DELETE" { states[e] = nil; await push?(["r": [.string(e)]]); return .null }
            let s: JSON = ["s": "unknown", "a": ["friendly_name": body?["name"] ?? "", "icon": body?["icon"] ?? "", "id": .string(id), "entity_id": JSON(Array((body?["entities"].object ?? [:]).keys))], "lc": JSON(Date().timeIntervalSince1970)]
            states[e] = s
            await push?(["a": .object([e: s])])
            return .null
        }
        throw HAError.server("Pas disponible dans la démo : connecte ta vraie maison.")
    }

    // MARK: Historique inventé

    private static func wave(_ id: String, _ t: Double) -> Double {
        let h = t.truncatingRemainder(dividingBy: 86_400) / 3600, d = t / 86_400
        let n = sin(t / 5000) * 0.5 + sin(t / 1700 + 2) * 0.3 + sin(d * 2.1) * 0.8
        if id.contains("pm2_5") { return max(2, 8 + 3 * n + 26 * exp(-pow(h - 18.7, 2) / 0.8) + 9 * exp(-pow(h - 11.5, 2) / 0.5)) }
        if id.contains("humidity") { return 46 + 3.5 * n + 7 * exp(-pow(h - 7, 2) / 1.5) }
        if id.contains("temperature") { return 19.6 + 0.35 * n + 1.3 * sin((h - 9) / 24 * 2 * .pi) }
        return 50
    }

    private func statistics(_ f: [String: JSON]) -> JSON {
        guard let start = Dates.parse(f["start_time"]?.string) else { return .null }
        let step: Double = switch f["period"]?.string { case "5minute": 300; case "day": 86_400; default: 3600 }
        var out: [String: JSON] = [:]
        for id in f["statistic_ids"]?.strings ?? [] where ["pm2_5", "humidity", "temperature"].contains(where: { id.contains($0) }) {
            out[id] = .array(stride(from: start.timeIntervalSince1970, to: Date().timeIntervalSince1970, by: step).map { t in
                let v = stride(from: 0.0, to: 1, by: step > 300 ? 0.04 : 0.5).map { Self.wave(id, t + $0 * step) }
                return ["start": JSON(t * 1000), "mean": JSON(v.reduce(0, +) / Double(v.count)), "min": JSON(v.min()!), "max": JSON(v.max()!)]
            })
        }
        return .object(out)
    }

    private func history(_ f: [String: JSON]) -> JSON {
        guard let start = Dates.parse(f["start_time"]?.string) else { return .null }
        let cal = Calendar.current, now = Date()
        var out: [String: JSON] = [:]
        for id in f["entity_ids"]?.strings ?? [] {
            var rows: [JSON] = []
            func add(_ d: Date, _ s: String, _ a: [String: JSON] = [:]) { if d < now { rows.append(["s": .string(s), "a": .object(a), "lu": JSON(max(d, start).timeIntervalSince1970)]) } }
            var day = cal.startOfDay(for: start)
            while day < now {
                func at(_ h: Double) -> Date { day.addingTimeInterval(h * 3600) }
                let k = Double(cal.component(.day, from: day) * 7 % 5) / 5, weekend = cal.isDateInWeekend(day)
                switch id {
                case "light.salon":
                    add(at(0), "off"); add(at(7), "on", ["brightness": 200, "color_temp_kelvin": 4000]); add(at(8), "off")
                    add(at(17.2 + k), "on", ["brightness": 210, "color_temp_kelvin": 2900]); add(at(22.5 + k), "off")
                case "light.chevet": add(at(0), "off"); add(at(21.8 + k), "on", ["brightness": 90, "color_temp_kelvin": 2200]); add(at(23.2 + k / 2), "off")
                case "fan.purificateur":
                    add(at(0), "on", ["preset_mode": "Nuit"]); add(at(8), "on", ["preset_mode": "Auto"])
                    add(at(18.3), "on", ["percentage": JSON(70 + k * 20)]); add(at(20), "on", ["preset_mode": "Auto"]); add(at(23), "on", ["preset_mode": "Nuit"])
                case "fan.ventilateur": add(at(0), "off"); if weekend { add(at(14), "on", ["percentage": 45]); add(at(17), "off") }
                case "vacuum.robot": add(at(0), "docked"); if !weekend { add(at(10), "cleaning"); add(at(11.1), "docked") }
                default: break
                }
                day = cal.date(byAdding: .day, value: 1, to: day)!
            }
            out[id] = .array(rows)
        }
        return .object(out)
    }

    // MARK: Plan

    private static let shapes: [(Int, String, CGRect, [CGFloat])] = [
        (1, "Salon", CGRect(x: 0, y: 0, width: 5400, height: 4300), [0.55, 0.69, 0.80]), (2, "Cuisine", CGRect(x: 5400, y: 0, width: 3100, height: 3000), [0.90, 0.74, 0.55]),
        (3, "Chambre", CGRect(x: 0, y: 4300, width: 4200, height: 3500), [0.70, 0.65, 0.83]), (4, "Salle de bain", CGRect(x: 4200, y: 4300, width: 2500, height: 2400), [0.58, 0.78, 0.71]),
    ]
    private static let size = CGSize(width: 950, height: 880)
    private static func px(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * 0.1 + 50, y: size.height - 50 - y * 0.1) }

    private static var plan: (JSON, JSON) {
        let rooms = Dictionary(uniqueKeysWithValues: shapes.map { id, n, r, _ -> (String, JSON) in
            (String(id), ["room_id": JSON(id), "name": .string(n), "x0": JSON(Double(r.minX)), "y0": JSON(Double(r.minY)), "x1": JSON(Double(r.maxX)), "y1": JSON(Double(r.maxY)), "x": JSON(Double(r.midX)), "y": JSON(Double(r.midY))])
        })
        let cal: [JSON] = [(0.0, 0.0), (1000, 0), (0, 1000)].map { x, y in
            let p = px(x, y)
            return ["vacuum": ["x": JSON(x), "y": JSON(y)], "map": ["x": JSON(Double(p.x)), "y": JSON(Double(p.y))]]
        }
        return (.object(rooms), .array(cal))
    }

    func data(_ path: String) async throws -> Data {
        let s = Self.size
        guard let c = CGContext(data: nil, width: Int(s.width), height: Int(s.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw HAError.http(500) }
        for (_, _, r, col) in Self.shapes {
            let q = CGRect(x: r.minX * 0.1 + 50, y: r.minY * 0.1 + 50, width: r.width * 0.1, height: r.height * 0.1)
            c.setFillColor(CGColor(srgbRed: col[0], green: col[1], blue: col[2], alpha: 1))
            c.fill(q)
            c.setStrokeColor(CGColor(srgbRed: 0.32, green: 0.35, blue: 0.40, alpha: 1))
            c.setLineWidth(7)
            c.stroke(q)
        }
        // Portes
        c.setLineWidth(9)
        for (a, b, col) in [(CGPoint(x: 590, y: 200), CGPoint(x: 590, y: 280), 0), (CGPoint(x: 200, y: 480), CGPoint(x: 280, y: 480), 0), (CGPoint(x: 510, y: 480), CGPoint(x: 570, y: 480), 0)] {
            let k = Self.shapes[col].3
            c.setStrokeColor(CGColor(srgbRed: k[0], green: k[1], blue: k[2], alpha: 1))
            c.move(to: a); c.addLine(to: b); c.strokePath()
        }
        let out = NSMutableData()
        guard let img = c.makeImage(), let d = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { throw HAError.http(500) }
        CGImageDestinationAddImage(d, img, nil)
        CGImageDestinationFinalize(d)
        return out as Data
    }
}

private extension Dictionary where Key == String, Value == JSON { var json: JSON { .object(self) } }

extension Prefs {
    static let demo: Prefs = {
        var p = Prefs()
        p.favorites = ["d_lamp1", "d_air", "d_vac"]
        p.spots = ["d_lamp1": Spot(x: 0.20, y: 0.82), "d_air": Spot(x: 0.52, y: 0.88), "d_lamp2": Spot(x: 0.12, y: 0.18), "d_fan": Spot(x: 0.40, y: 0.36), "d_occ": Spot(x: 0.50, y: 0.55)]
        return p
    }()
}
