import SwiftUI
import UserNotifications
#if os(iOS)
import BackgroundTasks
#endif

/// Notifications locales : elles partent de l'appareil lui-même, sans serveur d'Apple ni compte payant.
/// Sur Mac, HestiaVestia reste ouverte : elles arrivent tout de suite. Sur iPhone, iOS réveille l'app quand il le décide.
@MainActor @Observable
final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Alerts()
    nonisolated static let task = "io.github.tmzvqs.logis.alertes"
    private(set) var enabled = UserDefaults.standard.bool(forKey: "alerts")
    private(set) var denied = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    /// Ce qui a déjà été signalé, pour ne prévenir qu'une fois tant que le problème dure.
    @ObservationIgnored private var told: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "alerts.told") ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: "alerts.told") }
    }
    @ObservationIgnored private var offlineSince: Date?

    /// Hors d'une vraie app (tests), le centre de notifications n'existe pas.
    private static var center: UNUserNotificationCenter? { NSClassFromString("XCTestCase") == nil ? .current() : nil }

    func set(_ on: Bool) async {
        if on {
            let ok = (try? await Self.center?.requestAuthorization(options: [.alert, .sound])) ?? false
            denied = !ok
            guard ok else { enabled = false; return }
            // Les problèmes déjà connus sont à l'écran : seuls les nouveaux font une notification.
            if let h = Session.shared.home, h.loaded { told = Set(Self.problems(h).map(\.id)) }
        }
        enabled = on
        UserDefaults.standard.set(on, forKey: "alerts")
        if on { schedule() }
    }

    /// Ce qui mérite de déranger. Le reste attend dans l'app.
    static func problems(_ home: Home) -> [Insight] {
        home.insights.filter { i in
            if case .open(.updates) = i.action { return false }
            return i.level >= .warning && !["away", "logis"].contains(i.id)
        }
    }

    func follow(_ home: Home) {
        loop?.cancel()
        Self.center?.delegate = self
        guard !home.isDemo else { return }
        loop = Task { [weak self, weak home] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, let home, !Task.isCancelled else { return }
                await self.check(home)
            }
        }
    }

    func check(_ home: Home) async {
        guard enabled, home.loaded else { return }
        switch home.status {
        case .online:
            offlineSince = nil
            var t = told
            if t.remove("server") != nil { await post("server", "La maison répond de nouveau", "Le serveur est revenu.") }
            let now = Self.problems(home)
            for p in now where !t.contains(p.id) { await post(p.id, p.title, p.detail) }
            told = t.intersection(now.map(\.id)).union(now.map(\.id))
        #if os(macOS)
        case .offline:
            // Un redémarrage ou une mise à jour dure moins de dix minutes. Ailleurs que sur le Mac du serveur, on est peut-être juste sorti.
            offlineSince = offlineSince ?? Date()
            if MacServer.shared.hosted, !told.contains("server"), Date().timeIntervalSince(offlineSince!) > 600 {
                await post("server", "La maison ne répond plus", "Le serveur est arrêté ou coupé du réseau. Tes scénarios ne tournent pas.")
                told.insert("server")
            }
        #endif
        default: break
        }
    }

    private func post(_ id: String, _ title: String, _ body: String) async {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        try? await Self.center?.add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound, .list] }

    #if os(iOS)
    /// À faire avant la fin du lancement de l'app.
    nonisolated static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: task, using: .main) { t in
            let work = Task { @MainActor in
                shared.schedule()
                await shared.wake()
                t.setTaskCompleted(success: true)
            }
            t.expirationHandler = { work.cancel(); t.setTaskCompleted(success: false) }
        }
    }
    func schedule() {
        guard enabled else { return }
        let r = BGAppRefreshTaskRequest(identifier: Self.task)
        r.earliestBeginDate = Date().addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }
    /// iOS laisse une trentaine de secondes : juste de quoi se reconnecter et regarder.
    private func wake() async {
        guard enabled, let h = Session.shared.home, !h.isDemo else { return }
        await h.backend.wake()
        for _ in 0..<40 where !(h.loaded && h.status.isOnline) { try? await Task.sleep(for: .milliseconds(500)) }
        await check(h)
    }
    #else
    func schedule() {}
    #endif
}

struct AlertsSection: View {
    @Environment(\.openURL) private var openURL
    var body: some View {
        let a = Alerts.shared
        Section {
            Toggle("Me prévenir en cas de problème", isOn: Binding(get: { a.enabled }, set: { on in Task { await a.set(on) } }))
            if a.denied {
                Button("Autoriser les notifications dans les réglages") {
                    #if os(iOS)
                    if let u = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(u) }
                    #else
                    if let u = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { openURL(u) }
                    #endif
                }
            }
        } header: { Text("Alertes") } footer: {
            #if os(iOS)
            Text("Robot bloqué, pièce à remplacer, air pollué, batterie faible. L'iPhone vérifie de temps en temps, quand iOS le permet : une alerte peut arriver avec du retard. Pour être prévenu tout de suite, active-les aussi sur le Mac.")
            #else
            Text("Robot bloqué, pièce à remplacer, air pollué, batterie faible, serveur arrêté. HestiaVestia doit rester ouverte, même sans fenêtre.")
            #endif
        }
    }
}
