import SwiftUI

enum Tab: Hashable {
    case home, plan, scenarios, energy, air, room(String)
    init?(name: String) {
        switch name { case "home": self = .home; case "plan": self = .plan; case "scenarios": self = .scenarios; case "energy": self = .energy; case "air": self = .air
        default: if name.hasPrefix("room.") { self = .room(String(name.dropFirst(5))) } else { return nil } }
    }
}
enum Route: Hashable { case device(String), sensor(String) }
enum Sheet: Identifiable {
    case settings, addDevice, robotMap, rooms, setup, updates, care, backups, people, scenario(Scenario, new: Bool), templates, editMap, remote
    var id: String {
        switch self {
        case .settings: "settings"
        case .addDevice: "add"
        case .robotMap: "robot"
        case .rooms: "rooms"
        case .setup: "setup"
        case .updates: "updates"
        case .care: "care"
        case .backups: "backups"
        case .people: "people"
        case .templates: "templates"
        case .editMap: "carte"
        case .remote: "remote"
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

    /// Première connexion : l'assistant propose les étapes qui restent.
    var showSetup = false
    private(set) var isNewServer = false
    func welcome(_ c: Credentials, new: Bool) {
        showSetup = true; isNewServer = new
        UserDefaults.standard.set(true, forKey: "setup.pending")
        signIn(c)
    }

    /// Retient l'identité du serveur, puis le retrouve sur le Wi-Fi si son adresse a changé.
    func follow(_ h: Home) async {
        guard !h.isDemo, let c = credentials else { return }
        switch h.status {
        case .online(let remote, _):
            guard !remote, c.serverID == nil else { return }
            if let id = await Discovery.scan().first(where: { $0.url.host() == c.localURL.host() })?.server { update { $0.serverID = id } }
        case .offline(let e) where e != .sessionExpired:
            guard let id = c.serverID else { return }
            if let f = await Discovery.scan().first(where: { $0.server == id && $0.url.host() != c.localURL.host() }), let real = try? await HALogin.find(f.url.absoluteString), case .ready(let u) = real, !Task.isCancelled { setURLs(local: u, remote: credentials?.remoteURL) }
        default: break
        }
    }

    private func update(_ change: (inout Credentials) -> Void) {
        guard var c = credentials else { return }
        change(&c); credentials = c
        Vault.save(c, "session")
    }

    func adopt(remote: URL) {
        guard credentials?.remoteURL != remote, let h = home else { return }
        update { $0.remoteURL = remote }
        if let c = credentials, let b = h.backend as? HAClient { Task { await b.adopt(c) } }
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
            if let c = credentials { Task { if c.longLivedToken != nil { await Pairing.forget(c) } else { for u in c.urls { await HALogin.revoke(c, base: u) } } } }
            Vault.save(Credentials?.none, "session")
            Vault.save(WidgetPlan?.none, "widget")
            EnergyStore.erase()
            Presence.shared.disable()
            credentials = nil
        }
        leave()
    }
}

@main
struct HestiaVestiaApp: App {
    @State private var session = Session.shared
    @Environment(\.scenePhase) private var phase

    #if os(macOS)
    @NSApplicationDelegateAdaptor(MacDelegate.self) private var mac
    #endif

    init() {
        Presence.shared.launch()
        #if os(iOS)
        Alerts.register()
        #endif
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            Group {
                if let h = session.home { RootView().environment(h).id(ObjectIdentifier(h)) } else { WelcomeView() }
            }
            .environment(session)
            .environment(\.locale, Labels.fr)
            #if os(macOS)
            .frame(minWidth: 760, minHeight: 540)
            #endif
        }
        .onChange(of: phase) { _, p in
            if p == .background { Alerts.shared.schedule() }
            #if os(iOS)
            if p == .background, let h = session.home { WidgetPlan.publish(h); h.pause() }
            #endif
            guard p == .active, let h = session.home else { return }
            Task { await h.resume(); await h.energy.refresh(h) }
        }
        #if os(macOS)
        .defaultSize(width: 1120, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {}
            SidebarCommands()
            CommandGroup(after: .appInfo) { Button(SelfUpdate.menuTitle) { SelfUpdate.checkNow() } }
        }
        #endif

