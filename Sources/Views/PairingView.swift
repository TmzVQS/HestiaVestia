import SwiftUI
import CoreImage.CIFilterBuiltins
#if os(iOS)
import AVFoundation
#endif

/// Affiche le code à scanner. Il ne vaut que tant que cet écran est ouvert, cinq minutes au plus.
struct PairingView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let explain: String
    let backend: any HABackend
    let local: URL
    let remote: URL?
    /// À la fermeture, une fois le code provisoire effacé.
    var done: () -> Void = {}
    @State private var image: CGImage?
    @State private var error: String?
    @State private var paired: String?
    @State private var round = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let paired {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 72)).foregroundStyle(.green).symbolEffect(.bounce, value: paired)
                    Text("\(paired) est connecté").font(.title2.weight(.semibold))
                    Button("Connecter un autre appareil") { round += 1 }.buttonStyle(.borderless)
                } else {
                    Text(explain).multilineTextAlignment(.center).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ZStack {
                        RoundedRectangle(cornerRadius: 28).fill(.white)
                        if let image { Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit().padding(18) }
                        else if let error { VStack(spacing: 12) { Text(error).font(.subheadline).foregroundStyle(.black).multilineTextAlignment(.center); Button("Nouveau code") { round += 1 }.buttonStyle(.borderedProminent) }.padding(20) }
                        else { ProgressView().tint(.black) }
                    }
                    .frame(width: 270, height: 270)
                    .accessibilityElement(children: .combine).accessibilityLabel(image == nil ? "Code en préparation" : "QR code de connexion")
                    Label("Montre-le seulement à la bonne personne : il donne accès à la maison.", systemImage: "lock.fill").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(26).frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(title).inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
        .sheetSize(460, 480)
        .task(id: round) { await run() }
        .onDisappear { Task { [backend, done] in await Pairing.clear(backend); done() } }
    }

    private func run() async {
        image = nil; error = nil; paired = nil
        do {
            let before = try await Pairing.paired(backend)
            let t = try await Pairing.issue(backend, local: local, remote: remote)
            image = Self.code(t.text)
            let end = Date().addingTimeInterval(300)
            while Date() < end {
                try await Task.sleep(for: .seconds(1.5))
                if let new = try? await Pairing.paired(backend).first(where: { before[$0.key] == nil }) {
                    await Pairing.clear(backend)
                    withAnimation { paired = new.value }
                    return
                }
            }
            await Pairing.clear(backend)
            image = nil; error = "Ce code a expiré."
        } catch is CancellationError {} catch { image = nil; self.error = error.localizedDescription }
    }

    static func code(_ s: String) -> CGImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(s.utf8); f.correctionLevel = "L"
        guard let o = f.outputImage?.transformed(by: .init(scaleX: 8, y: 8)) else { return nil }
        return CIContext().createCGImage(o, from: o.extent)
    }
}

#if os(iOS)
/// Lit le QR code de HestiaVestia avec l'appareil photo.
struct ScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let found: (Ticket) -> Void
    @State private var allowed: Bool?
    @State private var wrong = false
    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                switch allowed {
                case true?:
                    CameraReader { s in if let t = Ticket(text: s) { Haptic.tap(); found(t); dismiss() } else { wrong = true } }.ignoresSafeArea()
                    RoundedRectangle(cornerRadius: 34).stroke(.white.opacity(0.9), lineWidth: 4).frame(width: 250, height: 250)
                    VStack { Spacer(); Text(wrong ? "Ce n'est pas un code de HestiaVestia." : "Sur l'autre appareil : Réglages › Connecter un appareil").font(.subheadline.weight(.medium)).multilineTextAlignment(.center).padding(.horizontal, 20).padding(.vertical, 14).glass(.capsule).padding(30) }
                case false?:
                    ContentUnavailableView { Label("Appareil photo refusé", systemImage: "camera.fill") } description: { Text("Autorise-le pour lire le code, ou connecte-toi avec ton mot de passe.") } actions: { Button("Ouvrir les réglages") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }.buttonStyle(.borderedProminent) }.background(Color.canvas)
                case nil: ProgressView().tint(.white)
                }
            }
            .navigationTitle("Scanner le code").inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } } }
        }
        .task { allowed = await AVCaptureDevice.requestAccess(for: .video) }
    }
}

