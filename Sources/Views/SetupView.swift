import SwiftUI
import MapKit

/// Les étapes qui restent pour une maison prête à l'emploi.
struct SetupView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack { content.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } } } }.sheetSize(560, 680)
    }
    @ViewBuilder private var content: some View {
        #if DEBUG
        // Captures d'écran : `-step place`.
        switch UserDefaults.standard.string(forKey: "step") { case "place": PlaceView(); case "remote": RemoteView(); default: SetupList() }
        #else
        SetupList()
        #endif
    }
}

@MainActor private func setupSteps(_ h: Home, _ s: Session) -> [(id: String, done: Bool)] {
    var out: [(String, Bool)] = h.isAdmin ? [("place", h.isPlaced && !h.needsBasics), ("devices", !h.controllable.isEmpty)] : []
    out.append(("remote", s.credentials?.remoteURL != nil))
    #if os(iOS)
    out.append(("presence", Presence.shared.isEnabled))
    #endif
    return out
}

struct SetupList: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    @AppStorage("setup.pending") private var pending = false
    @State private var adding = false

    var body: some View {
        let steps = setupSteps(home, session)
        Form {
            Section {
                ForEach(steps, id: \.id) { s in
                    switch s.id {
                    case "place": NavigationLink { PlaceView() } label: { row("Où est ta maison ?", "Pour la météo, le lever du soleil, les arrivées et les départs.", "mappin.and.ellipse", s.done) }
                    case "devices": Button { adding = true } label: { row("Ajoute tes appareils", "Ampoules, purificateur, ventilateur, robot…", "lightbulb.fill", s.done) }.buttonStyle(.plain)
                    case "remote": NavigationLink { RemoteView() } label: { row("Accède à la maison de l'extérieur", "Nécessaire pour éteindre quand tu pars.", "globe.europe.africa.fill", s.done) }
                    default: Button { home.perform { try await Presence.shared.enable(home); Presence.shared.askAlways() } } label: { row("Arrivées et départs", "Autorise ta position sur « Toujours ».", "figure.walk.departure", s.done) }.buttonStyle(.plain)
                    }
                }
            } header: { Text(steps.allSatisfy(\.done) ? "Ta maison est prête" : "Encore \(steps.count { !$0.done }) étape\(steps.count { !$0.done } > 1 ? "s" : "")") }
            footer: { Text("Tu peux t'arrêter et reprendre quand tu veux, depuis les réglages.") }
            #if os(macOS)
            Section("Sur ton iPhone") {
                Text("Installe HestiaVestia sur l'iPhone, puis ouvre-la sur le même Wi-Fi : elle trouve ta maison seule. Utilise l'identifiant et le mot de passe de ce compte.").font(.subheadline)
                Link("Comment installer HestiaVestia sur l'iPhone", destination: URL(string: "https://github.com/TmzVQS/HestiaVestia/blob/main/docs/INSTALLATION.md#iphone")!)
            }
            #endif
            if pending { Section { Button("Ne plus me le rappeler") { pending = false } } }
        }
        .formStyle(.grouped).navigationTitle("Mise en route").inlineTitle()
        .sheet(isPresented: $adding) { AddDeviceView() }
    }

    private func row(_ t: String, _ d: String, _ symbol: String, _ done: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: done ? "checkmark.circle.fill" : symbol).font(.title2).foregroundStyle(done ? Color.green : .accentColor).frame(width: 32)
            VStack(alignment: .leading, spacing: 2) { Text(t).font(.headline); Text(d).font(.subheadline).foregroundStyle(.secondary) }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6).contentShape(.rect)
        .accessibilityElement(children: .combine).accessibilityValue(done ? "Fait" : "À faire")
    }
}

