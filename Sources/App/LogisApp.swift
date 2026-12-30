import SwiftUI

enum Tab: String, Hashable { case home, plan, scenarios, energy, air }
enum Route: Hashable { case device(String), sensor(String) }
enum Sheet: Identifiable {
    case settings, addDevice, rooms, scenario(Scenario, new: Bool), templates
    var id: String {
        switch self {
        case .settings: "settings"
        case .addDevice: "add"
        case .rooms: "rooms"
        case .templates: "templates"
        case .scenario(let s, _): s.id
        }
    }
}

@MainActor @Observable
final class Nav {
    var tab = Tab.home
    var paths: [Tab: [Route]] = [:]
    var sheet: Sheet?

    func open(_ d: Device) { go(.device(d.id)) }
    func go(_ r: Route) { paths[tab, default: []].append(r) }
    /// Sans brouillon : on propose d'abord des modèles.
    func newScenario(_ s: Scenario?) { sheet = s.map { .scenario($0, new: true) } ?? .templates }
}

/// La maison connectée, ou aucune.
@MainActor @Observable
final class Session {
    static let shared = Session()
    private(set) var home: Home?
    private(set) var credentials: Credentials?

    private init() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-demo") || UserDefaults.standard.bool(forKey: "demo") { enter(DemoBackend()) }
        else if NSClassFromString("XCTestCase") != nil { return }
        #if DEBUG
        // Essais sur simulateur : `-server http://127.0.0.1:18123` se connecte au serveur de test.
        if home == nil, let s = UserDefaults.standard.string(forKey: "server"), let u = URL(string: s), Vault.load(Credentials.self, "session") == nil {
            Task { if case .done(let c)? = try? await HALogin(base: u).start(user: "test", password: "test-logis") { signIn(c) } }
            return
        }
        #endif
        if home == nil, let c = Vault.load(Credentials.self, "session") { credentials = c; enter(HAClient(c)) }
    }

    private func enter(_ b: any HABackend) {
        let h = Home(b)
        home = h
        Task { await h.start() }
    }

    func signIn(_ c: Credentials) {
        Vault.save(c, "session")
        UserDefaults.standard.set(false, forKey: "demo")
        leave()
        credentials = c
        enter(HAClient(c))
    }

    func setURLs(local: URL, remote: URL?) {
        guard var c = credentials else { return }
        c.localURL = local
        c.remoteURL = remote
        if c != credentials { signIn(c) }
    }

    func demo() { UserDefaults.standard.set(true, forKey: "demo"); enter(DemoBackend()) }

    private func leave() {
        guard let h = home else { return }
        Task { await h.backend.stop() }
        home = nil
    }

    func signOut() {
        if home?.isDemo == true { UserDefaults.standard.set(false, forKey: "demo") } else {
            if let c = credentials { Task { for u in c.urls { await HALogin.revoke(c, base: u) } } }
            Vault.save(Credentials?.none, "session")
            EnergyStore.erase()
            Presence.shared.disable()
            credentials = nil
        }
        leave()
    }
}

@main
struct LogisApp: App {
    @State private var session = Session.shared
    @Environment(\.scenePhase) private var phase

    init() { Presence.shared.launch() }

    var body: some Scene {
        WindowGroup {
            Group {
                if let h = session.home { RootView().environment(h).id(ObjectIdentifier(h)) } else { WelcomeView() }
            }
            .environment(session)
            .environment(\.locale, Labels.fr)
            #if os(macOS)
            .frame(minWidth: 720, minHeight: 520)
            #endif
        }
        .onChange(of: phase) { _, p in
            guard p == .active, let h = session.home else { return }
            Task { await h.backend.wake(); await h.energy.refresh(h) }
        }
        #if os(macOS)
        .defaultSize(width: 1120, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {}
            SidebarCommands()
        }
        #endif

        #if os(macOS)
        Settings {
            if let h = session.home { SettingsView().environment(h).environment(session).environment(\.locale, Labels.fr).frame(width: 540, height: 620) }
        }
        MenuBarExtra("Logis", systemImage: "house.fill") {
            if let h = session.home { MenuBarPanel().environment(h).environment(\.locale, Labels.fr) } else { Text("Ouvre Logis pour te connecter.").padding() }
        }
        .menuBarExtraStyle(.window)
        #endif
    }
}

