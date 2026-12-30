import SwiftUI

/// Qui habite ici, et ce que chacun peut faire.
struct PeopleView: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    @State private var list: [Member]?
    @State private var error: String?
    @State private var inviting = false
    @State private var code: Code?
    struct Code: Identifiable { let id = UUID(); let name: String; let credentials: Credentials; let backend: HAClient }

    var body: some View {
        Form {
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            if let list {
                Section {
                    ForEach(list) { m in NavigationLink { MemberView(member: m, show: show) } label: { row(m) } }
                } footer: { Text("Chacun a son compte : ses favoris, sa présence, et ses propres scénarios d'arrivée et de départ.") }
                Section { Button("Inviter quelqu'un", systemImage: "person.badge.plus") { inviting = true } }
            } else if error == nil { ProgressView().frame(maxWidth: .infinity) }
        }
        .formStyle(.grouped).navigationTitle("Personnes").inlineTitle()
        .task(id: home.persons.count) { await load() }
        .sheet(isPresented: $inviting, onDismiss: { Task { await load() } }) { InviteView(show: show) }
        .sheet(item: $code, onDismiss: { Task { await load() } }) { c in
            PairingView(title: c.name, explain: "Sur l'iPhone ou l'iPad de \(c.name) : ouvre HestiaVestia, touche « Scanner le code », puis vise ce carré.",
                        backend: c.backend, local: c.credentials.localURL, remote: session.credentials?.remoteURL ?? home.prefs.remoteURL) {
                // La connexion qui a servi à préparer le code ne doit pas rester ouverte.
                Task { await c.backend.stop(); await HALogin.revoke(c.credentials, base: c.credentials.localURL) }
            }
        }
    }

    private func row(_ m: Member) -> some View {
        let e = home.persons.first { $0.id == "person.\(m.id)" || (m.userID != nil && $0["user_id"].string == m.userID) }
        return HStack(spacing: 14) {
            Text(m.name.prefix(1).uppercased()).font(.headline).foregroundStyle(.white).frame(width: 38, height: 38).background(Color.accentColor.gradient, in: .circle).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(m.name)
                Text([m.role, e.flatMap { $0.isKnown ? Labels.state($0) : nil }].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func load() async {
        do { list = try await home.members(); error = nil } catch { self.error = error.localizedDescription }
    }

    private func show(_ name: String, _ c: Credentials) async {
        let b = HAClient(c)
        let (s, feed) = AsyncStream.makeStream(of: ConnectionStatus.self)
        await b.start { feed.yield($0) }
        for await x in s where x != .connecting { break }
        code = Code(name: name, credentials: c, backend: b)
    }
}

private struct InviteView: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    let show: (String, Credentials) async -> Void
    @State private var name = ""
    @State private var admin = false
    @State private var homeOnly = false
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Prénom", text: $name)
                    Toggle("Peut tout régler", isOn: $admin)
                    Toggle("Seulement à la maison", isOn: $homeOnly)
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                } footer: { Text("Sans « Peut tout régler », la personne commande les appareils et lance les scénarios, mais ne peut pas les modifier, ni ajouter d'appareil, ni inviter. « Seulement à la maison » bloque son accès de l'extérieur.") }
            }
            .formStyle(.grouped).navigationTitle("Inviter").inlineTitle().disabled(busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Créer le code") { go() }.disabled(busy || clean.isEmpty) }
            }
        }
        .sheetSize(460, 340)
    }
    private var clean: String { name.trimmingCharacters(in: .whitespaces) }
    private func go() {
        guard let local = session.credentials?.localURL else { return }
        busy = true; error = nil
        Task {
            defer { busy = false }
            do {
                let c = try await home.invite(clean, admin: admin, homeOnly: homeOnly, local: local), n = clean
                dismiss()
                // Deux feuilles ne se remplacent pas dans le même instant.
                try? await Task.sleep(for: .milliseconds(600))
                await show(n, c)
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct MemberView: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    let member: Member
    let show: (String, Credentials) async -> Void
    @State private var admin = false
    @State private var homeOnly = false
    @State private var asking = false
    @State private var removing = false
    @State private var busy = false
    var body: some View {
        let fixed = member.owner || member.userID == nil || member.userID == home.userID
        Form {
            Section {
                LabeledContent("Rôle", value: member.role)
                if let u = member.username { LabeledContent("Identifiant") { Text(u).textSelection(.enabled) } }
            }
            if !fixed {
                Section {
                    Toggle("Peut tout régler", isOn: $admin).onChange(of: admin) { save() }
                    Toggle("Seulement à la maison", isOn: $homeOnly).onChange(of: homeOnly) { save() }
                }
                Section {
                    Button("Afficher un nouveau code", systemImage: "qrcode") { asking = true }.disabled(busy)
                        .confirmationDialog("Nouveau code pour \(member.name) ?", isPresented: $asking, titleVisibility: .visible) { Button("Afficher le code") { again() } } message: { Text("Pour un nouvel appareil. Si \(member.name) avait un mot de passe, il ne marchera plus ; ses appareils connectés le restent.") }
                }
                Section {
                    Button("Retirer de la maison", role: .destructive) { removing = true }
                        .confirmationDialog("Retirer \(member.name) ?", isPresented: $removing, titleVisibility: .visible) {
                            Button("Retirer", role: .destructive) { home.perform("\(member.name) n'a plus accès") { try await home.remove(member); dismiss() } }
                        } message: { Text("Son compte et sa présence sont effacés, et tous ses appareils sont déconnectés. Ça ne s'annule pas.") }
                }
            }
        }
        .formStyle(.grouped).navigationTitle(member.name).inlineTitle()
        .onAppear { admin = member.admin; homeOnly = member.homeOnly }
    }
    private func save() {
        guard admin != member.admin || homeOnly != member.homeOnly else { return }
        home.perform { try await home.setRights(member, admin: admin, homeOnly: homeOnly) }
    }
    private func again() {
        guard let local = session.credentials?.localURL else { return }
        busy = true
        home.perform { defer { busy = false }; let c = try await home.reinvite(member, local: local); await show(member.name, c) }
    }
}