/// Rappel sur l'accueil tant que l'assistant n'est pas terminé.
struct SetupCard: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    @Environment(Nav.self) private var nav
    @AppStorage("setup.pending") private var pending = false
    var body: some View {
        let left = setupSteps(home, session).count { !$0.done }
        if pending, !home.isDemo, home.loaded, left > 0 {
            Button { nav.sheet = .setup } label: {
                HStack(spacing: 14) {
                    Image(systemName: "checklist").font(.title2).foregroundStyle(.tint).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) { Text("Termine la mise en route").font(.headline); Text("Encore \(left) étape\(left > 1 ? "s" : "")").font(.subheadline).foregroundStyle(.secondary) }
                    Spacer(); Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }.card(padding: 14)
            }.buttonStyle(.plain)
        }
    }
}

struct PlaceView: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    /// Une maison neuve n'a pas encore de position : on part de la France entière.
    @State private var camera = MapCameraPosition.region(.init(center: .init(latitude: 46.6, longitude: 2.4), latitudinalMeters: 1_100_000, longitudinalMeters: 1_100_000))
    @State private var spot = Spot()
    @State private var chosen = false
    @State private var busy = false
    @State private var error: String?
    private let radius = 100.0, mapHeight = 280.0

    var body: some View {
        Form {
            Section {
                TextField("Adresse", text: $address, prompt: Text("12 rue des Lilas, Lyon")).onSubmit(search)
                Button("Chercher", systemImage: "magnifyingglass", action: search).disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Je suis à la maison : utiliser ma position", systemImage: "location.fill", action: locate)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            } footer: { Text("L'adresse est cherchée dans Plans d'Apple. Ta maison n'est enregistrée que sur ton serveur.") }
            Section {
                // Rien de ce que la carte annonce ne la redessine : sinon elle se relance elle-même sans fin.
                Map(position: $camera)
                    .onMapCameraChange(frequency: .continuous) { c in
                        spot.center = c.region.center
                        let p = mapHeight / max(1, c.region.span.latitudeDelta * 111_320)
                        if abs(p - spot.scale) > spot.scale * 0.01 { spot.scale = p }
                    }
                    .overlay { HomeCircle(spot: spot, radius: radius) }
                    .overlay { Image(systemName: "house.circle.fill").font(.title).foregroundStyle(.white, .tint).allowsHitTesting(false).accessibilityHidden(true) }
                    .frame(height: mapHeight).clipShape(.rect(cornerRadius: 14)).listRowInsets(EdgeInsets())
                Button("C'est ici") { save() }.disabled(busy || !chosen)
            } footer: { Text("Déplace la carte pour mettre la maison au centre. Le cercle fait 100 m : en sortir compte comme un départ.") }
        }
        .formStyle(.grouped).navigationTitle("Ta maison").inlineTitle().disabled(busy)
        .onAppear {
            guard let la = home.config["latitude"].double, let lo = home.config["longitude"].double, abs(la) > 0.001 else { return }
            show(.init(latitude: la, longitude: lo), home.isPlaced ? 700 : 20_000); chosen = home.isPlaced
        }
    }

    private func show(_ c: CLLocationCoordinate2D, _ meters: Double = 600) { spot.center = c; chosen = true; camera = .region(.init(center: c, latitudinalMeters: meters, longitudinalMeters: meters)) }
    private func run(_ w: @escaping () async throws -> Void) { error = nil; busy = true; Task { defer { busy = false }; do { try await w() } catch { self.error = error.localizedDescription } } }
    private func search() {
        run {
            let r = MKLocalSearch.Request(); r.naturalLanguageQuery = address; r.resultTypes = .address
            guard let m = try? await MKLocalSearch(request: r).start().mapItems.first else { throw HAError.server("Adresse introuvable. Ajoute la ville.") }
            show(m.placemark.coordinate)
        }
    }
    private func locate() { run { show(try await Locator().once()) } }
    private func save() {
        guard let c = spot.center else { return }
        run { if home.needsBasics { try await home.applyBasics() }; try await home.place(latitude: c.latitude, longitude: c.longitude, radius: radius); home.say("Maison placée"); dismiss() }
    }
}

/// Ce que montre la carte. Seul le cercle suit l'échelle ; le centre ne sert qu'à l'enregistrement.
@MainActor @Observable private final class Spot {
    @ObservationIgnored var center: CLLocationCoordinate2D?
    /// Points à l'écran par mètre.
    var scale = 0.0
}

