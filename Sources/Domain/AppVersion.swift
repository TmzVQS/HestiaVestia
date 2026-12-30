import Foundation

/// Sur iPhone et iPad, une app ne peut pas s'installer seule : HestiaVestia signale seulement qu'une version existe.
@MainActor @Observable
final class AppVersion {
    static let shared = AppVersion()
    static let page = URL(string: "https://github.com/TmzVQS/HestiaVestia/releases/latest")!
    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    private(set) var latest: String? { didSet { UserDefaults.standard.set(latest, forKey: "app.latest") } }
    private(set) var failed = false

    private init() { latest = UserDefaults.standard.string(forKey: "app.latest") }

    var newer: String? {
        #if os(iOS)
        latest.flatMap { Self.isNewer($0, than: Self.current) ? $0 : nil }
        #else
        nil // Le Mac a sa propre mise à jour.
        #endif
    }

    /// Une fois par jour. GitHub ne reçoit que la demande, sans rien sur la maison.
    func check(force: Bool = false) async {
        #if os(iOS)
        let d = UserDefaults.standard
        if !force, Date().timeIntervalSince1970 - d.double(forKey: "app.checked") < 20 * 3600 { return }
        let r = try? await HALogin.perform(URLRequest(url: URL(string: "https://api.github.com/repos/TmzVQS/HestiaVestia/releases/latest")!))
        failed = r?.0["tag_name"].string == nil
        guard let t = r?.0["tag_name"].string else { return }
        d.set(Date().timeIntervalSince1970, forKey: "app.checked")
        latest = t.hasPrefix("v") ? String(t.dropFirst()) : t
        #endif
    }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }
}
