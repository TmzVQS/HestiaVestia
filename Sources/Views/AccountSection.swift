import SwiftUI

/// Rappelle l'identifiant du compte et permet de changer son mot de passe depuis un appareil déjà connecté.
struct AccountSection: View {
    @Environment(Home.self) private var home
    @State private var account: Home.Account?
    @State private var changing = false
    @State private var pairing = false
    @Environment(Session.self) private var session

    var body: some View {
        Section {
            if let a = account {
                LabeledContent("Identifiant") { Text(a.username).textSelection(.enabled) }
                if a.isOwner { Button("Changer le mot de passe") { changing = true } }
            } else { LabeledContent("Identifiant", value: "…") }
            Button("Connecter un appareil", systemImage: "qrcode") { pairing = true }.disabled(!home.status.isOnline)
            NavigationLink("Appareils connectés") { SessionsView() }
        } header: { Text("Ton compte") } footer: { Text("Pour un nouvel iPhone ou iPad, le plus simple est le QR code : rien à taper.") }
        .task { account = try? await home.account() }
        .sheet(isPresented: $pairing) {
            if let c = session.credentials {
                PairingView(title: "Connecter un appareil", explain: "Sur l'iPhone ou l'iPad : ouvre HestiaVestia, touche « Scanner le code », puis vise ce carré.", backend: home.backend, local: c.localURL, remote: c.remoteURL ?? home.prefs.remoteURL)
            }
        }
        .sheet(isPresented: $changing) { if let account { PasswordView(account: account) } }
    }
}

private struct PasswordView: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let account: Home.Account
    @State private var password = ""
    @State private var again = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Identifiant", value: account.username)
                    SecretField("Nouveau mot de passe", text: $password).textContentType(.newPassword)
                    SecretField("Encore le mot de passe", text: $again).textContentType(.newPassword).onSubmit(save)
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                } footer: { Text("8 caractères ou plus. Tes appareils déjà connectés le restent.") }
            }
            .formStyle(.grouped).navigationTitle("Mot de passe").inlineTitle().disabled(busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Changer", action: save).disabled(busy || password.isEmpty || again.isEmpty) }
            }
        }
        .sheetSize(440, 320)
    }

    private func save() {
        guard password.count >= 8 else { error = "Choisis un mot de passe de 8 caractères ou plus."; return }
        guard password == again else { error = "Les deux mots de passe sont différents."; return }
        error = nil; busy = true
        Task {
            defer { busy = false }
            do { try await home.changePassword(account, to: password); home.say("Mot de passe changé"); dismiss() } catch { self.error = error.localizedDescription }
        }
    }
}

extension Home {
    struct Account: Equatable, Sendable { let id: String; let username: String; let isOwner: Bool }
    func account() async throws -> Account {
        let me = try await backend.send("auth/current_user")
        guard let id = me["id"].string else { throw HAError.http(404) }
        // La liste des comptes est réservée aux administrateurs : sinon, il reste le nom affiché.
        let name = (try? await backend.send("config/auth/list"))?.array.first { $0["id"].string == id }?["username"].string
        return Account(id: id, username: name ?? me["name"].text, isOwner: me["is_owner"].bool == true && name != nil)
    }
    /// Réservé au propriétaire de la maison, qui n'a pas à redonner l'ancien.
    func changePassword(_ a: Account, to new: String) async throws {
        _ = try await backend.send("config/auth_provider/homeassistant/admin_change_password", ["user_id": .string(a.id), "password": .string(new)])
    }
}
