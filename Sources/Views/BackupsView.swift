import SwiftUI
import UniformTypeIdentifiers

/// Sauvegardes du serveur : les voir, en lancer une, revenir en arrière.
struct BackupsView: View {
    @Environment(Home.self) private var home
    @State private var state: Home.BackupState?
    @State private var error: String?
    @State private var making = false
    @State private var restoring: String?
    @State private var asking: Backup?
    @State private var deleting: Backup?
    @State private var key = ""

    var body: some View {
        Form {
            if !home.isAdmin { Label("Il faut un compte administrateur de Home Assistant.", systemImage: "lock.fill") }
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            if let restoring { Label { Text(restoring) } icon: { ProgressView().controlSize(.small) } }
            if let s = state {
                Section {
                    LabeledContent("Dernière sauvegarde") {
                        if let b = s.list.first { Text(b.date, format: .relative(presentation: .named).locale(Labels.fr)).foregroundStyle(b.date > Date().addingTimeInterval(-3 * 86_400) ? Color.primary : .orange) } else { Text("Aucune").foregroundStyle(.orange) }
                    }
                    Toggle("Chaque nuit", isOn: Binding(get: { s.automatic }, set: { on in
                        state?.automatic = on
                        home.perform { do { try await home.setAutomaticBackups(on, agent: s.agent) } catch { await load(); throw error }; await load() }
                    }))
                    Button { make() } label: { HStack { Label(making || s.busy ? "Sauvegarde en cours…" : "Sauvegarder maintenant", systemImage: "arrow.down.doc.fill"); Spacer(); if making || s.busy { ProgressView().controlSize(.small) } } }.disabled(making || s.busy || restoring != nil)
                } footer: { Text("Tout y est : appareils, scénarios, comptes, historique et extensions. Le serveur garde les sept dernières sauvegardes de nuit.") }
                #if os(macOS)
                CopiesSection()
                #endif
                if !s.list.isEmpty {
                    Section("Sur le serveur") {
                        ForEach(s.list) { b in
                            HStack(spacing: 14) {
                                Image(systemName: b.locked ? "lock.doc.fill" : b.complete ? "doc.fill" : "exclamationmark.triangle.fill").foregroundStyle(b.complete ? Color.accentColor : .orange).frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(b.date.formatted(.dateTime.day().month(.wide).hour().minute().locale(Labels.fr)))
                                    Text([b.automatic ? "Automatique" : b.name, b.size.formatted(.byteCount(style: .file)), b.complete ? nil : "Incomplète"].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Menu {
                                    Button("Restaurer…", systemImage: "clock.arrow.circlepath") { key = ""; asking = b }.disabled(!b.complete)
                                    #if os(macOS)
                                    Button("Copier sur ce Mac", systemImage: "laptopcomputer") { Task { await BackupCopies.shared.copy(b, home) } }.disabled(b.locked)
                                    #endif
                                    Button("Supprimer…", systemImage: "trash", role: .destructive) { deleting = b }
                                } label: { Label("Options", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }.menuStyle(.borderlessButton).fixedSize().disabled(restoring != nil)
                            }
                        }
                    }
                }
            } else if home.isAdmin, error == nil { ProgressView().frame(maxWidth: .infinity) }
        }
        .formStyle(.grouped).navigationTitle("Sauvegardes").inlineTitle()
        .task { while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(8)) } }
        .alert("Revenir à cette sauvegarde ?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { b in
            if b.locked { SecureField("Clé de la sauvegarde", text: $key) }
            Button("Annuler", role: .cancel) {}
            Button("Restaurer", role: .destructive) { restore(b) }
        } message: { b in Text("La maison revient à son état du \(b.date.formatted(.dateTime.day().month(.wide).hour().minute().locale(Labels.fr))). Ce qui a changé depuis est perdu, mots de passe compris. Le serveur s'arrête quelques minutes.") }
        .confirmationDialog("Supprimer cette sauvegarde ?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { b in
            Button("Supprimer", role: .destructive) { home.perform("Sauvegarde supprimée") { try await home.delete(b); await load() } }
        } message: { _ in Text("Elle sera effacée du serveur. Ça ne s'annule pas.") }
    }

