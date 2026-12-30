import SwiftUI

struct WelcomeView: View {
    @Environment(Session.self) private var session
    @State private var discovery = Discovery()
    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var token = ""
    @State private var code = ""
    @State private var flow: String?
    @State private var base: URL?
    @State private var useToken = false
    @State private var busy = false
    @State private var error: String?
    @State private var stage = Stage.account
    @State private var name = ""
    @State private var again = ""
    @State private var progress: Double?
    @State private var building = false
    @State private var restoring = false
    @State private var scanning = false
    private enum Stage { case account, create, wait }
    @FocusState private var focus: Field?
    enum Field { case address, user, password, token, code, name, again }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                VStack(spacing: 12) {
                    Image(systemName: "house.fill").font(.system(size: 46)).foregroundStyle(.white)
                        .frame(width: 96, height: 96).background(LinearGradient(colors: [.lamp, Color.accentColor], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 26))
                    Text("HestiaVestia").font(.largeTitle.weight(.bold))
                    Text(base == nil ? "Toute ta maison dans une seule app, reliée à ton Home Assistant." : stage == .account ? "Connecte-toi avec ton compte Home Assistant." : stage == .create ? "Ton serveur est prêt. Il ne manque que ton compte." : "Ton serveur s'installe.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                .padding(.top, 40)
                VStack(alignment: .leading, spacing: 14) {
                    if base == nil { server } else if stage == .create { create } else if stage == .wait { wait } else if flow != nil { mfa } else { account }
                    if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                }
                .card(26, padding: 20)
                if base == nil {
                    VStack(spacing: 10) {
                        Button("Essayer avec une maison de démonstration") { session.demo() }.font(.headline)
                        #if os(iOS)
                        Text("Pas encore de serveur ? Ouvre HestiaVestia sur un Mac à puce Apple : elle l'installe pour toi. Un boîtier Home Assistant tout prêt marche aussi.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        #endif
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 40).frame(maxWidth: 480).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .page()
        .disabled(busy)
        .overlay { if busy { ProgressView().controlSize(.large).padding(26).glass(.rect(cornerRadius: 22)) } }
        #if os(macOS)
        .sheet(isPresented: $building) { MacServerView { u, new in address = u.absoluteString; base = u; stage = new ? .create : .account; focus = new ? .name : .user } }
        .onAppear {
            if MacServer.shared.isRunning { building = true }
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "building") { building = true } // capture d'écran
            #endif
        }
        #endif
        .sheet(isPresented: $restoring) { if let base { RestoreFileView(base: base) { u in address = u.absoluteString; self.base = u; stage = .account; focus = .user } } }
        #if os(iOS)
        .sheet(isPresented: $scanning) { ScannerView { t in run { session.welcome(try await Pairing.redeem(t, name: UIDevice.current.name), new: false) } } }
        #endif
        .task(id: stage) { await follow() }
        .onAppear {
            discovery.start()
            #if DEBUG
            if let a = UserDefaults.standard.string(forKey: "address") { address = a; check() } // capture d'écran
            #endif
        }
        .onDisappear { discovery.stop() }
    }

    @ViewBuilder private var server: some View {
        #if os(iOS)
        Button { scanning = true } label: { Label("Scanner le code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(.borderedProminent)
        Text("Le plus simple si HestiaVestia est déjà connectée sur un autre appareil : Réglages › Connecter un appareil.").font(.footnote).foregroundStyle(.secondary)
        Divider()
        #endif
        if !discovery.found.isEmpty {
            Text("Trouvé sur ton Wi-Fi").font(.headline)
            ForEach(discovery.found) { f in
                Button { address = f.url.absoluteString; check() } label: {
                    HStack { Image(systemName: "house.circle.fill").font(.title2).foregroundStyle(.tint); VStack(alignment: .leading) { Text(f.name).font(.headline); Text(f.url.absoluteString).font(.caption).foregroundStyle(.secondary) }; Spacer(); Image(systemName: "chevron.right").foregroundStyle(.tertiary) }.frame(minHeight: 48).contentShape(.rect)
                }.buttonStyle(.plain)
            }
            Divider()
        }
        #if os(macOS)
        Group {
            Text(discovery.found.isEmpty ? "Tu n'as pas encore de serveur ?" : "Ce n'est pas le tien ?").font(.headline)
            Text("HestiaVestia peut installer Home Assistant sur ce Mac et tout régler.").font(.subheadline).foregroundStyle(.secondary)
            Button { building = true } label: { Text("Créer le serveur sur ce Mac").frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(.borderedProminent)
            Divider()
        }
        #endif
        Text("Adresse de Home Assistant").font(.headline)
        field("192.168.1.20", text: $address, .address) { check() }
            .urlInput()
        Button { check() } label: { Text("Continuer").frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(.borderedProminent).disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    @ViewBuilder private var account: some View {
        Text(base?.host() ?? "").font(.subheadline).foregroundStyle(.secondary)
        if useToken {
            secure("Jeton d'accès longue durée", $token, .token) { signIn() }
            Text("Dans Home Assistant : ton profil › Sécurité › Jetons d'accès longue durée.").font(.footnote).foregroundStyle(.secondary)
        } else {
            field("Identifiant", text: $user, .user) { focus = .password }.plainInput().textContentType(.username)
            secure("Mot de passe", $password, .password) { signIn() }.textContentType(.password)
        }
        Button { signIn() } label: { Text("Se connecter").frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(.borderedProminent)
            .disabled(useToken ? token.isEmpty : user.isEmpty || password.isEmpty)
        HStack {
            Button("Retour") { base = nil; error = nil }
            Spacer()
            Button(useToken ? "Utiliser un mot de passe" : "Utiliser un jeton") { useToken.toggle(); error = nil }
        }
        .buttonStyle(.borderless).font(.subheadline)
    }

    @ViewBuilder private var mfa: some View {
        Text("Code de vérification").font(.headline)
        field("123456", text: $code, .code) { submitCode() }.textContentType(.oneTimeCode)
        Button { submitCode() } label: { Text("Valider").frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(.borderedProminent).disabled(code.isEmpty)
        Button("Retour") { flow = nil; error = nil }.buttonStyle(.borderless).font(.subheadline)
    }

    @ViewBuilder private var create: some View {
        Text("Crée ton compte").font(.headline)
        field("Ton prénom", text: $name, .name) { focus = .user }
        field("Identifiant", text: $user, .user) { focus = .password }.plainInput().textContentType(.username)
        secure("Mot de passe (8 caractères ou plus)", $password, .password) { focus = .again }.textContentType(.newPassword)
        secure("Encore le mot de passe", $again, .again) { register() }.textContentType(.newPassword)
        Text("Ce compte est l'administrateur de la maison. Il reste sur ton serveur : personne ne peut te rendre un mot de passe perdu.").font(.footnote).foregroundStyle(.secondary)
        Button { register() } label: { Text("Créer mon compte").frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(.borderedProminent).disabled(name.isEmpty || user.isEmpty || password.isEmpty || again.isEmpty)
        HStack {
            Button("Retour") { base = nil; error = nil }
            Spacer()
            Button("Restaurer une sauvegarde") { restoring = true }
        }
        .buttonStyle(.borderless).font(.subheadline)
    }

    @ViewBuilder private var wait: some View {
        Text("Home Assistant s'installe").font(.headline)
        if let progress { ProgressView(value: min(max(progress, 0), 1)) } else { ProgressView().frame(maxWidth: .infinity) }
        Text("De 2 à 20 minutes selon ta connexion. La suite s'affichera seule.").font(.subheadline).foregroundStyle(.secondary)
        Button("Retour") { base = nil; stage = .account; error = nil }.buttonStyle(.borderless).font(.subheadline)
    }

    private func follow() async {
        while stage == .wait, let b = base, !Task.isCancelled {
            switch await HASetup(base: b).phase() {
            case .ready(let u): base = u; stage = .account
            case .needsAccount(let u): base = u; stage = .create
            case .installing(let p): progress = p; error = nil
            case .problem(let t): error = t
            case .silent: break
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func register() {
        guard let base else { return }
        guard password.count >= 8 else { error = "Choisis un mot de passe de 8 caractères ou plus."; return }
        guard password == again else { error = "Les deux mots de passe sont différents."; return }
        run {
            // Home Assistant enregistre l'identifiant en minuscules.
            let c = try await HASetup(base: base).createOwner(name: name.trimmingCharacters(in: .whitespaces), user: user.trimmingCharacters(in: .whitespaces).lowercased(), password: password)
            password = ""; again = ""
            session.welcome(c, new: true)
        }
    }

    private func field(_ p: String, text: Binding<String>, _ f: Field, _ go: @escaping () -> Void) -> some View {
        TextField(p, text: text).textFieldStyle(.plain).padding(14).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 14)).focused($focus, equals: f).onSubmit(go).submitLabel(.continue)
    }
    private func secure(_ p: String, _ t: Binding<String>, _ f: Field, _ go: @escaping () -> Void) -> some View {
        SecretField(p, text: t).textFieldStyle(.plain).padding(14).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 14)).focused($focus, equals: f).onSubmit(go).submitLabel(.go)
    }

    private func run(_ work: @escaping () async throws -> Void) {
        error = nil; busy = true
        Task { defer { busy = false }; do { try await work() } catch { self.error = error.localizedDescription } }
    }

    private func check() {
        run {
            let f = try await HALogin.find(address)
            base = f.url
            switch f { case .ready: stage = .account; focus = .user; case .new: stage = .create; focus = .name; case .starting: stage = .wait }
        }
    }
    private func signIn() {
        guard let base else { return }
        if useToken {
            let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
            run {
                var q = URLRequest(url: base.appending(path: "api/config"))
                q.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
                guard try await HALogin.perform(q).1 == 200 else { throw HAError.wrongCredentials }
                session.welcome(Credentials(localURL: base, clientID: base.absoluteString + "/", longLivedToken: t), new: false)
            }
        } else { run { try await next(HALogin(base: base).start(user: user.trimmingCharacters(in: .whitespaces), password: password)) } }
    }
    private func submitCode() {
        guard let base, let f = flow else { return }
        run { try await next(HALogin(base: base).submit(code: code.trimmingCharacters(in: .whitespaces), flow: f)) }
    }
    private func next(_ s: HALogin.Step) async throws {
        switch s {
        case .code(let f): flow = f; code = ""; focus = .code
        case .done(let c): password = ""; session.welcome(c, new: false)
        }
    }
}

extension View {
    @ViewBuilder func urlInput() -> some View {
        #if os(iOS)
        keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }
    @ViewBuilder func plainInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }
}
