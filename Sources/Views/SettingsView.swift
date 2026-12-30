import SwiftUI
import CoreLocation

struct SettingsView: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    @State private var local = ""
    @State private var remote = ""
    @State private var error: String?
    @State private var checking = false
    @State private var confirm = false

    var body: some View {
        Form {
            Section("Maison") {
                HStack {
                    Text("État")
                    Spacer()
                    switch home.status {
                    case .online(let r, let v): Text(home.isDemo ? "Démonstration" : "\(r ? "Connecté de l'extérieur" : "Connecté") · \(v)").foregroundStyle(.secondary); Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    case .connecting: Text("Connexion…").foregroundStyle(.secondary)
                    case .offline: Text("Hors ligne").foregroundStyle(.secondary); Image(systemName: "wifi.slash").foregroundStyle(.red)
                    }
                }
                NavigationLink { UpdatesView() } label: { LabeledContent("Mises à jour") { let n = home.updates.count; Text(n == 0 ? "À jour" : "\(n)") } }
                if home.isAdmin { NavigationLink("Sauvegardes") { BackupsView() } }
                if home.isAdmin, !home.isDemo { NavigationLink("Personnes") { PeopleView() } }
                if !home.isDemo { NavigationLink("Mise en route") { SetupList() } }
                if case .online(_, let v) = home.status, Self.isOld(v) {
                    Label("Cette version de Home Assistant contient une faille critique. Mets-le à jour en 2026.12.2 ou plus récent.", systemImage: "exclamationmark.shield.fill").font(.subheadline).foregroundStyle(.red)
                }
            }
            if !home.isDemo {
                Section {
                    TextField("À la maison", text: $local, prompt: Text("192.168.1.20")).urlInput()
                    NavigationLink("Accès de l'extérieur") { RemoteView() }
                    TextField("De l'extérieur", text: $remote, prompt: Text("Facultatif")).urlInput()
                    Button(checking ? "Vérification…" : "Enregistrer les adresses", action: saveURLs).disabled(checking || !changed)
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                } header: { Text("Adresses") } footer: { Text("Si ta box change l'adresse du serveur, HestiaVestia le retrouve sur le Wi-Fi.") }
            }
            if !home.isDemo { AccountSection() }
            #if os(macOS)
            MacServerSection()
            #endif
            if !home.isDemo { AlertsSection() }
            LocationSection()
            TariffSection()
            AppUpdateSection()
            Section {
                Button(home.isDemo ? "Quitter la démonstration" : "Se déconnecter", role: home.isDemo ? nil : .destructive) { if home.isDemo { session.signOut() } else { confirm = true } }
                    .confirmationDialog("Se déconnecter de la maison ?", isPresented: $confirm, titleVisibility: .visible) { Button("Se déconnecter", role: .destructive) { session.signOut() } } message: { Text("L'historique d'énergie gardé sur cet appareil sera effacé. Tes scénarios restent dans Home Assistant.") }
            } footer: {
                Text("HestiaVestia \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""). Tes données restent entre cet appareil et ton serveur. Profils des ampoules : projet Powercalc (MIT).")
            }
        }
        .formStyle(.grouped).navigationTitle("Réglages").inlineTitle()
        .onAppear { local = session.credentials?.localURL.absoluteString ?? ""; remote = session.credentials?.remoteURL?.absoluteString ?? "" }
    }

    static func isOld(_ v: String) -> Bool {
        let p = v.split(separator: ".").compactMap { Int($0.prefix { $0.isNumber }) }
        return p.count >= 2 && p.lexicographicallyPrecedes([2026, 12, 2])
    }
    private var changed: Bool { local != session.credentials?.localURL.absoluteString || remote != (session.credentials?.remoteURL?.absoluteString ?? "") }

    private func saveURLs() {
        error = nil
        guard let l = local == session.credentials?.localURL.absoluteString ? session.credentials?.localURL : HAAddress.parse(local) else { error = HAError.badAddress.localizedDescription; return }
        let r = remote == session.credentials?.remoteURL?.absoluteString ? session.credentials?.remoteURL : HAAddress.parse(remote)
        if r == nil && !remote.trimmingCharacters(in: .whitespaces).isEmpty { error = HAError.badAddress.localizedDescription; return }
        checking = true
        Task {
            defer { checking = false }
            // Une faute de frappe couperait l'accès à la maison : chaque nouvelle adresse est essayée avant.
            @MainActor func real(_ u: URL, _ typed: String, _ old: URL?) async -> URL? {
                if u == old { return u }
                do { return try await HALogin.find(typed).url } catch { self.error = "\(typed) : \(error.localizedDescription)"; return nil }
            }
            guard let l = await real(l, local, session.credentials?.localURL) else { return }
            var out: URL?
            if let r { out = await real(r, remote, session.credentials?.remoteURL); if out == nil { return } }
            // Retirée ici, elle doit l'être aussi des réglages partagés.
            home.prefs.remoteURL = out
            try? await Task.sleep(for: .seconds(1))
            session.setURLs(local: l, remote: out)
        }
    }
}