private struct HomeCircle: View {
    let spot: Spot
    let radius: Double
    var body: some View {
        let d = min(radius * 2 * spot.scale, 2000)
        Circle().fill(.tint.opacity(0.18)).stroke(.tint, lineWidth: 2).frame(width: d, height: d).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Une seule position précise, demandée par la personne.
@MainActor private final class Locator: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let m = CLLocationManager()
    private var done: CheckedContinuation<CLLocationCoordinate2D, Error>?
    func once() async throws -> CLLocationCoordinate2D {
        m.delegate = self; m.desiredAccuracy = kCLLocationAccuracyHundredMeters
        // Sans réponse de macOS ou de la personne, l'écran ne reste pas bloqué.
        let limit = Task { try await Task.sleep(for: .seconds(45)); finish(.failure(HAError.server("Position introuvable. Cherche plutôt ton adresse."))) }
        defer { limit.cancel() }
        return try await withCheckedThrowingContinuation { done = $0; if m.authorizationStatus == .notDetermined { m.requestWhenInUseAuthorization() } else { go() } }
    }
    private func go() {
        if [.denied, .restricted].contains(m.authorizationStatus) { finish(.failure(HAError.server("HestiaVestia n'a pas accès à ta position. Cherche plutôt ton adresse."))) } else if m.authorizationStatus != .notDetermined { m.requestLocation() }
    }
    private func finish(_ r: Result<CLLocationCoordinate2D, Error>) { done?.resume(with: r); done = nil }
    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) { if done != nil { go() } }
    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) { if let c = l.last?.coordinate { finish(.success(c)) } }
    func locationManager(_ m: CLLocationManager, didFailWithError e: Error) { finish(.failure(HAError.server("Position introuvable. Cherche plutôt ton adresse."))) }
}

