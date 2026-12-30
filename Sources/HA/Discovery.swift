import Foundation
import Network

/// Cherche Home Assistant sur le Wi-Fi par Bonjour (aucune autorisation spéciale d'Apple nécessaire).
@MainActor @Observable
final class Discovery {
    struct Found: Identifiable, Hashable { var id: String { url.absoluteString }; let name: String; let url: URL; let server: String? }
    private(set) var found: [Found] = []
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var checking: Task<Void, Never>?

    func start() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: "_home-assistant._tcp", domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let list = results.compactMap { r -> Found? in
                guard case .bonjour(let txt) = r.metadata else { return nil }
                let raw = [txt["internal_url"], txt["base_url"]].compactMap { $0 }.first { !$0.isEmpty }
                // Tel quel : sans port, c'est le 80, et non le 8123.
                guard let raw, let url = URL(string: raw).flatMap(HAAddress.origin) else { return nil }
                return Found(name: txt["location_name"] ?? "Home Assistant", url: url, server: txt["uuid"])
            }
            Task { @MainActor in self?.verify(Array(Set(list))) }
        }
        b.start(queue: .main)
        browser = b
    }

    /// Une annonce survit plus d'une heure à un serveur éteint : on ne montre que ceux qui répondent.
    private func verify(_ list: [Found]) {
        checking?.cancel()
        checking = Task {
            while !Task.isCancelled {
                var alive: [Found] = []
                await withTaskGroup(of: Found?.self) { g in
                    for f in list { g.addTask { (try? await HALogin.find(f.url.absoluteString)).map { Found(name: f.name, url: $0.url, server: f.server) } } }
                    for await f in g {
                        guard let f, !Task.isCancelled else { continue }
                        alive.append(f)
                        // Affiché dès qu'il répond, sans attendre les autres.
                        if !found.contains(f) { found = (found + [f]).sorted { $0.name < $1.name } }
                    }
                }
                if Task.isCancelled { return }
                found = alive.sorted { $0.name < $1.name }
                if list.isEmpty { return }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    /// Un passage de quelques secondes, sans écran.
    static func scan(_ seconds: Double = 5) async -> [Found] {
        let d = Discovery()
        d.start()
        defer { d.stop() }
        try? await Task.sleep(for: .seconds(seconds))
        return d.found
    }

    func stop() { checking?.cancel(); browser?.cancel(); browser = nil }
}