        #if os(macOS)
        Settings {
            if let h = session.home { NavigationStack { SettingsView() }.environment(h).environment(session).environment(\.locale, Labels.fr).frame(width: 560, height: 680) }
        }
        MenuBarExtra("HestiaVestia", systemImage: "house.fill") {
            if let h = session.home { MenuBarPanel().environment(h).environment(\.locale, Labels.fr) } else { SignedOutPanel() }
        }
        .menuBarExtraStyle(.window)
        #endif
    }
}

struct RootView: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    @State private var nav = Nav()
    @Environment(\.accessibilityReduceMotion) private var still
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var width
    #else
    private let width: UserInterfaceSizeClass? = .regular
    #endif

    var body: some View {
        @Bindable var nav = nav
        TabView(selection: $nav.tab) {
            SwiftUI.Tab("Maison", systemImage: "house.fill", value: Tab.home) { stack(.home) { HomeView() } }
            SwiftUI.Tab("Plan", systemImage: "map.fill", value: Tab.plan) { stack(.plan) { PlanView() } }
            SwiftUI.Tab("Scénarios", systemImage: "wand.and.stars", value: Tab.scenarios) { stack(.scenarios) { ScenariosView() } }
            SwiftUI.Tab("Énergie", systemImage: "bolt.fill", value: Tab.energy) { stack(.energy) { EnergyView() } }
            SwiftUI.Tab("Air", systemImage: "aqi.medium", value: Tab.air) { stack(.air) { AirView() } }
            // Dans la barre latérale du Mac et de l'iPad ; sur iPhone, les pièces sont déjà à l'accueil.
            if width != .compact {
                TabSection("Pièces") {
                    ForEach(home.areas.filter { !home.devices(in: $0.id).isEmpty }) { a in
                        SwiftUI.Tab(a.name, systemImage: RoomSymbol.of(a.name), value: Tab.room(a.id)) { stack(.room(a.id)) { RoomView(id: a.id) } }
                    }
                }
                .defaultVisibility(.hidden, for: .tabBar)
            }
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
        // Fenêtre rétrécie ou pièce supprimée : l'onglet ouvert n'existe plus.
        .onChange(of: width) { _, w in if w == .compact, case .room = nav.tab { nav.tab = .home } }
        .onChange(of: home.areas) { if case .room(let id) = nav.tab, home.area(id) == nil { nav.tab = .home } }
        .sheet(item: $nav.sheet) { s in
            Group {
                switch s {
                case .settings: NavigationStack { SettingsView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { nav.sheet = nil } } } }
                case .setup: SetupView()
                case .updates: NavigationStack { UpdatesView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { nav.sheet = nil } } } }.sheetSize()
                case .care: CareView()
                case .backups: NavigationStack { BackupsView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { nav.sheet = nil } } } }.sheetSize()
                case .people: NavigationStack { PeopleView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { nav.sheet = nil } } } }.sheetSize()
                case .addDevice: AddDeviceView()
                case .robotMap: AddDeviceView(robot: true)
                case .rooms: RoomsView()
                case .templates: TemplatesView()
                case .editMap: if let v = home.vacuum { MapEditor(device: v) }
                case .remote: if let v = home.vacuum { RobotRemote(device: v) }
                case .scenario(let sc, let new): ScenarioEditor(scenario: sc, isNew: new)
                }
            }
            .environment(nav)
        }
        .environment(nav)
        .toggleStyle(.switch)
        .task(id: home.status) { await session.follow(home) }
        .onChange(of: home.prefs.remoteURL) { _, u in if let u, !home.isDemo { session.adopt(remote: u) } }
        .task(id: home.loaded) {
            guard home.loaded, !home.isDemo else { return }
            Alerts.shared.follow(home)
            #if os(iOS)
            WidgetPlan.publish(home)
            #endif
            #if os(macOS)
            BackupCopies.shared.follow(home)
            #endif
            await AppVersion.shared.check()
            if home.needsBasics, session.isNewServer { do { try await home.applyBasics() } catch { home.show(error) } }
            if session.showSetup { session.showSetup = false; nav.sheet = .setup }
        }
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
        if let t = d.string(forKey: "tab").flatMap(Tab.init(name:)) { nav.tab = t }
        if let id = d.string(forKey: "device"), let v = home.device(id) { nav.open(v) }
        if d.bool(forKey: "presence"), !Presence.shared.isEnabled { home.perform { try await Presence.shared.enable(home) } }
        switch d.string(forKey: "sheet") {
        case "settings": nav.sheet = .settings
        case "add": nav.sheet = .addDevice
        case "robot": nav.sheet = .robotMap
        case "rooms": nav.sheet = .rooms
        case "setup": nav.sheet = .setup
        case "updates": nav.sheet = .updates
        case "care": nav.sheet = .care
        case "backups": nav.sheet = .backups
        case "people": nav.sheet = .people
        case "templates": nav.sheet = .templates
        case "map": nav.sheet = .editMap
        case "remote": nav.sheet = .remote
        case "scenario": nav.sheet = home.scenarios.last.map { .scenario($0, new: false) }
        default: break
        }
        #if os(macOS)
        // Écran verrouillé : la fenêtre se dessine elle-même dans un fichier (`-photo chemin.png`).
        guard let path = d.string(forKey: "photo") else { return }
        try? await Task.sleep(for: .seconds(3))
        guard let w = NSApp.windows.filter({ $0.isVisible && $0.canBecomeMain }).max(by: { $0.frame.width < $1.frame.width }) else { return }
        for (i, x) in ([w] + w.sheets).enumerated() {
            guard let v = x.contentView?.superview, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: URL(filePath: i == 0 ? path : path + ".feuille.png"))
        }
        #endif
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
                if e == .sessionExpired { Button("Se reconnecter") { session.signOut() }.buttonStyle(.borderedProminent) } else {
                    Button("Réessayer") { Task { await home.resume() } }.buttonStyle(.borderedProminent)
                    Button("Changer de serveur") { session.signOut() }
                }
            } else {
                ProgressView().controlSize(.large)
                Text("Connexion à la maison…").foregroundStyle(.secondary)
            }
        }
        .padding(30).frame(maxWidth: 420).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.canvas)
    }
}

