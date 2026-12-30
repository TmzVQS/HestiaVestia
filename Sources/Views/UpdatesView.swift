import SwiftUI

struct UpdatesView: View {
    @Environment(Home.self) private var home
    @State private var confirm: [Update] = []
    @State private var asking = false
    @State private var restart = false

    var body: some View {
        let list = home.updates, u = home.updater
        Form {
            if !home.isAdmin { Label("Il faut un compte administrateur de Home Assistant.", systemImage: "lock.fill") }
            if list.isEmpty && !u.isBusy {
                ContentUnavailableView("Tout est à jour", systemImage: "checkmark.circle", description: Text(home.hasSupervisor || home.isDemo ? "Home Assistant cherche de nouvelles versions plusieurs fois par jour." : "Ton Home Assistant ne gère pas ses propres mises à jour : mets-le à jour comme tu l'as installé."))
            }
            if u.restarting { Label { Text("Redémarrage… environ une minute") } icon: { ProgressView().controlSize(.small) } }
            else if u.needsRestart && !u.isBusy {
                Section { Button("Redémarrer Home Assistant", systemImage: "arrow.clockwise") { restart = true } } footer: { Text("Une extension mise à jour attend un redémarrage.") }
                    .confirmationDialog("Redémarrer Home Assistant ?", isPresented: $restart, titleVisibility: .visible) { Button("Redémarrer") { u.restart() } } message: { Text("Tes scénarios s'arrêtent environ une minute.") }
            }
            ForEach(u.failures, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            if !list.isEmpty {
                Section { ForEach(list) { x in UpdateRow(update: x) { ask([x]) } } }
                if list.count(where: \.canInstall) > 1 {
                    Section { Button("Tout mettre à jour", systemImage: "arrow.down.circle.fill") { ask(list.filter(\.canInstall)) }.disabled(u.isBusy || !home.isAdmin) }
                }
            }
        }
        .formStyle(.grouped).navigationTitle("Mises à jour").inlineTitle()
        .confirmationDialog(confirm.count == 1 ? "Mettre à jour \(confirm[0].name) ?" : "Tout mettre à jour ?", isPresented: $asking, titleVisibility: .visible) {
            Button("Mettre à jour") { u.install(confirm) }
        } message: { Text(warning) }
        .task { await u.check() }
    }

    private func ask(_ l: [Update]) { confirm = l; asking = true }
    private var warning: String {
        let backup = confirm.contains(where: \.canBackup) ? "Une sauvegarde est faite avant. " : ""
        if confirm.contains(where: { $0.kind == .os }) { return backup + "Le serveur redémarre : la maison ne répond plus pendant 5 à 10 minutes." }
        if confirm.contains(where: { $0.kind == .core }) { return backup + "Home Assistant redémarre : la maison ne répond plus pendant quelques minutes." }
        return backup + "La maison continue de fonctionner."
    }
}

private struct UpdateRow: View {
    @Environment(Home.self) private var home
    let update: Update
    let install: () -> Void
    @State private var notes: String?
    @State private var open = false
    var body: some View {
        let u = home.updater, busy = u.current == update.id || update.running
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: update.symbol).font(.title3).foregroundStyle(.tint).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(update.name).font(.headline)
                    Text("\(update.from) → \(update.to)").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if busy { ProgressView().controlSize(.small) }
                else if u.queue.contains(update.id) { Text("En attente").font(.footnote).foregroundStyle(.secondary) }
                else if update.canInstall { Button("Installer", action: install).buttonStyle(.bordered).buttonBorderShape(.capsule).disabled(!home.isAdmin) }
            }
            if busy, let p = update.progress { ProgressView(value: min(max(p, 0), 1)) }
            if busy { Text(home.status.isOnline ? "Installation en cours. Tu peux fermer cet écran." : "Le serveur redémarre…").font(.footnote).foregroundStyle(.secondary) }
            DisclosureGroup("Nouveautés", isExpanded: $open) {
                if let notes { Text((try? AttributedString(markdown: String(notes.prefix(6000)), options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(notes)).font(.footnote).textSelection(.enabled) } else { ProgressView().controlSize(.small) }
                if let l = update.entity["release_url"].string.flatMap(URL.init) { Link("Lire sur le site", destination: l).font(.footnote) }
            }
            .font(.subheadline)
            .task(id: open) { if open, notes == nil { notes = await home.releaseNotes(update) ?? "Pas de détail fourni." } }
        }
        .padding(.vertical, 4)
    }
}
