import SwiftUI

struct AddDeviceView: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var found: [Home.Discovered] = []
    @State private var all: [Integration] = []
    @State private var loading = true
    @State private var search = ""
    /// Va droit à la carte du robot.
    var robot = false

    /// L'identifiant diffère de celui de la marque : la même liste contient aussi toutes les marques.
    private struct Guide: Identifiable { var id: String { "guide." + handler }; let handler: String; let title: String; let symbol: String; let detail: String; let help: String; var custom = false }
    private let guides = [
        Guide(handler: "yeelight", title: "Ampoule Mi ou Yeelight", symbol: "lightbulb.fill", detail: "Avec son adresse IP", help: "Il faut d'abord activer le « Contrôle LAN » de l'ampoule dans l'app Yeelight (même compte Xiaomi). Son adresse IP se trouve dans l'app Yeelight, dans Xiaomi Home ou dans ta box."),
        Guide(handler: "xiaomi_miio", title: "Purificateur ou ventilateur Xiaomi", symbol: "air.purifier.fill", detail: "Compte Xiaomi, ou adresse IP et jeton", help: "Entre ton compte Xiaomi et sa région : Home Assistant récupère le jeton de l'appareil puis lui parle directement sur ton Wi-Fi. Tu peux aussi cocher la saisie manuelle pour donner l'adresse IP et le jeton."),
        Guide(handler: "dreame_vacuum", title: "Robot S10+ avec sa carte", symbol: "robotic.vacuum.fill", detail: "Avec l'extension « Dreame Vacuum »", help: "Garde « Xiaomi » comme type de compte, puis entre le compte et la région de l'app Xiaomi Home. La carte de la maison arrive après un nettoyage complet.", custom: true),
        Guide(handler: "xiaomi_home", title: "Tout le compte Xiaomi Home", symbol: "house.and.flag.fill", detail: "Avec l'extension de Xiaomi", help: "Utile si un appareil refuse la connexion directe. Les commandes passent alors en partie par le cloud de Xiaomi.", custom: true),
    ]

    @ViewBuilder private func destination(_ g: Guide) -> some View {
        if let x = Home.Extension(rawValue: g.handler), !all.contains(where: { $0.id == g.handler }) { ExtensionView(title: g.title, help: g.help, item: x, close: { dismiss() }) }
        else { FlowView(handler: g.handler, title: g.title, help: g.help, resume: nil, close: { dismiss() }) }
    }

    var body: some View {
        NavigationStack {
            if robot {
                Group { if loading { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) } else if let g = guides.first(where: { $0.handler == "dreame_vacuum" }) { destination(g) } }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
                    .task { all = (try? await home.integrations()) ?? []; loading = false }
            } else { list }
        }
        .sheetSize(560, 680)
    }

    private var list: some View {
            List {
                if home.isDemo { Label("Dans la démo, tu peux regarder, mais pas ajouter d'appareil.", systemImage: "info.circle").font(.subheadline) }
                if !home.isAdmin { Label("Il faut un compte administrateur de Home Assistant.", systemImage: "lock.fill").font(.subheadline) }
                if search.isEmpty {
                    if !found.isEmpty {
                        Section("Détectés sur ton réseau") {
                            ForEach(found) { f in NavigationLink { FlowView(handler: f.handler, title: f.title, help: nil, resume: f.id, close: { dismiss() }) } label: { Label { VStack(alignment: .leading) { Text(f.title); Text(name(f.handler)).font(.caption).foregroundStyle(.secondary) } } icon: { Image(systemName: "dot.radiowaves.left.and.right") } } }
                        }
                    }
                    Section {
                        ForEach(guides) { g in
                            NavigationLink { destination(g) } label: {
                                Label { VStack(alignment: .leading, spacing: 2) { Text(g.title).font(.headline); Text(home.uses(g.handler) ? "Déjà connecté" : g.detail).font(.subheadline).foregroundStyle(home.uses(g.handler) ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary)) } } icon: { Image(systemName: g.symbol) }.padding(.vertical, 4)
                            }
                            .disabled(loading && g.custom)
                        }
                    } header: { Text("Tes appareils Xiaomi") } footer: {
                        if home.robotWithoutMap != nil { Text("Pour la carte et les pièces du robot, prends « Robot S10+ avec sa carte », même si le compte Xiaomi est déjà connecté.") }
                    }
                }
                Section(search.isEmpty ? "Toutes les marques" : "Résultats") {
                    if loading { ProgressView() }
                    let list = search.isEmpty ? all : all.filter { $0.name.localizedStandardContains(search) || $0.id.localizedStandardContains(search) }
                    ForEach(list) { i in NavigationLink(i.name) { FlowView(handler: i.id, title: i.name, help: nil, resume: nil, close: { dismiss() }) } }
                    if !loading && list.isEmpty { Text("Aucun résultat.").foregroundStyle(.secondary) }
                }
            }
            .disabled(home.isDemo || !home.isAdmin)
            .searchable(text: $search, prompt: "Philips Hue, Shelly, IKEA…")
            .navigationTitle("Ajouter un appareil").inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
            .task {
                async let f = home.discovered()
                all = (try? await home.integrations()) ?? []
                found = await f
                loading = false
            }
    }
    private func name(_ h: String) -> String { all.first { $0.id == h }?.name ?? h }
}