#if os(macOS)
@MainActor final class MacDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        if NSClassFromString("XCTestCase") != nil { return }
        if OldName.rename() { return }
        // Lancée avec la session : elle s'occupe du serveur sans ouvrir de fenêtre.
        let e = NSAppleEventManager.shared().currentAppleEvent
        if e?.eventID == kAEOpenApplication, e?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem { NSApp.hide(nil) }
        SelfUpdate.start(repo: "TmzVQS/HestiaVestia")
        ServerKeeper.shared.begin()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
}

private struct SignedOutPanel: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ouvre HestiaVestia pour te connecter.")
            HStack { Button("Ouvrir HestiaVestia") { openWindow(id: "main"); NSApp.activate() }; Spacer(); Button("Quitter") { NSApp.terminate(nil) } }.buttonStyle(.borderless)
        }.padding(14).frame(width: 280)
    }
}

private struct MenuBarPanel: View {
    @Environment(Home.self) private var home
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if case .offline = home.status { Label("Hors ligne", systemImage: "wifi.slash").foregroundStyle(.red).font(.subheadline) }
            let fav = home.favorites.filter { $0.primary.canToggle }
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
                Button("Ouvrir HestiaVestia") {
                    if let w = NSApp.windows.first(where: { $0.canBecomeMain && $0.identifier?.rawValue.hasPrefix("main") == true }) { w.makeKeyAndOrderFront(nil) } else { openWindow(id: "main") }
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