    private func load() async {
        guard home.isAdmin, restoring == nil else { return }
        guard !home.isDemo else { state = .init(list: Backup.examples, next: nil, automatic: true); return }
        do { let s = try await home.backups(); state = s; home.note(s); error = nil } catch is CancellationError {} catch { if state == nil { self.error = error.localizedDescription } }
    }
    private func make() {
        making = true
        home.perform("Sauvegarde terminée") {
            defer { making = false }
            let b = try await home.backUp()
            await load()
            #if os(macOS)
            if BackupCopies.shared.enabled { await BackupCopies.shared.copy(b, home) }
            #endif
        }
    }
    private func restore(_ b: Backup) {
        restoring = "Restauration en cours. Compte quelques minutes…"
        home.perform("La maison est restaurée") { defer { restoring = nil }; try await home.restore(b, password: key) }
    }
}

extension Backup {
    static var examples: [Backup] {
        (0..<4).compactMap { i in Backup(["backup_id": .string("demo\(i)"), "name": "Automatique", "date": .string(Dates.iso(Date().addingTimeInterval(Double(-i) * 86_400 - 30_000))), "with_automatic_settings": true, "homeassistant_version": "2026.12.4", "agents": ["hassio.local": ["protected": false, "size": JSON(48_000_000 - i * 900_000)]]]) }
    }
}

#if os(macOS)
private struct CopiesSection: View {
    @Environment(Home.self) private var home
    var body: some View {
        let c = BackupCopies.shared
        Section {
            Toggle("Garder une copie sur ce Mac", isOn: Binding(get: { c.enabled }, set: { c.enabled = $0; if $0 { Task { await c.sync(home) } } }))
            if c.copying { Label { Text("Copie en cours…") } icon: { ProgressView().controlSize(.small) } }
            if let e = c.error { Text(e).font(.footnote).foregroundStyle(.red) }
            if let last = c.list.first {
                LabeledContent("Dernière copie") { Text("\(last.date.formatted(.relative(presentation: .named).locale(Labels.fr))) · \(last.size.formatted(.byteCount(style: .file)))") }
                Button("Montrer dans le Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([last.url]) }
            }
        } header: { Text("Copies sur ce Mac") } footer: { Text("Si le serveur casse, une copie remet tout en place sur un serveur neuf. HestiaVestia garde les cinq dernières. Elles contiennent tes accès : ne les partage pas.") }
    }
}
#endif

/// Remet une sauvegarde sur un serveur neuf, à la place de la création d'un compte.
struct RestoreFileView: View {
    @Environment(\.dismiss) private var dismiss
    let base: URL
    let done: (URL) -> Void
    @State private var file: URL?
    @State private var key = ""
    @State private var picking = false
    @State private var step: String?
    @State private var error: String?
    @State private var work: Task<Void, Never>?
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    #if os(macOS)
                    ForEach(BackupCopies.shared.list) { c in
                        Button { file = c.url } label: {
                            HStack { Image(systemName: file == c.url ? "checkmark.circle.fill" : "circle").foregroundStyle(.tint); Text(c.date.formatted(.dateTime.day().month(.wide).hour().minute().locale(Labels.fr))); Spacer(); Text(c.size.formatted(.byteCount(style: .file))).foregroundStyle(.secondary) }.contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                    #endif
                    Button("Choisir un fichier…", systemImage: "folder") { picking = true }
                    if let file { LabeledContent("Fichier", value: file.lastPathComponent) }
                    SecretField("Clé, seulement si elle est chiffrée", text: $key)
                } footer: { Text("Le serveur neuf reprend tout : comptes, appareils, scénarios et historique. Tu te connecteras avec ton ancien compte.") }
                .disabled(step != nil)
                if let step { Label { Text(step) } icon: { ProgressView().controlSize(.small) } }
                if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            }
            .formStyle(.grouped).navigationTitle("Restaurer une sauvegarde").inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { work?.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Restaurer") { go() }.disabled(file == nil || step != nil) }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "tar") ?? .data]) { r in if case .success(let u) = r { file = u } }
        }
        .sheetSize(500, 420)
        .interactiveDismissDisabled(step != nil)
    }
    private func go() {
        guard let file else { return }
        error = nil; step = "Préparation…"
        work = Task {
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() }; step = nil }
            do {
                let u = try await BackupFile.restore(file, on: base, password: key) { s in await MainActor.run { step = s } }
                dismiss(); done(u)
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}
