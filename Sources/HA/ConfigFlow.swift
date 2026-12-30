import Foundation

/// Formulaire d'ajout envoyé par Home Assistant, affiché avec des champs natifs.
struct FlowStep: Sendable {
    struct Field: Identifiable, Sendable {
        enum Kind: Sendable, Equatable { case text(secret: Bool), number, toggle, choice([Option], multiple: Bool), unsupported }
        struct Option: Sendable, Hashable { let value: String; let label: String }
        var id: String { name }
        let name: String
        let kind: Kind
        let required: Bool
        let initial: JSON
        let isInteger: Bool
    }
    enum Kind: Sendable { case form, menu([Field.Option]), external(URL?), progress, done(title: String), aborted(String) }
    let id: String
    let handler: String
    let step: String
    let kind: Kind
    let fields: [Field]
    let errors: [String: String]
    let placeholders: [String: String]
    /// Ce que Home Assistant attend pendant une étape « progress ».
    let action: String

    init(_ j: JSON) {
        id = j["flow_id"].string ?? ""
        let h = j["handler"].string ?? ""
        handler = h
        step = j["step_id"].string ?? ""
        placeholders = j["description_placeholders"].object.mapValues(\.text)
        action = j["progress_action"].string ?? ""
        errors = j["errors"].object.compactMapValues(\.string)
        fields = j["type"].string == "form" ? j["data_schema"].array.flatMap(Self.fields) : []
        switch j["type"].string {
        case "form": kind = .form
        case "menu":
            let m = j["menu_options"]
            kind = .menu(m.array.isEmpty ? m.object.map { .init(value: $0.key, label: $0.value.text) }.sorted { $0.label < $1.label } : m.strings.map { .init(value: $0, label: "") })
        case "external": kind = .external(j["url"].string.flatMap(URL.init))
        case "progress": kind = .progress
        case "create_entry": kind = .done(title: j["title"].string ?? "")
        default: kind = .aborted(j["reason"].string ?? "unknown")
        }
    }

    private static func fields(_ f: JSON) -> [Field] {
        if f["type"].string == "expandable" { return f["schema"].array.flatMap(fields).map { Field(name: $0.name, kind: .unsupported, required: $0.required, initial: $0.initial, isInteger: false) } }
        guard let name = f["name"].string else { return [] }
        let initial = f["default"].isNull ? f["description"]["suggested_value"] : f["default"]
        let required = f["required"].bool ?? false
        func options(_ a: [JSON]) -> [Field.Option] {
            a.compactMap { o in
                if let s = o.string { return .init(value: s, label: "") }
                if !o.array.isEmpty { return .init(value: o[0].text, label: o[1].text) }
                return o["value"].string.map { .init(value: $0, label: o["label"].string ?? "") }
            }
        }
        var integer = false
        let kind: Field.Kind
        if let (sel, conf) = f["selector"].object.first {
            switch sel {
            case "text": kind = conf["multiple"].bool == true ? .unsupported : .text(secret: conf["type"].string == "password")
            case "number": kind = .number
            case "boolean": kind = .toggle
            case "select": kind = .choice(options(conf["options"].array), multiple: conf["multiple"].bool ?? false)
            default: kind = .unsupported
            }
        } else {
            switch f["type"].string {
            case "string": kind = .text(secret: f["secret"].bool == true || name.contains("password"))
            case "integer": kind = .number; integer = true
            case "float": kind = .number
            case "boolean": kind = .toggle
            case "select": kind = .choice(options(f["options"].array), multiple: false)
            case "multi_select":
                let o = f["options"]
                kind = .choice(o.array.isEmpty ? o.object.map { .init(value: $0.key, label: $0.value.text) }.sorted { $0.label < $1.label } : options(o.array), multiple: true)
            default: kind = .unsupported
            }
        }
        return [Field(name: name, kind: kind, required: required, initial: initial, isInteger: integer)]
    }

    /// Un champ obligatoire que l'app ne sait pas afficher : mieux vaut finir dans Home Assistant.
    var needsBrowser: Bool { fields.contains { $0.kind == .unsupported && $0.required && $0.initial.isNull } }