private struct CameraReader: UIViewRepresentable {
    let found: (String) -> Void
    func makeCoordinator() -> Reader { Reader(found) }
    func makeUIView(context: Context) -> Preview { let v = Preview(); context.coordinator.begin(v); return v }
    func updateUIView(_ v: Preview, context: Context) {}
    static func dismantleUIView(_ v: Preview, coordinator: Reader) { coordinator.end() }

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var video: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        /// Sur iPad, l'image doit suivre l'orientation de l'écran.
        var turn: AVCaptureDevice.RotationCoordinator?
        override func layoutSubviews() {
            super.layoutSubviews()
            if let a = turn?.videoRotationAngleForHorizonLevelPreview, let c = video.connection, c.isVideoRotationAngleSupported(a) { c.videoRotationAngle = a }
        }
    }

    final class Reader: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        private let session = AVCaptureSession(), queue = DispatchQueue(label: "logis.scanner"), found: (String) -> Void
        private var last = ""
        init(_ f: @escaping (String) -> Void) { found = f }
        func begin(_ v: Preview) {
            guard let d = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) ?? AVCaptureDevice.default(for: .video), let i = try? AVCaptureDeviceInput(device: d), session.canAddInput(i) else { return }
            session.addInput(i)
            let o = AVCaptureMetadataOutput()
            guard session.canAddOutput(o) else { return }
            session.addOutput(o)
            o.setMetadataObjectsDelegate(self, queue: .main)
            o.metadataObjectTypes = o.availableMetadataObjectTypes.contains(.qr) ? [.qr] : []
            v.video.session = session; v.video.videoGravity = .resizeAspectFill
            v.turn = .init(device: d, previewLayer: v.video)
            queue.async { [session] in session.startRunning() }
        }
        func end() { queue.async { [session] in session.stopRunning() } }
        func metadataOutput(_ o: AVCaptureMetadataOutput, didOutput m: [AVMetadataObject], from c: AVCaptureConnection) {
            guard let s = (m.first as? AVMetadataMachineReadableCodeObject)?.stringValue, s != last else { return }
            last = s; found(s)
        }
    }
}
#endif

/// Tout ce qui est connecté à ton compte, avec de quoi couper un appareil perdu.
struct SessionsView: View {
    @Environment(Home.self) private var home
    struct Item: Identifiable { let id: String; let name: String; let used: Date?; let current: Bool; let app: Bool }
    @State private var list: [Item]?
    @State private var removing: Item?
    var body: some View {
        Form {
            if let list {
                Section {
                    ForEach(list) { x in
                        HStack(spacing: 14) {
                            Image(systemName: x.app ? "iphone.gen3" : "globe").foregroundStyle(.tint).frame(width: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(x.name)
                                Text(x.current ? "Cet appareil" : x.used.map { "Utilisé \($0.formatted(.relative(presentation: .named).locale(Labels.fr)))" } ?? "Jamais utilisé").font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !x.current { Button("Déconnecter", role: .destructive) { removing = x }.buttonStyle(.borderless) }
                        }
                    }
                } footer: { Text("« Connexion par mot de passe » : HestiaVestia ou le site de Home Assistant, ouverts avec ton identifiant.") }
            } else { ProgressView().frame(maxWidth: .infinity) }
        }
        .formStyle(.grouped).navigationTitle("Appareils connectés").inlineTitle()
        .task { await load() }
        .confirmationDialog("Déconnecter « \(removing?.name ?? "") » ?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Déconnecter", role: .destructive) {
                guard let x = removing else { return }
                home.perform("Appareil déconnecté") { _ = try await home.backend.send("auth/delete_refresh_token", ["refresh_token_id": .string(x.id)]); await load() }
            }
        } message: { Text("Il devra se reconnecter pour accéder à la maison.") }
    }
    private func load() async {
        guard let r = try? await home.backend.send("auth/refresh_tokens").array else { list = []; return }
        list = r.compactMap { x -> Item? in
            guard let id = x["id"].string, !x["client_name"].text.hasPrefix(Pairing.temporary) else { return nil }
            let n = x["client_name"].string ?? "", app = n.hasPrefix(Pairing.device)
            return Item(id: id, name: app ? String(n.dropFirst(Pairing.device.count).prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces) : n.isEmpty ? "Connexion par mot de passe" : n,
                        used: Dates.parse(x["last_used_at"].string), current: x["is_current"].bool == true, app: app)
        }.sorted { ($0.current ? 0 : 1, -($0.used ?? .distantPast).timeIntervalSince1970) < ($1.current ? 0 : 1, -($1.used ?? .distantPast).timeIntervalSince1970) }
    }
}