struct RootView: View {
    @Environment(Home.self) private var home
    @State private var nav = Nav()
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        @Bindable var nav = nav
        TabView(selection: $nav.tab) {
            SwiftUI.Tab("Maison", systemImage: "house.fill", value: Tab.home) { stack(.home) { HomeView() } }
            SwiftUI.Tab("Plan", systemImage: "map.fill", value: Tab.plan) { stack(.plan) { PlanView() } }
            SwiftUI.Tab("Scénarios", systemImage: "wand.and.stars", value: Tab.scenarios) { stack(.scenarios) { ScenariosView() } }
            SwiftUI.Tab("Énergie", systemImage: "bolt.fill", value: Tab.energy) { stack(.energy) { EnergyView() } }
            SwiftUI.Tab("Air", systemImage: "aqi.medium", value: Tab.air) { stack(.air) { AirView() } }
        }
        .tabViewStyle(.sidebarAdaptable)
        .overlay {
            if !home.loaded && !home.isDemo { LoadingView() }
        }
        .overlay(alignment: .top) {
            if let t = home.toast {
                Banner(toast: t).padding(.top, 8).id(t.id)
                    .onTapGesture { home.toast = nil }
                    .task { AccessibilityNotification.Announcement(t.text).post(); try? await Task.sleep(for: .seconds(t.isError ? 5 : 2.5)); if home.toast?.id == t.id { home.toast = nil } }
            }
        }
        .animation(still ? nil : .snappy, value: home.toast)
        .sheet(item: $nav.sheet) { s in
            Group {
                switch s {
                case .settings: NavigationStack { SettingsView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { nav.sheet = nil } } } }
                case .addDevice: AddDeviceView()
                case .rooms: RoomsView()
                case .templates: TemplatesView()
                case .scenario(let sc, let new): ScenarioEditor(scenario: sc, isNew: new)
                }
            }
            .environment(nav)
        }
        .environment(nav)
        .toggleStyle(.switch)
        #if DEBUG
        .task { await openForScreenshots() }
        #endif
    }

    #if DEBUG
    /// Captures d'écran : `-tab plan -device d_lamp1 -sheet scenario`.
    private func openForScreenshots() async {
        let d = UserDefaults.standard
        while !home.loaded { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .milliseconds(500))
        if let t = d.string(forKey: "tab").flatMap(Tab.init) { nav.tab = t }
        if let id = d.string(forKey: "device"), let v = home.device(id) { nav.open(v) }
        if d.bool(forKey: "presence"), !Presence.shared.isEnabled { home.perform { try await Presence.shared.enable(home) } }
        switch d.string(forKey: "sheet") {
        case "settings": nav.sheet = .settings
        case "add": nav.sheet = .addDevice
        case "rooms": nav.sheet = .rooms
        case "templates": nav.sheet = .templates
        case "scenario": nav.sheet = home.scenarios.last.map { .scenario($0, new: false) }
        default: break
        }
    }
    #endif

    private func stack<V: View>(_ t: Tab, @ViewBuilder _ root: () -> V) -> some View {
        NavigationStack(path: Binding(get: { nav.paths[t] ?? [] }, set: { nav.paths[t] = $0 })) {
            root().navigationDestination(for: Route.self) { r in
                switch r {
                case .device(let id): DeviceView(id: id)
                case .sensor(let id): SensorView(id: id)
                }
            }
        }
    }
}

private struct LoadingView: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    var body: some View {
        VStack(spacing: 18) {
            if case .offline(let e) = home.status {
                Image(systemName: "wifi.exclamationmark").font(.system(size: 44)).foregroundStyle(.red)
                Text("Maison injoignable").font(.title2.weight(.semibold))
                Text(e.localizedDescription).multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("Réessayer") { Task { await home.backend.wake() } }.buttonStyle(.borderedProminent)
                Button("Changer de serveur") { session.signOut() }
            } else {
                ProgressView().controlSize(.large)
                Text("Connexion à la maison…").foregroundStyle(.secondary)
            }
        }
        .padding(30).frame(maxWidth: 420).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.canvas)
    }
}

#if os(macOS)
private struct MenuBarPanel: View {
    @Environment(Home.self) private var home
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if case .offline = home.status { Label("Hors ligne", systemImage: "wifi.slash").foregroundStyle(.red).font(.subheadline) }
            let fav = home.prefs.favorites.compactMap { home.device($0) }.filter { $0.primary.canToggle }
            ForEach(fav.isEmpty ? Array(home.controllable.prefix(6)) : fav) { d in
                Toggle(isOn: Binding(get: { d.primary.isOn }, set: { home.set(d.primary, on: $0) })) {
                    Label(d.name, systemImage: d.kind.symbol).frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small).disabled(!d.isAvailable).frame(height: 30)
            }
            if !home.ambiances.isEmpty {
                Divider().padding(.vertical, 4)
                ForEach(home.ambiances) { s in
                    Button { home.call(s, "turn_on") } label: { Label(s.friendlyName, systemImage: Ambiance.symbol(s["icon"].string)).frame(maxWidth: .infinity, minHeight: 26, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain)
                }
            }
            Divider().padding(.vertical, 4)
            HStack {
                Button("Ouvrir Logis") {
                    if let w = NSApp.windows.first(where: { $0.canBecomeMain }) { w.makeKeyAndOrderFront(nil) }
                    NSApp.activate()
                }
                Spacer()
                Button("Quitter") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(14).frame(width: 280)
    }
}
#endif