/// Accès de l'extérieur avec Tailscale : HestiaVestia l'installe sur le serveur, la personne se connecte à son compte.
struct RemoteView: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    private enum Phase: Equatable { case start, working(String), login(URL), connected(URL) }
    @State private var phase = Phase.start
    @State private var error: String?
    @State private var reach: Bool?

    var body: some View {
        Form {
            Section {
                Text("Tailscale (gratuit) crée un tunnel privé entre tes appareils et ton serveur. Rien n'est ouvert sur Internet, et ta box ne change pas.").font(.subheadline)
            }
            Section("1. Sur le serveur") {
                switch phase {
                case .start: Button("Installer Tailscale sur le serveur", action: install).disabled(!home.isAdmin || home.isDemo || !home.hasSupervisor)
                    if home.isDemo { Text("Disponible avec ta vraie maison.").font(.footnote).foregroundStyle(.secondary) } else if !home.hasSupervisor { Text("Ton installation de Home Assistant ne permet pas de l'ajouter d'ici. Installe Tailscale sur la machine qui l'héberge, puis entre son adresse dans les réglages.").font(.footnote).foregroundStyle(.secondary) }
                case .working(let t): HStack(spacing: 12) { ProgressView().controlSize(.small); Text(t) }
                case .login(let u): Text("Connecte le serveur à ton compte Tailscale (ou crée-le)."); Button("Ouvrir la page de connexion") { openURL(u) }.buttonStyle(.borderedProminent); HStack(spacing: 12) { ProgressView().controlSize(.small); Text("En attente de ta connexion…").foregroundStyle(.secondary) }; Button("Demander un nouveau lien", action: install).font(.footnote)
                case .connected(let u): Label("Connecté", systemImage: "checkmark.circle.fill").foregroundStyle(.green); LabeledContent("Adresse", value: u.absoluteString)
                }
                if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            }
            #if os(macOS)
            Section("2. Sur ce Mac") { TailscaleMacRows() }
            #endif
            if case .connected(let u) = phase {
                Section {
                    #if os(macOS)
                    Text("Installe Tailscale sur ton iPhone et ton iPad avec le même compte, puis laisse-le actif.").font(.subheadline)
                    #endif
                    Link("Télécharger Tailscale", destination: URL(string: "https://tailscale.com/download")!)
                    #if !os(macOS)
                    Text("Connecte-le avec le même compte, puis laisse-le actif.").font(.subheadline)
                    #endif
                    Button("Vérifier la connexion") { test(u) }
                    if let reach { Label(reach ? "La maison répond de l'extérieur" : "Pas de réponse. Vérifie que Tailscale est actif sur cet appareil.", systemImage: reach ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(reach ? .green : .orange) }
                } header: { Text(Self.others) } footer: { Text("Un iPhone n'accepte qu'un VPN à la fois : Tailscale remplace ProtonVPN ou un autre tant qu'il est actif.") }
                Section { Link("Ouvrir mes machines Tailscale", destination: URL(string: "https://login.tailscale.com/admin/machines")!) } header: { Text(Self.last) } footer: { Text("Dans le menu « … » de « homeassistant », choisis « Disable key expiry ». Sinon Tailscale redemande une connexion au bout de 180 jours.") }
            }
        }
        .formStyle(.grouped).navigationTitle("Accès de l'extérieur").inlineTitle()
        .task {
            if let u = session.credentials?.remoteURL { phase = .connected(u) } else if home.hasSupervisor, let s = try? await home.tailscaleState() { show(s) }
        }
        .task(id: waiting) {
            while waiting, !Task.isCancelled { try? await Task.sleep(for: .seconds(3)); if let s = try? await home.tailscaleState(), !Task.isCancelled { show(s) } }
        }
    }

    #if os(macOS)
    private static let others = "3. Sur tes autres appareils", last = "4. Pour ne plus y revenir"
    #else
    private static let others = "2. Sur cet appareil et tes autres appareils", last = "3. Pour ne plus y revenir"
    #endif

    private var waiting: Bool { switch phase { case .login, .working: error == nil; default: false } }
    private func show(_ s: Home.Remote) {
        switch s {
        case .starting: break
        case .login(let u): if phase != .login(u) { phase = .login(u) }
        case .connected(let ip):
            guard var c = session.credentials.flatMap({ URLComponents(url: $0.localURL, resolvingAgainstBaseURL: false) }) else { return }
            c.scheme = "http"; c.host = ip
            guard let u = c.url else { return }
            phase = .connected(u)
            // Partagée par le compte Home Assistant : l'iPhone la reçoit tout seul.
            home.prefs.remoteURL = u
        }
    }
    private func install() {
        error = nil; phase = .working("Installation… une à deux minutes")
        Task { do { try await home.installTailscale() } catch { self.error = error.localizedDescription; phase = .start } }
    }
    private func test(_ u: URL) { reach = nil; Task { if case .ready? = try? await HALogin(base: u).probe() { reach = true } else { reach = false } } }
}

struct AppUpdateSection: View {
    var body: some View {
        #if os(macOS)
        Section("HestiaVestia") { AutoUpdateToggle(); Button(SelfUpdate.menuTitle) { SelfUpdate.checkNow() } }
        #else
        let v = AppVersion.shared
        Section {
            if let n = v.newer {
                Label("HestiaVestia \(n) est disponible", systemImage: "arrow.down.circle.fill").foregroundStyle(.tint)
                Link("Télécharger", destination: AppVersion.page)
            } else { LabeledContent("Version \(AppVersion.current)", value: v.failed ? "Vérification impossible" : v.latest == nil ? "" : "À jour") }
            Button("Vérifier") { Task { await v.check(force: true) } }
        } header: { Text("HestiaVestia") } footer: { Text("Avec MacWiFiSigner en mode projet et l'option « git pull », ton Mac installe seul les nouvelles versions.") }
        #endif
    }
}

#if os(macOS)
private struct AutoUpdateToggle: View {
    @AppStorage(SelfUpdate.automaticKey) private var on = true
    var body: some View { Toggle(SelfUpdate.automaticTitle, isOn: $on) }
}
#endif
