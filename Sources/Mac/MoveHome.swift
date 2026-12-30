#if os(macOS)
import SwiftUI

/// Déplace toute la maison vers un autre serveur, par exemple un petit boîtier qui reste allumé à la place du Mac.
@MainActor @Observable
final class Mover {
    static let shared = Mover()
    private(set) var step: String?
    private(set) var error: String?
    private(set) var finished = false
    var isBusy: Bool { step != nil }

    /// L'ancien serveur s'éteint à la fin seulement, et rien n'y est effacé : on peut toujours y revenir.
    func move(_ home: Home, _ session: Session, to base: URL) {
        guard !isBusy else { return }
        error = nil; finished = false; step = "Sauvegarde de la maison…"
        let awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: "Déménagement de la maison")
        Task {
            let file = FileManager.default.temporaryDirectory.appending(path: "logis-demenagement-\(UUID().uuidString).tar")
            defer { step = nil; try? FileManager.default.removeItem(at: file); ProcessInfo.processInfo.endActivity(awake) }
            do {
                guard var c = session.credentials else { throw HAError.sessionExpired }
                let real = try await Self.transfer(home, c, to: base, by: file) { s in await MainActor.run { self.step = s } }
                c.localURL = real
                step = "Arrêt de l'ancien serveur…"
                // Deux serveurs identiques lanceraient chaque scénario deux fois.
                ServerKeeper.shared.enabled = false
                if home.hasSupervisor { _ = try? await home.supervisor("post", "/host/shutdown", patience: 20) }
                session.setURLs(local: real, remote: c.remoteURL)
                finished = true
            } catch { self.error = error.localizedDescription }
        }
    }
}

extension Mover {
    /// Copie toute la maison sur le serveur neuf et vérifie qu'il répond. Ne change rien à l'ancien.
    static func transfer(_ home: Home, _ c: Credentials, to base: URL, by file: URL, step: @escaping @Sendable (String) async -> Void) async throws -> URL {
        guard case .new(let to) = try await HALogin.find(base.absoluteString) else { throw HAError.server("Ce serveur a déjà un compte. Il en faut un neuf, jamais configuré.") }
        // Home Assistant écrit ses réglages avec jusqu'à 30 secondes de retard : un changement tout frais manquerait.
        try await Task.sleep(for: .seconds(35))
        let b = try await home.backUp(name: "Déménagement")
        await step("Copie de la sauvegarde…")
        try await home.download(b, to: file)
        let real = try await BackupFile.restore(file, on: to, step: step)
        await step("Vérification du nouveau serveur…")
        // Les comptes ont suivi : la session de ce Mac doit ouvrir le nouveau serveur telle quelle.
        do { try await HAClient.once(Credentials(localURL: real, clientID: c.clientID, refreshToken: c.refreshToken, longLivedToken: c.longLivedToken)) { _ = try await $0.send("auth/current_user") } }
        // Session ouverte juste avant la sauvegarde : le serveur répond bien, il suffira de se reconnecter.
        catch HAError.sessionExpired {}
        return real
    }
}

struct MoveView: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    @State private var discovery = Discovery()
    @State private var fresh: [URL] = []
    @State private var address = ""
    @State private var asking: URL?
    var body: some View {
        let m = Mover.shared
        Form {
            Section {
                Label { Text("Un petit boîtier Home Assistant reste allumé jour et nuit, sans dépendre de ce Mac. Branche-le à ta box, attends quelques minutes, puis choisis-le ici : tout suit, comptes et iPhone compris.") } icon: { Image(systemName: "shippingbox.fill").foregroundStyle(.tint) }
            }
            if let s = m.step { Label { Text(s) } icon: { ProgressView().controlSize(.small) } }
            if let e = m.error { Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).textSelection(.enabled) }
            if m.finished { Label("La maison tourne sur le nouveau serveur. L'ancien est éteint : garde-le quelques jours, au cas où.", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            Section {
                ForEach(fresh, id: \.self) { u in HStack { Label(u.host() ?? "", systemImage: "server.rack"); Spacer(); Button("Déménager ici") { asking = u }.disabled(m.isBusy) } }
                if fresh.isEmpty { Label { Text("Recherche d'un serveur neuf…").foregroundStyle(.secondary) } icon: { ProgressView().controlSize(.small) } }
                HStack { TextField("Ou son adresse", text: $address, prompt: Text("192.168.1.30")).urlInput(); Button("Déménager…") { asking = HAAddress.parse(address) }.disabled(HAAddress.parse(address) == nil || m.isBusy) }
            } header: { Text("Nouveau serveur") } footer: { Text("Il doit être neuf : pas encore de compte. L'ancien n'est éteint qu'une fois le nouveau vérifié, et rien n'y est effacé.") }
        }
        .formStyle(.grouped).navigationTitle("Changer de serveur").inlineTitle()
        .confirmationDialog("Déplacer la maison ?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible) {
            Button("Déplacer") { if let u = asking { m.move(home, session, to: u) } }
        } message: { Text("Compte 10 à 30 minutes. Tes appareils ne répondront plus à HestiaVestia pendant une partie de ce temps.") }
        .onAppear { discovery.start() }.onDisappear { discovery.stop() }
        .task(id: discovery.found) {
            var l: [URL] = []
            for f in discovery.found { if case .new(let u)? = try? await HALogin.find(f.url.absoluteString) { l.append(u) } }
            fresh = l
        }
    }
}
#endif
