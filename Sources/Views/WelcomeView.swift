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
    @FocusState private var focus: Field?
    enum Field { case address, user, password, token, code }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                VStack(spacing: 12) {
                    Image(systemName: "house.fill").font(.system(size: 46)).foregroundStyle(.white)
                        .frame(width: 96, height: 96).background(LinearGradient(colors: [.lamp, Color.accentColor], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 26))
                    Text("Logis").font(.largeTitle.weight(.bold))
                    Text(base == nil ? "Toute ta maison dans une seule app, reliée à ton Home Assistant." : "Connecte-toi avec ton compte Home Assistant.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                .padding(.top, 40)
                VStack(alignment: .leading, spacing: 14) {
                    if base == nil { server } else if flow != nil { mfa } else { account }
                    if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                }
                .card(26, padding: 20)
                if base == nil {
                    VStack(spacing: 10) {
                        Button("Essayer avec une maison de démonstration") { session.demo() }.font(.headline)
                        Link("Installer Home Assistant", destination: URL(string: "https://www.home-assistant.io/installation/")!).font(.subheadline)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 40).frame(maxWidth: 480).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.canvas)
        .disabled(busy)
        .overlay { if busy { ProgressView().controlSize(.large).padding(26).glass(.rect(cornerRadius: 22)) } }
        .onAppear { discovery.start() }
        .onDisappear { discovery.stop() }
    }

    @ViewBuilder private var server: some View {
        if !discovery.found.isEmpty {
            Text("Trouvé sur ton Wi-Fi").font(.headline)
            ForEach(discovery.found) { f in
                Button { address = f.url.absoluteString; check() } label: {
                    HStack { Image(systemName: "house.circle.fill").font(.title2).foregroundStyle(.tint); VStack(alignment: .leading) { Text(f.name).font(.headline); Text(f.url.absoluteString).font(.caption).foregroundStyle(.secondary) }; Spacer(); Image(systemName: "chevron.right").foregroundStyle(.tertiary) }.frame(minHeight: 48).contentShape(.rect)
                }.buttonStyle(.plain)
            }
            Divider()
        }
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

    private func field(_ p: String, text: Binding<String>, _ f: Field, _ go: @escaping () -> Void) -> some View {
        TextField(p, text: text).textFieldStyle(.plain).padding(14).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 14)).focused($focus, equals: f).onSubmit(go).submitLabel(.continue)
    }
    private func secure(_ p: String, _ t: Binding<String>, _ f: Field, _ go: @escaping () -> Void) -> some View {
        SecureField(p, text: t).textFieldStyle(.plain).padding(14).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 14)).focused($focus, equals: f).onSubmit(go).submitLabel(.go)
    }

    private func run(_ work: @escaping () async throws -> Void) {
        error = nil; busy = true
        Task { defer { busy = false }; do { try await work() } catch { self.error = error.localizedDescription } }
    }

    private func check() {
        guard let u = HAAddress.parse(address) else { error = HAError.badAddress.localizedDescription; return }
        run { try await HALogin(base: u).check(); base = u; focus = .user }
    }
    private func signIn() {
        guard let base else { return }
        if useToken {
            let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
            run {
                var q = URLRequest(url: base.appending(path: "api/config"))
                q.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
                guard try await HALogin.perform(q).1 == 200 else { throw HAError.wrongCredentials }
                session.signIn(Credentials(localURL: base, clientID: base.absoluteString + "/", longLivedToken: t))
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
        case .done(let c): password = ""; session.signIn(c)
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
