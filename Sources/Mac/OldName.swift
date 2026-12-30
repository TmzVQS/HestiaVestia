#if os(macOS)
import AppKit
import ServiceManagement

/// Installée du temps où elle s'appelait Logis, l'app se met à jour sur place et garde l'ancien nom de fichier : c'est lui que le Dock affiche.
/// Elle le change une fois, en se relançant.
@MainActor enum OldName {
    private static let tried = "oldName.tried", login = "oldName.openAtLogin"

    /// Le nouvel emplacement, ou rien s'il n'y a rien à faire ou si la place est déjà prise.
    nonisolated static func destination(for app: URL) -> URL? {
        guard app.lastPathComponent == "Logis.app", !app.path.contains("/AppTranslocation/") else { return nil }
        let folder = app.deletingLastPathComponent(), new = folder.appending(path: "HestiaVestia.app", directoryHint: .isDirectory), fm = FileManager.default
        return fm.isWritableFile(atPath: folder.path) && fm.isWritableFile(atPath: app.path) && !fm.fileExists(atPath: new.path) ? new : nil
    }

    /// Vrai si l'app est en train de se fermer pour changer de nom.
    static func rename() -> Bool {
        let d = UserDefaults.standard, app = Bundle.main.bundleURL
        guard let new = destination(for: app), !d.bool(forKey: tried) else {
            // « Ouvrir avec la session » suit le nouveau fichier.
            if d.bool(forKey: login) { try? SMAppService.mainApp.register(); d.removeObject(forKey: login) }
            return false
        }
        // Un seul essai : un refus de macOS ne doit pas la faire se relancer sans fin.
        d.set(true, forKey: tried)
        let pid = ProcessInfo.processInfo.processIdentifier
        guard SelfUpdate.detached("while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; [ ! -e \"$2\" ] && /bin/mv \"$1\" \"$2\" && set -- \"$2\"; \(SelfUpdate.reopen)", [app.path, new.path]) else { return false }
        if SMAppService.mainApp.status == .enabled { d.set(true, forKey: login); try? SMAppService.mainApp.unregister() }
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
        return true
    }
}
#endif
