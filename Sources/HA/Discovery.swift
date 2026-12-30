import Foundation
import Network

/// Cherche Home Assistant sur le Wi-Fi par Bonjour (aucune autorisation spéciale d'Apple nécessaire).
@MainActor @Observable
final class Discovery {
    struct Found: Identifiable, Hashable { var id: String { url.absoluteString }; let name: String; let url: URL }
    private(set) var found: [Found] = []
    @ObservationIgnored private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: "_home-assistant._tcp", domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let list = results.compactMap { r -> Found? in
                guard case .bonjour(let txt) = r.metadata else { return nil }
                let raw = [txt["internal_url"], txt["base_url"]].compactMap { $0 }.first { !$0.isEmpty }
                guard let raw, let url = HAAddress.parse(raw) else { return nil }
                return Found(name: txt["location_name"] ?? "Home Assistant", url: url)
            }
            Task { @MainActor in self?.found = Array(Set(list)).sorted { $0.name < $1.name } }
        }
        b.start(queue: .main)
        browser = b
    }

    func stop() { browser?.cancel(); browser = nil }
}
