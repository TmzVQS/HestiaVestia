#if os(macOS)
import SwiftUI

/// Crée le serveur sur ce Mac, étape par étape, puis rend la main pour créer le compte.
struct MacServerView: View {
    @Environment(\.dismiss) private var dismiss
    let ready: (URL, _ needsAccount: Bool) -> Void
    @State private var wifi = false

    var body: some View {
        let s = MacServer.shared
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Créer le serveur sur ce Mac").font(.title2.weight(.bold))
                Text("HestiaVestia installe Home Assistant dans une machine virtuelle. Compte 10 à 30 minutes, et tu n'as presque rien à faire.").foregroundStyle(.secondary)
            }
            if let b = s.blocker { Label(b, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) } else if let t = s.tight { Label(t, systemImage: "info.circle").foregroundStyle(.orange) }
            VStack(alignment: .leading, spacing: 14) { ForEach(MacServer.Step.allCases) { row($0, s) } }
            if let e = s.error { Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).textSelection(.enabled) }
            if s.step == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Ce Mac devra rester allumé, session ouverte. HestiaVestia l'empêche de se mettre en veille et s'ouvre avec la session. Fermer le capot d'un portable l'endort quand même.", systemImage: "powerplug.fill")
                    if wifi { Label("Ce Mac est en Wi-Fi : le serveur l'utilisera aussi. Si tu le branches en Ethernet plus tard, il suivra.", systemImage: "wifi") }
                }.font(.subheadline)
            }
            HStack {
                Button(s.isRunning ? "Arrêter" : "Fermer") { s.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if s.error?.contains("Automatisation") == true { Button("Ouvrir les réglages") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!) } }
                if !s.isRunning { Button(s.error == nil ? "Commencer" : "Réessayer") { s.start() }.keyboardShortcut(.defaultAction).disabled(s.blocker != nil) }
            }
        }
        .fixedSize(horizontal: false, vertical: true).padding(26).frame(width: 520)
        .interactiveDismissDisabled(s.isRunning)
        .task { wifi = MacServer.cards().first?.wifi == true }
        .onChange(of: s.address) { _, u in if let u { dismiss(); ready(u, s.needsAccount) } }
    }

    private func row(_ x: MacServer.Step, _ s: MacServer) -> some View {
        let now = s.step?.rawValue ?? -1, active = x.rawValue == now, done = x.rawValue < now || s.isDone
        return HStack(alignment: .top, spacing: 12) {
            Group { if active && s.isRunning { ProgressView().controlSize(.small) } else { Image(systemName: done ? "checkmark.circle.fill" : active && s.error != nil ? "xmark.circle.fill" : "circle").foregroundStyle(done ? Color.green : active && s.error != nil ? .red : .secondary) } }.frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(x.title).fontWeight(active ? .semibold : .regular)
                if active || s.step == nil { Text(active ? s.note ?? x.detail : x.detail).font(.footnote).foregroundStyle(.secondary) }
                if active, let p = s.progress { ProgressView(value: min(max(p, 0), 1)) }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct MacServerSection: View {
    @State private var atLogin = ServerKeeper.shared.openAtLogin
    @State private var keep = ServerKeeper.shared.enabled
    var body: some View {
        if MacServer.shared.hosted {
            let k = ServerKeeper.shared
            Section {
                LabeledContent("Serveur") {
                    switch k.state {
                    case .running: Label("En marche", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .starting: Text("Démarrage…")
                    case .failed: Label("À vérifier", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    case .unknown: Text("Non surveillé").foregroundStyle(.secondary)
                    }
                }
                if case .failed(let e) = k.state { Text(e).font(.footnote).foregroundStyle(.orange) }
                Toggle("Garder le serveur en marche", isOn: $keep).onChange(of: keep) { _, v in k.enabled = v }
                Toggle("Ouvrir HestiaVestia avec la session", isOn: $atLogin).onChange(of: atLogin) { _, v in k.openAtLogin = v; atLogin = k.openAtLogin }
            
                NavigationLink("Changer de serveur") { MoveView() }
            } header: { Text("Serveur sur ce Mac") } footer: { Text("HestiaVestia relance le serveur s'il s'arrête et empêche le Mac de se mettre en veille. Pour l'arrêter vraiment, désactive d'abord ce réglage, puis éteins-le dans UTM.") }
        }
    }
}
#endif
