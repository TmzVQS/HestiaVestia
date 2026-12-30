#if os(macOS)
import Foundation
import Compression
import CryptoKit

struct ToolError: LocalizedError {
    let text: String
    /// Inutile de réessayer tant que l'utilisateur n'a rien changé.
    var denied = false
    init(_ t: String, denied: Bool = false) { text = t; self.denied = denied }
    var errorDescription: String? { text }
}

/// Outils du système, sans passer par un shell : aucun argument n'est interprété.
enum Tool {
    struct Output: Sendable { let code: Int32; let out: String; let err: String }

    /// `stoppable` : l'annulation arrête aussi le programme. Sinon il va au bout (copie, démontage…).
    static func run(_ path: String, _ args: [String], limit: Double = 120, stoppable: Bool = false) async throws -> Output {
        if stoppable { try Task.checkCancellation() }
        let p = Process(), o = Pipe(), e = Pipe()
        p.executableURL = URL(filePath: path); p.arguments = args
        p.standardOutput = o; p.standardError = e; p.standardInput = FileHandle.nullDevice
        // Prévenu par le système. `waitUntilExit()` depuis un autre fil rate parfois la fin du programme et attend pour toujours.
        let ended = DispatchGroup()
        ended.enter()
        p.terminationHandler = { _ in ended.leave() }
        do { try p.run() } catch { p.terminationHandler = nil; ended.leave(); throw error }
        // Lus en parallèle : un tube plein bloquerait le programme.
        let out = Task { await read(o) }, err = Task { await read(e) }
        let guardian = Task { try await Task.sleep(for: .seconds(limit)); p.terminate() }
        defer { guardian.cancel() }
        let (a, b) = await withTaskCancellationHandler {
            let r = await (out.value, err.value)
            await withCheckedContinuation { c in ended.notify(queue: .global()) { c.resume() } }
            return r
        } onCancel: { if stoppable { p.terminate() } }
        if stoppable { try Task.checkCancellation() }
        return Output(code: p.terminationReason == .exit ? p.terminationStatus : -1, out: a, err: b)
    }
    private static func read(_ p: Pipe) async -> String {
        let h = p.fileHandleForReading
        // Hors des fils de Swift : une lecture qui attend ne doit pas ralentir le reste de l'app.
        return await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: String(decoding: h.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }

    /// Les valeurs passent en arguments du script, jamais dans son texte.
    static func script(_ source: String, _ args: [String] = [], limit: Double = 300, stoppable: Bool = true) async throws -> String {
        let r = try await run("/usr/bin/osascript", ["-e", source, "--"] + args, limit: limit, stoppable: stoppable)
        guard r.code == 0 else {
            if r.err.contains("(-1743)") { throw ToolError("macOS n'autorise pas HestiaVestia à piloter UTM. Active-le dans Réglages Système › Confidentialité et sécurité › Automatisation › HestiaVestia.", denied: true) }
            throw ToolError(r.code == -1 ? "UTM ne répond pas. Vérifie qu'aucune fenêtre de macOS n'attend ton accord." : "UTM a répondu : \(r.err)")
        }
        return r.out
    }

    /// Décompresse un fichier .xz sans le charger en mémoire.
    static func unxz(_ from: URL, to: URL) async throws {
        try await Task.detached {
            FileManager.default.createFile(atPath: to.path, contents: nil)
            let input = try FileHandle(forReadingFrom: from), output = try FileHandle(forWritingTo: to)
            defer { try? input.close(); try? output.close() }
            let f = try InputFilter(.decompress, using: .lzma, bufferCapacity: 1 << 20) { (n: Int) -> Data? in try Task.checkCancellation(); return try input.read(upToCount: n) }
            while let d = try f.readData(ofLength: 1 << 20), !d.isEmpty { try output.write(contentsOf: d) }
        }.value
    }

    static func sha256(_ u: URL) async throws -> String {
        try await Task.detached {
            let f = try FileHandle(forReadingFrom: u)
            defer { try? f.close() }
            var h = SHA256()
            while let d = try f.read(upToCount: 1 << 22), !d.isEmpty { h.update(data: d) }
            return h.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }
}

/// Téléchargement avec avancement, vérifié par son empreinte.
final class Download: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    struct Asset: Sendable { let url: URL; let sha256: String; let size: Int64 }
    private let progress: @Sendable (Double) -> Void
    private let target: URL
    private var done: CheckedContinuation<Void, Error>?
    private var moved: Error?

    private init(_ target: URL, _ progress: @escaping @Sendable (Double) -> Void) { self.target = target; self.progress = progress }

    static func fetch(_ a: Asset, to target: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        // Déjà téléchargé lors d'un essai précédent.
        if FileManager.default.fileExists(atPath: target.path), try await Tool.sha256(target) == a.sha256 { progress(1); return }
        try? FileManager.default.removeItem(at: target)
        let d = Download(target, progress)
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        let s = URLSession(configuration: c, delegate: d, delegateQueue: nil)
        defer { s.finishTasksAndInvalidate() }
        let t = s.downloadTask(with: a.url)
        try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { d.done = $0; t.resume() } } onCancel: { t.cancel() }
        guard try await Tool.sha256(target) == a.sha256 else {
            try? FileManager.default.removeItem(at: target)
            throw ToolError("Le fichier téléchargé est abîmé. Réessaie.")
        }
    }

    /// Fichier d'une version GitHub, avec l'empreinte publiée par GitHub.
    static func github(_ repo: String, tag: String?, name: String) async throws -> Asset {
        var q = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/\(tag.map { "tags/\($0)" } ?? "latest")")!)
        q.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (d, r): (Data, URLResponse)
        do { (d, r) = try await URLSession.shared.data(for: q) } catch { throw ToolError("Pas de connexion à GitHub. Vérifie Internet, puis réessaie.") }
        guard (r as? HTTPURLResponse)?.statusCode == 200, let a = try JSON(data: d)["assets"].array.first(where: { $0["name"].string == name }),
              let u = a["browser_download_url"].string.flatMap(URL.init), let h = a["digest"].string, h.hasPrefix("sha256:") else { throw ToolError("« \(name) » est introuvable sur GitHub pour l'instant. Réessaie plus tard.") }
        return Asset(url: u, sha256: String(h.dropFirst(7)), size: Int64(a["size"].double ?? 0))
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite t: Int64) { if t > 0 { progress(Double(w) / Double(t)) } }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo l: URL) {
        guard (t.response as? HTTPURLResponse)?.statusCode == 200 else { moved = ToolError("Le téléchargement a été refusé."); return }
        do { try FileManager.default.moveItem(at: l, to: target) } catch { moved = error }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        if let e = e ?? moved {
            let u = e as? URLError
            done?.resume(throwing: u?.code == .cancelled ? CancellationError() : u != nil ? ToolError("Le téléchargement s'est arrêté. Vérifie Internet, puis réessaie.") : e)
        } else { done?.resume() }
        done = nil
    }
}
#endif
