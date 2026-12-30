import SwiftUI

/// Rappelle l'identifiant du compte et permet de changer son mot de passe depuis un appareil déjà connecté.
struct AccountSection: View {
    @Environment(Home.self) private var home
    @State private var account: Home.Account?
    @State private var changing = false

    var body: some View {
        Section {
            if let a = account {
                LabeledContent("Identifiant") { Text(a.username).textSelection(.enabled) }
                if a.isOwner { Button("Changer le mot de passe") { changing = true } }
            } else { LabeledContent("Identifiant", value: "…") }
        } header: { Text("Ton compte") } footer: { Text("C'est lui qu'il faut sur ton iPhone et tes autres appareils.") }
        .task { account = try? await home.account() }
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
