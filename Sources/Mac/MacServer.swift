#if os(macOS)
import AppKit
import Security
import ServiceManagement

/// Installe Home Assistant sur ce Mac, dans une machine virtuelle UTM, avec les mêmes réglages que l'installateur officiel.
@MainActor @Observable
final class MacServer {
    static let shared = MacServer()

    enum Step: Int, CaseIterable, Identifiable {
        case utm, permission, image, machine, start, install
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .utm: "Installer UTM"
            case .permission: "Autoriser Logis à piloter UTM"
            case .image: "Télécharger Home Assistant"
            case .machine: "Créer le serveur"
            case .start: "Le démarrer"
            case .install: "Laisser Home Assistant s'installer"
            }
        }
        var detail: String {
            switch self {
            case .utm: "L'app gratuite qui fait tourner le serveur (300 Mo)."
            case .permission: "macOS va te demander : réponds « Autoriser »."
            case .image: "La version stable officielle (350 Mo)."
            case .machine: "4 Go au départ, 32 Go au plus."
            case .start: "Le serveur demande une adresse à ta box."
            case .install: "De 2 à 20 minutes selon ta connexion."
            }
        }
    }

    private(set) var step: Step?
    private(set) var progress: Double?
    private(set) var error: String?
    private(set) var address: URL?
    private(set) var needsAccount = false
    @ObservationIgnored private var work: Task<Void, Never>?

    /// La machine créée sur ce Mac.
    private(set) var vmID: String? { didSet { UserDefaults.standard.set(vmID, forKey: "server.vm") } }
    var hosted: Bool { vmID != nil }
    var isRunning: Bool { work != nil }
    var isDone: Bool { address != nil }

    private static let vmName = "Home Assistant"
    nonisolated static let bundle = "com.utmapp.UTM"

    private init() { vmID = UserDefaults.standard.string(forKey: "server.vm") }

    // MARK: Avant de commencer

    /// Ce qui empêche l'installation sur ce Mac.
    var blocker: String? {
        var arm: Int32 = 0, n = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.optional.arm64", &arm, &n, nil, 0) == 0, arm == 1 else { return "Ce Mac a un processeur Intel. Home Assistant demande ici un Mac à puce Apple, ou un petit boîtier dédié." }
        if ProcessInfo.processInfo.physicalMemory < 8 << 30 { return "Ce Mac n'a pas assez de mémoire (8 Go au minimum)." }
        let free = (try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        if !hosted, free < 40_000_000_000 { return "Il faut 40 Go libres sur le disque. Il en reste \(free.formatted(.byteCount(style: .file)))." }
        return nil
    }

    // MARK: Installation

    func start() {
        guard work == nil else { return }
        error = nil; address = nil; progress = nil
        let awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: "Installation de Home Assistant")
        work = Task {
            defer { ProcessInfo.processInfo.endActivity(awake); work = nil }
            do { try await install() } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
    func cancel() { work?.cancel(); step = nil; error = nil }

    private func enter(_ s: Step) throws { try Task.checkCancellation(); step = s; progress = nil }
    private func report() -> @Sendable (Double) -> Void { { p in Task { @MainActor in self.progress = p } } }

    private var folder: URL {
        get throws {
            let u = URL.cachesDirectory.appending(path: "Logis/Serveur", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            return u
        }
    }

    private func install() async throws {
        if let b = blocker { throw ToolError(b) }
        try enter(.utm)
        if Self.utm == nil { try await installUTM() }
        try enter(.permission)
        try await Self.wakeUTM()
        _ = try await Tool.script("tell application id \"\(Self.bundle)\" to count virtual machines")
        // Une machine déjà créée (essai précédent, installateur officiel) est reprise telle quelle.
        var vm = vmID
        if let v = vm, try await Tool.script(Script.exists, [v]) != "true" { vm = nil }
        if vm == nil { let v = try await Tool.script(Script.find, [Self.vmName]); vm = v.isEmpty ? nil : v }
        if vm == nil {
            try enter(.image)
            let disk = try await image()
            try enter(.machine)
            let cores = min(4, max(2, ProcessInfo.processInfo.processorCount / 2)), memory = ProcessInfo.processInfo.physicalMemory >= 16 << 30 ? 4096 : 2048
            vm = try await Tool.script(Script.create, [Self.vmName, disk.path, await Self.interface().name, String(cores), String(memory)], limit: 600)
            // UTM a copié le disque.
            try? FileManager.default.removeItem(at: folder)
        }
        guard let vm, !vm.isEmpty else { throw ToolError("UTM n'a pas créé la machine.") }
        vmID = vm
        try enter(.start)
        if try await Tool.script(Script.status, [vm]) != "started" { _ = try await Tool.script(Script.start, [vm]) }
        let ip = try await findAddress(vm)
        try enter(.install)
        try await waitReady(ip)
        ServerKeeper.shared.begin()
        ServerKeeper.shared.openAtLogin = true
    }

    private func findAddress(_ vm: String) async throws -> URL {
        for _ in 0..<150 {
            try Task.checkCancellation()
            if let u = await Self.address(of: vm) { return u }
            try await Task.sleep(for: .seconds(2))
        }
        let wifi = await Self.interface().wifi
        throw ToolError("Le serveur tourne, mais ta box ne lui a pas donné d'adresse." + (wifi ? " Ce Mac est en Wi-Fi : branche-le en Ethernet, puis réessaie." : " Redémarre la box, puis réessaie."))
    }

    private func waitReady(_ base: URL) async throws {
        let end = Date().addingTimeInterval(3600)
        var trouble = 0
        while Date() < end {
            try Task.checkCancellation()
            switch await HASetup(base: base).phase() {
            case .needsAccount(let u): address = u; needsAccount = true; return
            case .ready(let u): address = u; needsAccount = false; return
            case .installing(let p): progress = p; trouble = 0
            // Le superviseur réessaie seul : on n'abandonne qu'après cinq minutes.
            case .problem(let t): trouble += 1; if trouble > 100 { throw ToolError(t) }
            case .silent: break
            }
            try await Task.sleep(for: .seconds(3))
        }
        throw ToolError("L'installation dure plus d'une heure. Laisse le Mac allumé, puis réessaie : elle reprendra où elle en était.")
    }

    private func image() async throws -> URL {
        let (d, _) = try await URLSession.shared.data(from: URL(string: "https://version.home-assistant.io/stable.json")!)
        guard let v = try JSON(data: d)["hassos"]["generic-aarch64"].string else { throw ToolError("La version de Home Assistant n'a pas pu être lue.") }
        let name = "haos_generic-aarch64-\(v).qcow2", packed = try folder.appending(path: name + ".xz"), disk = try folder.appending(path: name)
        try await Download.fetch(try await Download.github("home-assistant/operating-system", tag: v, name: name + ".xz"), to: packed, progress: report())
        progress = nil
        try await Tool.unxz(packed, to: disk)
        return disk
    }

    // MARK: UTM

    nonisolated static var utm: URL? {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundle).first { !$0.path.contains("/.Trash") && !$0.path.hasPrefix("/Volumes/") && FileManager.default.fileExists(atPath: $0.appending(path: "Contents/Info.plist").path) }
    }

    /// Lance UTM caché, sans prendre le devant de l'écran.
    static func wakeUTM() async throws {
        guard let u = utm else { throw ToolError("UTM n'est plus installé.") }
        if !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty { return }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false; c.hides = true
        _ = try await NSWorkspace.shared.openApplication(at: u, configuration: c)
        try await Task.sleep(for: .seconds(2))
    }

    private func installUTM() async throws {
        let dmg = try folder.appending(path: "UTM.dmg")
        try await Download.fetch(try await Download.github("utmapp/UTM", tag: nil, name: "UTM.dmg"), to: dmg, progress: report())
        progress = nil
        let mount = FileManager.default.temporaryDirectory.appending(path: "logis-utm-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        guard try await Tool.run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-mountpoint", mount.path, dmg.path]).code == 0 else { throw ToolError("L'image disque d'UTM ne s'ouvre pas.") }
        let source = mount.appending(path: "UTM.app")
        var failure: Error?
        do {
            try await Task.detached { try Self.verify(source) }.value
            let shared = URL(filePath: "/Applications", directoryHint: .isDirectory)
            let place = FileManager.default.isWritableFile(atPath: shared.path) ? shared : FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            guard try await Tool.run("/usr/bin/ditto", [source.path, place.appending(path: "UTM.app").path], limit: 600).code == 0 else { throw ToolError("UTM n'a pas pu être copié dans Applications.") }
            NSWorkspace.shared.noteFileSystemChanged(place.path)
            _ = try? await Tool.run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", [place.appending(path: "UTM.app").path])
        } catch { failure = error }
        _ = try? await Tool.run("/usr/bin/hdiutil", ["detach", mount.path])
        // Gardé après un échec : pas besoin de retélécharger 300 Mo pour réessayer.
        if let failure { throw failure }
        try? FileManager.default.removeItem(at: dmg)
    }

    /// N'accepte qu'une app intacte, signée par l'éditeur d'UTM avec son certificat Apple.
    /// L'exigence « notarized » n'est pas posée : le ticket d'Apple n'est pas joint à l'app, donc la réponse dépend du Mac et du réseau.
    /// Le fichier téléchargé a déjà été comparé à l'empreinte publiée par GitHub.
    nonisolated static func verify(_ app: URL) throws {
        var code: SecStaticCode?, rule: SecRequirement?
        let text = "anchor apple generic and identifier \"\(bundle)\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"WDNLXAD4W8\""
        var s = SecStaticCodeCreateWithPath(app as CFURL, [], &code)
        if s == errSecSuccess { s = SecRequirementCreateWithString(text as CFString, [], &rule) }
        if s == errSecSuccess, let code { s = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode), rule) }
        guard s == errSecSuccess else {
            let why = SecCopyErrorMessageString(s, nil) as String? ?? ""
            throw ToolError("La signature d'UTM n'est pas celle attendue. Rien n'a été installé. Tu peux installer UTM toi-même depuis mac.getutm.app, puis réessayer. (\(s) \(why))")
        }
    }

    // MARK: Réseau

    nonisolated static func address(of vm: String) async -> URL? {
        guard let out = try? await Tool.script(Script.address, [vm], limit: 20) else { return nil }
        return usableIP(out).flatMap { HAAddress.parse("http://\($0):80") }.flatMap(HAAddress.origin)
    }

    /// Le serveur liste aussi ses réseaux internes, injoignables depuis la maison.
    nonisolated static func usableIP(_ list: String) -> String? {
        list.split(whereSeparator: \.isWhitespace).map(String.init).first { ip in
            let p = ip.split(separator: ".").compactMap { UInt8($0) }
            guard p.count == 4, ip.filter({ $0 == "." }).count == 3 else { return false }
            return !(p[0] == 0 || p[0] == 127 || p[0] >= 224 || (p[0] == 169 && p[1] == 254) || (p[0] == 172 && p[1] == 30 && [32, 33, 232, 233].contains(p[2])))
        }
    }

    /// La carte réseau à partager : celle qui mène à Internet, jamais un VPN.
    nonisolated static func interface() async -> (name: String, wifi: Bool) {
        func out(_ p: String, _ a: [String]) async -> String { (try? await Tool.run(p, a, limit: 10))?.out ?? "" }
        let route = await out("/sbin/route", ["-n", "get", "default"]), order = await out("/usr/sbin/networksetup", ["-listnetworkserviceorder"]), ports = await out("/usr/sbin/networksetup", ["-listallhardwareports"])
        var name = pick(route: route, order: "") { _ in false }
        if name == nil {
            for d in devices(order) where !(await out("/usr/sbin/ipconfig", ["getifaddr", d])).isEmpty { name = d; break }
        }
        let n = name ?? "en0"
        return (n, ports.contains(try! Regex("Hardware Port: (Wi-Fi|AirPort)\\s+Device: \(n)\\b")))
    }
    nonisolated static func devices(_ order: String) -> [String] { order.matches(of: /Device: (en\d+)\)/).map { String($0.1) } }
    nonisolated static func pick(route: String, order: String, up: (String) -> Bool) -> String? {
        route.firstMatch(of: /interface: (en\d+)\b/).map { String($0.1) } ?? devices(order).first(where: up)
    }

    enum Script {
        static let app = "tell application id \"com.utmapp.UTM\""
        static let exists = "on run {vmId}\n\(app)\nreturn exists virtual machine id vmId\nend tell\nend run"
        static let find = "on run {vmName}\n\(app)\nif exists virtual machine named vmName then return id of virtual machine named vmName\nreturn \"\"\nend tell\nend run"
        static let status = "on run {vmId}\n\(app)\nreturn (status of virtual machine id vmId) as text\nend tell\nend run"
        static let start = "on run {vmId}\n\(app)\nstart virtual machine id vmId\nend tell\nend run"
        static let address = "on run {vmId}\n\(app)\nset l to query ip virtual machine id vmId\nset AppleScript's text item delimiters to linefeed\nreturn l as text\nend tell\nend run"
        /// Repris de l'installateur officiel de Home Assistant (Apache 2.0) : UEFI, accélération matérielle, réseau partagé avec la maison.
        static let create = """
        on run {vmName, imagePath, hostInterface, cpuCores, memorySize}
        set imageFile to POSIX file imagePath
        \(app)
        set vmConfig to {name:vmName, notes:"Créé par Logis", architecture:"aarch64", cpu cores:(cpuCores as integer), memory:(memorySize as integer), hypervisor:true, uefi:true, drives:{{interface:VirtIO, source:imageFile}}, network interfaces:{{mode:bridged, host interface:hostInterface}}}
        set vm to make new virtual machine with properties {backend:qemu, configuration:vmConfig}
        return id of vm
        end tell
        end run
        """
    }
}