/// Installe une extension de la Marketplace, puis enchaîne sur la connexion de l'appareil.
private struct ExtensionView: View {
    @Environment(Home.self) private var home
    let title: String
    let help: String
    let item: Home.Extension
    let close: () -> Void
    private enum Phase: Equatable { case ask, working(String), restart, ready }
    @State private var phase = Phase.ask
    @State private var error: String?
    @State private var updates = false

    var body: some View {
        if phase == .ready { FlowView(handler: item.rawValue, title: title, help: help, resume: nil, close: close) } else {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("HestiaVestia va installer « \(item.name) »", systemImage: "puzzlepiece.extension.fill").font(.headline)
                        Text(item == .dreame ? "C'est elle qui apporte la carte du robot, les pièces et l'usure des brosses." : "L'extension de Xiaomi, pour tous les appareils de ton compte.").foregroundStyle(.secondary)
                    }
                    LabeledContent("Auteur") { Link(item.repository, destination: URL(string: "https://github.com/\(item.repository)")!) }
                } footer: {
                    Text("Elle vient de la Marketplace, pas de l'équipe de Home Assistant, qui ne contrôle pas son code. Une fois installée, elle a accès à tout ton serveur. En continuant, tu acceptes l'avertissement de la Marketplace.")
                }
                Section {
                    switch phase {
                    case .working(let t): HStack(spacing: 12) { ProgressView().controlSize(.small); Text(t) }
                    case .restart: Button("Redémarrer Home Assistant") { run("Redémarrage… environ une minute") { try await home.restart(); try await settle() } }
                    default: if home.hasMarketplace { Button("Installer et continuer") { run("Installation…") { try await home.install(item); try await settle() } } } else {
                        Text("Il faut d'abord mettre Home Assistant à jour (2026.11 ou plus récent)."); Button("Voir les mises à jour") { updates = true }
                    }
                    }
                    if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
                } footer: { if phase == .restart { Text("Home Assistant doit redémarrer pour la charger. Tes scénarios s'arrêtent pendant ce temps.") } }
            }
            .formStyle(.grouped).navigationTitle(title).inlineTitle()
            .navigationDestination(isPresented: $updates) { UpdatesView() }
        }
    }

    private func settle() async throws {
        for _ in 0..<10 {
            if await home.isInstalled(item), !(await home.restartNeeded()) { phase = .ready; return }
            try await Task.sleep(for: .seconds(1))
        }
        phase = .restart
    }
    private func run(_ t: String, _ w: @escaping () async throws -> Void) {
        error = nil; phase = .working(t)
        Task { do { try await w() } catch { self.error = error.localizedDescription; phase = .ask } }
    }
}

