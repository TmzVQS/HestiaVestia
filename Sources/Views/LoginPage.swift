import SwiftUI
import WebKit

/// Page de connexion d'une marque (Xiaomi…), ouverte dans HestiaVestia pour rattraper son retour vers Home Assistant.
struct LoginPage: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let server: URL
    let done: () -> Void
    @State private var host = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // L'adresse reste visible : on sait à qui on donne son mot de passe.
                Label(host.isEmpty ? url.host() ?? "" : host, systemImage: "lock.fill").font(.footnote).foregroundStyle(.secondary).padding(8)
                if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.red).padding(8) }
                WebPage(url: url, server: server, host: $host) { ok in
                    if ok { done(); dismiss() } else { error = "Home Assistant n'a pas reçu la réponse. Ferme cette page, puis recommence." }
                }
            }
            .navigationTitle("Connexion").inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }
        .sheetSize(560, 720)
    }

    /// Certaines extensions renvoient toujours vers « homeassistant.local:8123 », même quand le serveur est ailleurs.
    nonisolated static func comeback(_ u: URL, server: URL) -> URL? {
        guard u.path().hasPrefix("/api/webhook/") || u.path().hasPrefix("/auth/external/callback"), u.host() == "homeassistant.local" || u.host() == server.host(),
              var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return nil }
        c.scheme = server.scheme; c.host = server.host(); c.port = server.port
        return c.url
    }
}

@MainActor final class LoginGuide: NSObject, WKNavigationDelegate, WKUIDelegate {
    let server: URL
    var moved: (String) -> Void = { _ in }
    var finish: (Bool) -> Void
    private var caught = false
    init(server: URL, finish: @escaping (Bool) -> Void) { self.server = server; self.finish = finish }

    func open(_ u: URL) -> WKWebView {
        let c = WKWebViewConfiguration()
        // Rien ne reste sur l'appareil après la connexion.
        c.websiteDataStore = .nonPersistent()
        let v = WKWebView(frame: .zero, configuration: c)
        v.navigationDelegate = self; v.uiDelegate = self
        v.load(URLRequest(url: u))
        return v
    }
    func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard a.targetFrame?.isMainFrame != false, let u = a.request.url, let to = LoginPage.comeback(u, server: server) else { return .allow }
        guard !caught else { return .cancel }
        caught = true
        Task {
            let r = try? await HALogin.session.data(from: to).1 as? HTTPURLResponse
            let ok = r?.statusCode == 200
            caught = ok; finish(ok)
        }
        return .cancel
    }
    func webView(_ v: WKWebView, didCommit n: WKNavigation!) { moved(v.url?.host() ?? "") }
    /// Les liens prévus pour une nouvelle fenêtre restent dans celle-ci.
    func webView(_ v: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { v.load(a.request); return nil }
}

private struct WebPage {
    let url: URL
    let server: URL
    @Binding var host: String
    let finish: (Bool) -> Void
    @MainActor func makeCoordinator() -> LoginGuide { LoginGuide(server: server, finish: finish) }
    @MainActor private func make(_ g: LoginGuide) -> WKWebView { g.moved = { host = $0 }; return g.open(url) }
}
#if os(macOS)
extension WebPage: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
#else
extension WebPage: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
#endif