    /// Page de connexion glissée dans le texte d'une étape, comme le fait l'extension Xiaomi Home.
    var login: URL? {
        for v in placeholders.values {
            guard let r = v.range(of: #"href="[^"]+""#, options: .regularExpression) else { continue }
            if let u = URL(string: v[r].dropFirst(6).dropLast().replacingOccurrences(of: "&amp;", with: "&")), u.scheme == "https" { return u }
        }
        return nil
    }

    /// Textes français de l'intégration, avec leurs valeurs insérées.
    func text(_ t: [String: String], _ path: String) -> String? {
        guard var s = t["component.\(handler).config.\(path)"], !s.isEmpty else { return nil }
        for (k, v) in placeholders { s = s.replacingOccurrences(of: "{\(k)}", with: v) }
        return s
    }

    /// Texte prêt à lire, et image glissée dedans (le captcha de Xiaomi arrive ainsi).
    static func split(_ s: String) -> (text: String, image: Data?) {
        var image: Data?
        var t = s
        while let r = t.range(of: #"!\[[^\]]*\]\([^)]*\)"#, options: .regularExpression) {
            let link = t[r]
            if image == nil, let b = link.range(of: "base64,") { image = Data(base64Encoded: String(link[b.upperBound...].dropLast()), options: .ignoreUnknownCharacters) }
            t.removeSubrange(r)
        }
        t = t.replacingOccurrences(of: #"(?m)^[ \t]*#+[ \t]*"#, with: "", options: .regularExpression)
        return (t.trimmingCharacters(in: .whitespacesAndNewlines), image)
    }

    /// HestiaVestia écrit lui-même les noms et place le robot et sa base : sur l'image, ils feraient double emploi.
    static func tidyMap(_ hidden: JSON) -> JSON {
        let mine = ["icon", "name", "name_background", "order", "suction_level", "water_volume", "cleaning_times", "cleaning_mode", "mopping_mode", "charger", "robot"]
        let old = hidden.strings
        return .array((old + mine.filter { !old.contains($0) }).map { .string($0) })
    }

    /// Un choix multiple peut rester vide ; le reste des champs obligatoires doit être rempli.
    func complete(_ values: [String: JSON]) -> Bool {
        fields.allSatisfy { f in
            if !f.required || f.kind == .unsupported || f.kind == .toggle { return true }
            if case .choice(_, multiple: true) = f.kind { return true }
            return !(values[f.name]?.text ?? "").isEmpty
        }
    }

    /// Dans un long formulaire, ce qui est déjà bien réglé se range à part : il ne reste que l'essentiel.
    var extras: [Field] {
        guard fields.count > 5 else { return [] }
        let v = start
        return fields.filter { f in
            if case .text = f.kind { return false }
            return f.kind != .unsupported && errors[f.name] == nil && (!f.required || f.kind == .toggle || v[f.name] != nil || !f.initial.isNull)
        }
    }

    /// Ce qui est déjà rempli à l'ouverture de l'étape.
    var start: [String: JSON] {
        var v = Dictionary(fields.filter { !$0.initial.isNull && $0.initial.text != "" || !$0.initial.array.isEmpty }.map { ($0.name, $0.initial) }, uniquingKeysWith: { $1 })
        if handler == "dreame_vacuum", let h = v["hidden_map_objects"] ?? (fields.contains { $0.name == "hidden_map_objects" } ? .array([]) : nil) { v["hidden_map_objects"] = Self.tidyMap(h) }
        // Dreame Vacuum propose d'abord son propre compte ; le S10+ vit dans celui de Xiaomi.
        if handler == "dreame_vacuum", step == "user" {
            for f in fields { if case .choice(let o, multiple: false) = f.kind, let mi = o.first(where: { $0.value == "mi" }) { v[f.name] = .string(mi.value) } }
        }
        return v
    }
}

struct Integration: Identifiable, Hashable, Sendable { let id: String; let name: String; let custom: Bool }

extension Home {
    func integrations() async throws -> [Integration] {
        let r = try await backend.send("integration/descriptions")
        var out: [String: Integration] = [:]
        func scan(_ o: [String: JSON], custom: Bool, brand: String?) {
            for (k, v) in o {
                let name = v["name"].string ?? k
                if v["config_flow"].bool == true { out[k] = Integration(id: k, name: brand.map { name.contains($0) ? name : "\($0) · \(name)" } ?? name, custom: custom) }
                scan(v["integrations"].object, custom: custom, brand: name)
            }
        }
        scan(r["core"]["integration"].object, custom: false, brand: nil)
        scan(r["custom"]["integration"].object, custom: true, brand: nil)
        return out.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func translations(_ handler: String) async -> [String: String] {
        let r = try? await backend.send("frontend/get_translations", ["language": "fr", "category": "config", "integration": [.string(handler)], "config_flow": true])
        return (r?["resources"].object ?? [:]).compactMapValues(\.string)
    }
    /// Change les options d'affichage de la carte, sans toucher aux autres.
    func tidyRobotMap() async throws {
        guard let id = try await backend.send("config_entries/get", ["domain": "dreame_vacuum"]).array.first?["entry_id"].string else { throw HAError.server("L'extension du robot est introuvable.") }
        var j = try await backend.rest("POST", "api/config/config_entries/options/flow", ["handler": .string(id)])
        guard j["type"].string == "form", let flow = j["flow_id"].string else { throw HAError.server("L'extension du robot n'a pas ouvert ses options.") }
        // Les étapes d'options n'ont pas de nom d'extension : on le remet pour retrouver les bons réglages.
        if case .object(var o) = j { o["handler"] = "dreame_vacuum"; j = .object(o) }
        let r = try await backend.rest("POST", "api/config/config_entries/options/flow/\(flow)", .object(FlowStep(j).start))
        guard r["type"].string == "create_entry" else { throw HAError.server("L'extension du robot a refusé ce réglage.") }
        prefs.tidyMap = true
    }
    func startFlow(_ handler: String) async throws -> FlowStep {
        FlowStep(try await backend.rest("POST", "api/config/config_entries/flow", ["handler": .string(handler), "show_advanced_options": false]))
    }
    func resumeFlow(_ id: String) async throws -> FlowStep { FlowStep(try await backend.rest("GET", "api/config/config_entries/flow/\(id)", nil)) }
    func submitFlow(_ id: String, _ data: [String: JSON]) async throws -> FlowStep { FlowStep(try await backend.rest("POST", "api/config/config_entries/flow/\(id)", .object(data))) }
    func cancelFlow(_ id: String) { Task { [backend] in _ = try? await backend.rest("DELETE", "api/config/config_entries/flow/\(id)", nil) } }

    struct Discovered: Identifiable, Sendable { let id: String; let handler: String; let title: String }
    func discovered() async -> [Discovered] {
        let r = (try? await backend.send("config_entries/flow/progress"))?.array ?? []
        return r.compactMap { f in
            guard let id = f["flow_id"].string, let h = f["handler"].string, !["user", "reauth", "reconfigure"].contains(f["context"]["source"].text) else { return nil }
            let p = f["context"]["title_placeholders"].object
            return Discovered(id: id, handler: h, title: p["name"]?.string ?? p["model"]?.string ?? h.replacingOccurrences(of: "_", with: " ").capitalized)
        }
    }
}