private struct FlowView: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    let handler: String
    let title: String
    let help: String?
    let resume: String?
    let close: () -> Void
    @State private var step: FlowStep?
    @State private var values: [String: JSON] = [:]
    @State private var texts: [String: String] = [:]
    @State private var busy = false
    @State private var error: String?
    @State private var finished = false
    @State private var before: Set<String> = []
    @State private var area: String?
    @State private var login = false

    var body: some View {
        Form {
            if let help, step?.step != nil, !finished { Section { Label(help, systemImage: "info.circle").font(.subheadline) } }
            if let s = step { content(s) } else if error == nil { ProgressView().frame(maxWidth: .infinity) }
            if let error { Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red); Button("Recommencer") { begin() } } }
        }
        .formStyle(.grouped).navigationTitle(title).inlineTitle()
        .disabled(busy)
        .overlay { if busy { ProgressView().controlSize(.large).padding(24).glass(.rect(cornerRadius: 20)) } }
        .task { if step == nil { before = Set(home.devices.map(\.id)); texts = await home.translations(handler); begin() } }
        .onDisappear { if let s = step, !finished, resume == nil { home.cancelFlow(s.id) } }
    }

    @ViewBuilder private func content(_ s: FlowStep) -> some View {
        switch s.kind {
        case .form:
            if s.needsBrowser { browser("Cette étape a besoin de Home Assistant.") } else {
                Section {
                    if let d = s.text(texts, "step.\(s.step).description").map(FlowStep.split) {
                        if !d.text.isEmpty { Text((try? AttributedString(markdown: d.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(d.text)).font(.subheadline).foregroundStyle(.secondary) }
                        if let i = d.image.flatMap(Image.init(data:)) { i.resizable().scaledToFit().frame(maxWidth: 280, minHeight: 80, maxHeight: 140).clipShape(.rect(cornerRadius: 10)).frame(maxWidth: .infinity).accessibilityLabel("Image à recopier") }
                    }
                    let extras = s.extras, hidden = Set(extras.map(\.name))
                    ForEach(s.fields) { f in if f.kind != .unsupported, !hidden.contains(f.name) { field(f, s) } }
                    if !extras.isEmpty {
                        DisclosureGroup("Autres options (déjà réglées)") { ForEach(extras) { field($0, s) } }
                    }
                    if s.handler == "dreame_vacuum", s.step == "dvc" { Text("HestiaVestia n'en a pas besoin : laisse vide et continue.").font(.subheadline) }
                    ForEach(s.errors.sorted { $0.key < $1.key }, id: \.key) { k, v in
                        Label((k == "base" ? "" : "\(label(k, s)) : ") + (s.text(texts, "error.\(v)") ?? v.replacingOccurrences(of: "_", with: " ")), systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.red)
                    }
                } header: { if let t = s.text(texts, "step.\(s.step).title") { Text(t) } }
                Section { Button("Continuer") { submit(s) }.disabled(!s.complete(values)) }
            }
        case .menu(let o):
            Section { ForEach(o, id: \.self) { x in Button(x.label.isEmpty ? s.text(texts, "step.\(s.step).menu_options.\(x.value)") ?? x.value : x.label) { send(s, ["next_step_id": .string(x.value)]) } } }
        case .external(let u):
            Section { Text("Termine la connexion dans le navigateur, puis reviens ici."); if let u { Link("Ouvrir le navigateur", destination: u) }; Button("J'ai terminé") { reload(s) } }
        case .progress:
            Section {
                if let u = s.login {
                    Text("Connecte-toi à ton compte. La suite s'affiche ici toute seule.")
                    Button("Ouvrir la page de connexion") { login = true }.buttonStyle(.borderedProminent)
                        .sheet(isPresented: $login) { if let server = session.credentials?.localURL { LoginPage(url: u, server: server) {} } }
                    HStack(spacing: 12) { ProgressView().controlSize(.small); Text("En attente de ta connexion…").foregroundStyle(.secondary) }
                } else { HStack { ProgressView(); Text(s.text(texts, "progress.\(s.action)") ?? s.text(texts, "step.\(s.step).description") ?? "Home Assistant travaille…") } }
            }
            .task(id: s.id + s.step) { await follow(s) }
        case .aborted(let r): Section { Label(s.text(texts, "abort.\(r)") ?? "Ajout arrêté (\(r.replacingOccurrences(of: "_", with: " "))).", systemImage: "info.circle"); Button("Fermer", action: close) }
        case .done: done
        }
    }

    @ViewBuilder private var done: some View {
        let new = home.devices.filter { !before.contains($0.id) }
        Section { Label("C'est ajouté", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(.green); ForEach(new) { d in Label(d.name, systemImage: d.kind.symbol) } }
        if !new.isEmpty {
            Section("Dans quelle pièce ?") { AreaPicker(area: $area) }
        }
        Section {
            Button("Terminer") {
                if let area { home.perform { for d in new where d.isRegistered { try await home.update(d, area: .some(area)) } } }
                close()
            }
        }
    }

    private func label(_ k: String, _ s: FlowStep) -> String {
        s.text(texts, "step.\(s.step).data.\(k)") ?? ["host": "Adresse IP", "token": "Jeton", "username": "Identifiant", "password": "Mot de passe", "region": "Région"][k] ?? k.replacingOccurrences(of: "_", with: " ").capitalized
    }

    @ViewBuilder private func field(_ f: FlowStep.Field, _ s: FlowStep) -> some View {
        let l = label(f.name, s) + (f.required ? "" : " (facultatif)")
        let text = Binding(get: { values[f.name]?.text ?? "" }, set: { values[f.name] = $0.isEmpty ? nil : .string($0) })
        VStack(alignment: .leading, spacing: 4) {
            switch f.kind {
            case .text(let secret): if secret { SecureField(l, text: text) } else { TextField(l, text: text).urlInput() }
            case .number: TextField(l, text: text).decimalPad()
            case .toggle: Toggle(label(f.name, s), isOn: Binding(get: { values[f.name]?.bool ?? false }, set: { values[f.name] = .bool($0) }))
            case .choice(let o, let multiple):
                if multiple {
                    Text(l).font(.headline)
                    ForEach(o, id: \.self) { x in
                        Toggle(name(x, f), isOn: Binding(get: { values[f.name]?.strings.contains(x.value) ?? false }, set: { on in let c = values[f.name]?.strings ?? []; values[f.name] = JSON(on ? c + [x.value] : c.filter { $0 != x.value }) }))
                    }
                } else {
                    Picker(l, selection: text) {
                        if values[f.name] == nil || !f.required { Text("—").tag("") }
                        ForEach(o, id: \.self) { Text(name($0, f)).tag($0.value) }
                    }
                }
            case .unsupported: EmptyView()
            }
            if let h = s.text(texts, "step.\(s.step).data_description.\(f.name)") { Text(h).font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func name(_ o: FlowStep.Field.Option, _ f: FlowStep.Field) -> String {
        if f.name.contains("country") || f.name.contains("region") || f.name.contains("server"), let n = ["cn": "Chine", "de": "Europe (de)", "i2": "Inde", "ru": "Russie", "sg": "Singapour", "us": "États-Unis"][o.value] { return n }
        return o.label.isEmpty ? o.value : o.label
    }

    private func browser(_ t: String) -> some View {
        Section { Text(t); if let u = session.credentials?.localURL { Link("Ouvrir Home Assistant", destination: u.appending(path: "config/integrations")) }; Button("Fermer", action: close) }
    }

    private func begin() { run { if let resume { try await home.resumeFlow(resume) } else { try await home.startFlow(handler) } } }
    private func reload(_ s: FlowStep) { run { try await home.resumeFlow(s.id) } }
    /// Suit une étape en cours sans bloquer l'écran, jusqu'à la suivante.
    private func follow(_ s: FlowStep) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, step?.id == s.id, step?.step == s.step else { return }
            do {
                let n = try await home.resumeFlow(s.id)
                if case .progress = n.kind, n.step == s.step, n.login == s.login { continue }
                login = false; show(n)
            } catch HAError.http(404) { error = "L'ajout a expiré. Recommence."; return } catch {}
        }
    }
    private func submit(_ s: FlowStep) {
        var d: [String: JSON] = [:]
        for f in s.fields {
            var empty: JSON? = f.kind == .toggle ? .bool(false) : nil
            if case .choice(_, multiple: true) = f.kind, f.required { empty = .array([]) }
            guard let v = values[f.name] ?? empty else { continue }
            if f.kind == .number {
                guard let n = Double(v.text.replacingOccurrences(of: ",", with: ".")) else { error = "« \(label(f.name, s)) » doit être un nombre."; return }
                d[f.name] = JSON(f.isInteger ? n.rounded() : n)
            } else { d[f.name] = v }
        }
        send(s, d)
    }
    private func send(_ s: FlowStep, _ d: [String: JSON]) { run { try await home.submitFlow(s.id, d) } }

    private func run(_ w: @escaping () async throws -> FlowStep) {
        error = nil; busy = true
        Task {
            defer { busy = false }
            do {
                show(try await w())
            } catch { self.error = error.localizedDescription }
        }
    }
    private func show(_ n: FlowStep) {
        if case .done = n.kind { finished = true; if handler == "dreame_vacuum" { home.prefs.tidyMap = true } } else if case .aborted = n.kind { finished = true }
        // Après une erreur de saisie, on garde ce qui a été tapé.
        if n.step != step?.step || n.id != step?.id { values = n.start }
        step = n
    }
}
