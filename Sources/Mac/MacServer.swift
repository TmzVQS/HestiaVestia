#if os(macOS)
import AppKit
import Security
import ServiceManagement
import SystemConfiguration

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
            case .permission: "Autoriser HestiaVestia à piloter UTM"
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
    /// Ce que HestiaVestia est en train de corriger, affiché sous l'étape.
    private(set) var note: String?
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
        if !hosted, let f = Self.free, f < 20_000_000_000 { return "Il faut au moins 20 Go libres sur le disque. Il en reste \(f.formatted(.byteCount(style: .file)))." }
        return nil
    }

    private static var free: Int64? { (try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage }

    /// Le serveur commence petit, mais son disque peut grandir jusqu'à 32 Go : un disque de Mac plein l'abîmerait.
    var tight: String? {
        guard blocker == nil, !hosted, let f = Self.free, f < 40_000_000_000 else { return nil }
        return "Ça suffit pour commencer, mais garde de la place : avec le temps, le serveur peut prendre jusqu'à 32 Go. Il reste \(f.formatted(.byteCount(style: .file))) sur ce Mac."
    }

    // MARK: Installation

    func start() {
        guard work == nil else { return }
        error = nil; address = nil; progress = nil; note = nil
        let awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: "Installation de Home Assistant")
        work = Task {
            defer { ProcessInfo.processInfo.endActivity(awake); work = nil }
            do { try await install() } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
    func cancel() { work?.cancel(); step = nil; error = nil; note = nil }

    private func enter(_ s: Step) throws { try Task.checkCancellation(); step = s; progress = nil; note = nil }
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
            guard Self.cards().first != nil else { throw Self.offline }
            try enter(.image)
            let disk = try await image()
            try enter(.machine)
            let cores = min(4, max(2, ProcessInfo.processInfo.processorCount / 2)), memory = ProcessInfo.processInfo.physicalMemory >= 16 << 30 ? 4096 : 2048
            guard let card = Self.cards().first else { throw Self.offline }
            vm = try await Tool.script(Script.create, [Self.vmName, disk.path, card.name, String(cores), String(memory)], limit: 600, stoppable: false)
            // UTM a copié le disque.
            try? FileManager.default.removeItem(at: folder)
        }
        guard let vm, !vm.isEmpty else { throw ToolError("UTM n'a pas créé la machine.") }
        vmID = vm
        try enter(.start)
        // La surveillance est peut-être déjà en train de le changer de réseau.
        while ServerKeeper.shared.moving { try await Task.sleep(for: .seconds(1)) }
        try await plugIn(vm)
        if ["stopped", "paused"].contains(try await Tool.script(Script.status, [vm], limit: 60)) { _ = try await Tool.script(Script.start, [vm]) }
        let ip = try await findAddress(vm)
        try enter(.install)
        try await waitReady(ip)
        ServerKeeper.shared.begin()
        ServerKeeper.shared.openAtLogin = true
    }

    private static let offline = ToolError("Ce Mac n'est relié à aucune box. Connecte-le au Wi-Fi ou en Ethernet, puis réessaie.")

    /// La carte à utiliser si celle du serveur ne mène plus à la box, sinon rien.
    func betterCard(_ vm: String) async throws -> Card? {
        let read = try await Tool.script(Script.network, [vm], limit: 60).split(separator: "\n", omittingEmptySubsequences: false).map(String.init), cards = Self.cards()
        guard read.count == 2, read[0] == "bridged", !["", "missing value"].contains(read[1]), !cards.contains(where: { $0.name == read[1] }) else { return nil }
        return cards.first
    }

    /// Remet le serveur sur la bonne carte réseau : l'ancienne peut être débranchée, ou n'avoir jamais mené à la box.
    private func plugIn(_ vm: String) async throws {
        guard !Self.cards().isEmpty else { throw Self.offline }
        guard let card = try await betterCard(vm) else { return }
        note = "Il était branché sur une prise sans box. HestiaVestia le passe sur \(card.wifi ? "le Wi-Fi" : "l'Ethernet")…"
        try await move(vm, to: card)
    }

    func move(_ vm: String, to card: Card) async throws {
        let end = Date().addingTimeInterval(150)
        var asked = Date.distantPast
        while try await Tool.script(Script.status, [vm], limit: 60) != "stopped" {
            guard Date() < end else { throw ToolError("Le serveur doit s'éteindre pour changer de réseau, et il ne répond pas. Éteins « \(Self.vmName) » dans UTM, puis réessaie.") }
            if Date().timeIntervalSince(asked) > 20 {
                asked = Date()
                // Home Assistant OS ignore le bouton d'alimentation d'UTM : on l'éteint proprement de l'intérieur.
                // Pendant son démarrage il n'écoute pas encore, d'où les nouveaux essais.
                do { _ = try await Tool.script(Script.powerOff, [vm], limit: 15) } catch let e as ToolError {
                    if e.denied { throw e }
                    _ = try? await Tool.script(Script.stop, [vm], limit: 15)
                }
            }
            try await Task.sleep(for: .seconds(1))
        }
        _ = try await Tool.script(Script.move, [vm, card.name], limit: 60, stoppable: false)
    }

    private func findAddress(_ vm: String) async throws -> URL {
        // Une vraie durée, et non un nombre d'essais : chaque question peut elle-même attendre.
        let start = Date()
        var answered: Date?, last: Error?
        while Date().timeIntervalSince(start) < 300 {
            do {
                if let u = Self.url(try await Tool.script(Script.address, [vm], limit: 15)) { return u }
                if answered == nil { answered = Date() }
            } catch let e as ToolError {
                if e.denied { throw e }
                last = e
            }
            // Il a démarré, mais la box ne lui a rien donné.
            if let answered, Date().timeIntervalSince(answered) > 90 { break }
            try await Task.sleep(for: .seconds(2))
        }
        if answered != nil { throw noAddress() }
        throw ToolError("Le serveur n'a pas fini de démarrer au bout de 5 minutes. Réessaie ; si ça recommence, regarde sa fenêtre dans UTM." + (last.map { " (\($0.localizedDescription))" } ?? ""))
    }

    private func noAddress() -> ToolError {
        let wifi = Self.cards().first?.wifi == true
        return ToolError("Le serveur tourne, mais ta box ne lui a pas donné d'adresse." + (Self.vpn ? " Un VPN est actif sur ce Mac : coupe-le, puis réessaie." : wifi ? " Redémarre la box, puis réessaie. Un Wi-Fi « invité » ou d'hôtel refuse souvent un appareil de plus." : " Redémarre la box, puis réessaie."))
    }

    private func waitReady(_ base: URL) async throws {
        let end = Date().addingTimeInterval(3600)
        var trouble = 0, heard = Date()
        while Date() < end {
            try Task.checkCancellation()
            let phase = await HASetup(base: base).phase()
            if phase != .silent { heard = Date() }
            switch phase {
            case .needsAccount(let u): address = u; needsAccount = true; return
            case .ready(let u): address = u; needsAccount = false; return
            case .installing(let p): progress = p; trouble = 0
            // Le superviseur réessaie seul : on n'abandonne qu'après cinq minutes.
            case .problem(let t): trouble += 1; if trouble > 100 { throw ToolError(t) }
            case .silent:
                if Date().timeIntervalSince(heard) > 600 { throw ToolError("Le serveur a l'adresse \(base.host() ?? ""), mais ce Mac n'arrive pas à le joindre." + (Self.vpn ? " Un VPN est actif : coupe-le ou autorise-lui le réseau local, puis réessaie." : " Réessaie dans quelques minutes.")) }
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

    nonisolated static func url(_ list: String) -> URL? { usableIP(list).flatMap { HAAddress.parse("http://\($0):80") }.flatMap(HAAddress.origin) }

    /// Le serveur liste aussi ses réseaux internes, injoignables depuis la maison.
    nonisolated static func usableIP(_ list: String) -> String? {
        list.split(whereSeparator: \.isWhitespace).map(String.init).first { ip in
            let p = ip.split(separator: ".").compactMap { UInt8($0) }
            guard p.count == 4, ip.filter({ $0 == "." }).count == 3 else { return false }
            return !(p[0] == 0 || p[0] == 127 || p[0] >= 224 || (p[0] == 169 && p[1] == 254) || (p[0] == 172 && p[1] == 30 && [32, 33, 232, 233].contains(p[2])))
        }
    }

    struct Card: Equatable, Sendable { let name: String; let wifi: Bool }
    struct Link: Equatable, Sendable { let service: String; let name: String; let addresses: [String]; let router: String? }

    /// Les cartes réseau reliées à une box, dans l'ordre de préférence de macOS.
    /// Un VPN ne compte pas, une prise branchée mais sans box non plus : elle n'a qu'une adresse 169.254.
    nonisolated static func usable(_ links: [Link], order: [String]) -> [String] {
        links.filter { l in
            guard l.name.wholeMatch(of: /en\d+/) != nil, let r = l.router, !r.isEmpty else { return false }
            return l.addresses.contains { !$0.hasPrefix("169.254.") && $0 != r }
        }
        .sorted { a, b in
            let x = order.firstIndex(of: a.service) ?? .max, y = order.firstIndex(of: b.service) ?? .max
            return x == y ? a.name.localizedStandardCompare(b.name) == .orderedAscending : x < y
        }
        .map(\.name)
    }

    nonisolated static func cards() -> [Card] {
        guard let store = SCDynamicStoreCreate(nil, "HestiaVestia" as CFString, nil, nil) else { return [] }
        let all = SCDynamicStoreCopyMultiple(store, nil, ["State:/Network/Service/[^/]+/IPv4"] as CFArray) as? [String: [String: Any]] ?? [:]
        let links = all.compactMap { k, v -> Link? in
            let p = k.split(separator: "/")
            guard p.count == 5, let n = v["InterfaceName"] as? String else { return nil }
            return Link(service: String(p[3]), name: n, addresses: v["Addresses"] as? [String] ?? [], router: v["Router"] as? String)
        }
        let order = (SCDynamicStoreCopyValue(store, "Setup:/Network/Global/IPv4" as CFString) as? [String: Any])?["ServiceOrder"] as? [String] ?? []
        let radio = Set((SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []).filter { SCNetworkInterfaceGetInterfaceType($0) == kSCNetworkInterfaceTypeIEEE80211 }.compactMap { SCNetworkInterfaceGetBSDName($0) as String? })
        return usable(links, order: order).map { Card(name: $0, wifi: radio.contains($0)) }
    }

    nonisolated static var vpn: Bool {
        guard let store = SCDynamicStoreCreate(nil, "HestiaVestia" as CFString, nil, nil), let g = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any] else { return false }
        return ["utun", "ppp", "ipsec"].contains { (g["PrimaryInterface"] as? String)?.hasPrefix($0) == true }
    }

    enum Script {
        static let app = "tell application id \"com.utmapp.UTM\""
        static let exists = "on run {vmId}\n\(app)\nreturn exists virtual machine id vmId\nend tell\nend run"
        static let find = "on run {vmName}\n\(app)\nif exists virtual machine named vmName then return id of virtual machine named vmName\nreturn \"\"\nend tell\nend run"
        static let status = "on run {vmId}\n\(app)\nreturn (status of virtual machine id vmId) as text\nend tell\nend run"
        static let start = "on run {vmId}\n\(app)\nstart virtual machine id vmId\nend tell\nend run"
        static let stop = "on run {vmId}\n\(app)\nstop virtual machine id vmId by request\nend tell\nend run"
        static let powerOff = "on run {vmId}\n\(app)\nexecute of virtual machine id vmId at \"/bin/systemctl\" with arguments {\"poweroff\"}\nend tell\nend run"
        static let network = """
        on run {vmId}
        \(app)
        -- En deux temps : UTM refuse de lire un réglage à l'intérieur d'un autre.
        set c to configuration of virtual machine id vmId
        set l to network interfaces of c
        if (count of l) is 0 then return ""
        set n to item 1 of l
        return ((mode of n) as text) & linefeed & (host interface of n)
        end tell
        end run
        """
        static let move = """
        on run {vmId, card}
        \(app)
        set vm to virtual machine id vmId
        set c to configuration of vm
        set l to network interfaces of c
        set host interface of item 1 of l to card
        set network interfaces of c to l
        update configuration of vm with c
        end tell
        end run
        """
        static let address = "on run {vmId}\n\(app)\nset l to query ip virtual machine id vmId\nset AppleScript's text item delimiters to linefeed\nreturn l as text\nend tell\nend run"
        /// Repris de l'installateur officiel de Home Assistant (Apache 2.0) : UEFI, accélération matérielle, réseau partagé avec la maison.
        static let create = """
        on run {vmName, imagePath, hostInterface, cpuCores, memorySize}
        set imageFile to POSIX file imagePath
        \(app)
        set vmConfig to {name:vmName, notes:"Créé par HestiaVestia", architecture:"aarch64", cpu cores:(cpuCores as integer), memory:(memorySize as integer), hypervisor:true, uefi:true, drives:{{interface:VirtIO, source:imageFile}}, network interfaces:{{mode:bridged, host interface:hostInterface}}}
        set vm to make new virtual machine with properties {backend:qemu, configuration:vmConfig}
        return id of vm
        end tell
        end run
        """
    }
}

/// Tant que HestiaVestia est ouverte : le Mac ne se met pas en veille et le serveur est relancé s'il s'arrête.
@MainActor @Observable
final class ServerKeeper {
    static let shared = ServerKeeper()
    enum State: Equatable { case unknown, running, starting, failed(String) }
    private(set) var state = State.unknown
    @ObservationIgnored private var awake: NSObjectProtocol?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var unplugged = 0
    @ObservationIgnored private(set) var moving = false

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
        // L'installation éteint et rallume elle-même le serveur.
        if MacServer.shared.isRunning { return }
        do {
            try await MacServer.wakeUTM()
            let s = try await Tool.script(MacServer.Script.status, [vm], limit: 60)
            if s == "stopped" { state = .starting; _ = try await Tool.script(MacServer.Script.start, [vm]); state = .running } else if s == "started" { try await followNetwork(vm) } else { state = .starting }
        } catch { state = .failed(error.localizedDescription) }
    }

    /// Le Mac est passé de l'Ethernet au Wi-Fi, ou l'inverse : le serveur suit, après deux vérifications de suite.
    private func followNetwork(_ vm: String) async throws {
        guard let card = try? await MacServer.shared.betterCard(vm) else { unplugged = 0; state = .running; return }
        unplugged += 1
        guard unplugged >= 2, !MacServer.shared.isRunning else { return }
        unplugged = 0; state = .starting; moving = true
        defer { moving = false }
        try await MacServer.shared.move(vm, to: card)
        _ = try await Tool.script(MacServer.Script.start, [vm])
        state = .running
    }
}
#endif