private struct LocationSection: View {
    @Environment(Home.self) private var home
    @Environment(\.openURL) private var openURL
    var body: some View {
        let p = Presence.shared
        Section {
            if !p.isSupported {
                Text("Les arrivées et départs sont signalés par ton iPhone. Active la localisation depuis HestiaVestia sur l'iPhone.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Toggle("Signaler mes arrivées et départs", isOn: Binding(get: { p.isEnabled }, set: { on in if on { home.perform { try await p.enable(home) } } else { p.disable() } })).disabled(p.busy || home.isDemo)
                if p.isEnabled {
                    switch p.authorization {
                    case .authorizedAlways: Label("Actif, même app fermée", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .denied, .restricted: settings("Localisation refusée : l'autoriser dans Réglages")
                    case .authorizedWhenInUse: Button("Autoriser « Toujours »") { p.askAlways() }; settings("Ouvrir les réglages iOS")
                    default: Button("Autoriser la localisation") { p.askAlways() }
                    }
                    if let r = p.lastReport { LabeledContent("Dernier envoi") { VStack(alignment: .trailing) { Text(r.text).foregroundStyle(r.ok ? .primary : Color.orange); Text(r.date, format: .relative(presentation: .named).locale(Labels.fr)).font(.caption) } } }
                    Button("Envoyer ma position maintenant") { Task { await p.report(nil) } }
                }
            }
        } header: { Text("Présence") } footer: { if p.isSupported { Text("iOS réveille HestiaVestia quand tu entres dans une zone ou que tu en sors. La position ne va qu'à ton serveur. N'arrête pas HestiaVestia en la balayant vers le haut.") } }
    }
    @ViewBuilder private func settings(_ t: String) -> some View {
        #if os(iOS)
        Button(t) { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }
        #endif
    }
}

private struct TariffSection: View {
    @Environment(Home.self) private var home
    var body: some View {
        let t = home.energy.tariff
        func bind<V>(_ k: WritableKeyPath<Tariff, V>) -> Binding<V> { Binding(get: { home.energy.tariff[keyPath: k] }, set: { var n = home.energy.tariff; n[keyPath: k] = $0; home.setTariff(n) }) }
        return Section {
            Toggle("Heures creuses", isOn: bind(\.offPeak))
            if t.offPeak {
                price("Heures pleines", bind(\.peak)); price("Heures creuses", bind(\.low))
                Picker("Début des heures creuses", selection: bind(\.lowStart)) { ForEach(0..<24, id: \.self) { Text("\($0) h").tag($0) } }
                Picker("Fin des heures creuses", selection: bind(\.lowEnd)) { ForEach(0..<24, id: \.self) { Text("\($0) h").tag($0) } }
            } else { price("Prix du kWh", bind(\.base)) }
        } header: { Text("Électricité") } footer: { Text("Valeurs de départ : tarif réglementé TTC d'août 2026. Remplace-les par celles de ta facture.") }
    }
    private func price(_ t: String, _ b: Binding<Double>) -> some View {
        LabeledContent("\(t) (€)") { TextField(t, value: b, format: .number.precision(.fractionLength(2...4)).locale(Labels.fr)).labelsHidden().multilineTextAlignment(.trailing).decimalPad().frame(maxWidth: 110) }
    }
}