/// Tant que Logis est ouverte : le Mac ne se met pas en veille et le serveur est relancé s'il s'arrête.
@MainActor @Observable
final class ServerKeeper {
    static let shared = ServerKeeper()
    enum State: Equatable { case unknown, running, starting, failed(String) }
    private(set) var state = State.unknown
    @ObservationIgnored private var awake: NSObjectProtocol?
    @ObservationIgnored private var loop: Task<Void, Never>?

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "server.keep") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "server.keep"); if newValue { begin() } else { end() } }
    }

    var openAtLogin: Bool {
        get { access(keyPath: \.openAtLogin); return SMAppService.mainApp.status == .enabled }
        set { withMutation(keyPath: \.openAtLogin) { try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } }
    }

    func begin() {
        guard enabled, loop == nil, let vm = MacServer.shared.vmID else { return }
        awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled], reason: "Le serveur de la maison tourne sur ce Mac")
        loop = Task { while !Task.isCancelled { await check(vm); try? await Task.sleep(for: .seconds(120)) } }
    }

    private func end() {
        loop?.cancel(); loop = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil; state = .unknown
    }

    private func check(_ vm: String) async {
        do {
            try await MacServer.wakeUTM()
            let s = try await Tool.script(MacServer.Script.status, [vm], limit: 60)
            if s == "stopped" { state = .starting; _ = try await Tool.script(MacServer.Script.start, [vm]) } else if s == "started" { state = .running } else { state = .starting }
        } catch { state = .failed(error.localizedDescription) }
    }
}
#endif
