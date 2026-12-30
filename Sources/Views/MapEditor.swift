import SwiftUI

/// Le cadre ou le trait que l'on place : on glisse le milieu pour le déplacer, un bout ou un coin pour le régler.
struct DraftHandles: View {
    @Binding var draft: MapDraft
    let k: Double
    let size: CGSize
    let tint: Color
    @State private var start: MapDraft?

    var body: some View {
        let a = at(draft.a), b = at(draft.b), r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        ZStack(alignment: .topLeading) {
            if draft.shape == .line {
                Path { $0.move(to: a); $0.addLine(to: b) }.stroke(tint, style: .init(lineWidth: 5, lineCap: .round)).allowsHitTesting(false)
                Circle().fill(tint.opacity(0.35)).frame(width: 34, height: 34).frame(width: 48, height: 48).contentShape(.circle).position(x: r.midX, y: r.midY).highPriorityGesture(drag { s, d in shift(s, d) })
                knob(a) { s, d in MapDraft(shape: .line, a: clamp(s.a, d), b: s.b) }
                knob(b) { s, d in MapDraft(shape: .line, a: s.a, b: clamp(s.b, d)) }
            } else {
                Rectangle().fill(tint.opacity(0.28)).strokeBorder(tint, lineWidth: 3).contentShape(.rect)
                    .frame(width: max(r.width, 1), height: max(r.height, 1)).position(x: r.midX, y: r.midY).highPriorityGesture(drag { s, d in shift(s, d) })
                knob(a) { s, d in MapDraft(shape: .frame, a: clamp(s.a, d), b: s.b) }
                knob(b) { s, d in MapDraft(shape: .frame, a: s.a, b: clamp(s.b, d)) }
                knob(CGPoint(x: b.x, y: a.y)) { s, d in let p = clamp(CGPoint(x: s.b.x, y: s.a.y), d); return MapDraft(shape: .frame, a: CGPoint(x: s.a.x, y: p.y), b: CGPoint(x: p.x, y: s.b.y)) }
                knob(CGPoint(x: a.x, y: b.y)) { s, d in let p = clamp(CGPoint(x: s.a.x, y: s.b.y), d); return MapDraft(shape: .frame, a: CGPoint(x: p.x, y: s.a.y), b: CGPoint(x: s.b.x, y: p.y)) }
            }
        }
        .accessibilityElement().accessibilityLabel(draft.shape == .line ? "Trait à placer" : "Cadre à placer")
    }

    private func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * k, y: p.y * k) }
    private func clamp(_ p: CGPoint, _ d: CGSize) -> CGPoint { CGPoint(x: min(max(p.x + d.width, 0), size.width), y: min(max(p.y + d.height, 0), size.height)) }
    private func shift(_ s: MapDraft, _ d: CGSize) -> MapDraft {
        let r = s.rect, dx = min(max(d.width, -r.minX), size.width - r.maxX), dy = min(max(d.height, -r.minY), size.height - r.maxY)
        return MapDraft(shape: s.shape, a: CGPoint(x: s.a.x + dx, y: s.a.y + dy), b: CGPoint(x: s.b.x + dx, y: s.b.y + dy))
    }
    private func drag(_ apply: @escaping (MapDraft, CGSize) -> MapDraft) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { g in
            if start == nil { start = draft }
            draft = apply(start ?? draft, CGSize(width: g.translation.width / k, height: g.translation.height / k))
        }.onEnded { _ in start = nil }
    }
    private func knob(_ p: CGPoint, _ apply: @escaping (MapDraft, CGSize) -> MapDraft) -> some View {
        Circle().fill(.white).stroke(tint, lineWidth: 3).frame(width: 20, height: 20).shadow(color: .black.opacity(0.3), radius: 2)
            .frame(width: 44, height: 44).contentShape(.circle).position(p).highPriorityGesture(drag(apply))
    }
}

/// Une carte vient d'être refaite et la mémoire du robot est pleine : à la personne de choisir.
struct NewMapChoice: View {
    @Environment(Home.self) private var home
    let device: Device
    @State private var asking = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Une nouvelle carte est prête", systemImage: "map.fill").font(.headline)
            Text("Le robot attend ton choix pour l'enregistrer.").font(.subheadline).foregroundStyle(.secondary)
            HStack {
                if home.canRobot("replace_temporary_map") { Button("Remplacer l'ancienne") { asking = true }.buttonStyle(.borderedProminent).tint(.robot) }
                Button("Garder l'ancienne") { home.perform("La nouvelle carte est oubliée.") { try await home.robot(device, "discard_temporary_map") } }.buttonStyle(.bordered)
            }
        }
        .confirmationDialog("Remplacer la carte actuelle ?", isPresented: $asking, titleVisibility: .visible) {
            Button("Remplacer", role: .destructive) { home.perform("La nouvelle carte est enregistrée.") { try await home.robot(device, "replace_temporary_map", device.dreame("selected_map")?["map_id"].int.map { ["map_id": JSON($0)] } ?? [:]) } }
        } message: { Text("Les noms des pièces, leurs réglages et les zones interdites de l'ancienne carte seront à refaire.") }
    }
}

/// Corriger la carte du robot, une chose à la fois.
struct MapEditor: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let device: Device
    enum Task: String, Identifiable, CaseIterable {
        case rename, merge, split, noGo, noMop, wall
        var id: String { rawValue }
        var title: String {
            switch self {
            case .rename: "Renommer une pièce"
            case .merge: "Réunir deux pièces"
            case .split: "Couper une pièce en deux"
            case .noGo: "Interdire une zone"
            case .noMop: "Zone sans serpillière"
            case .wall: "Mur invisible"
            }
        }
        var why: String {
            switch self {
            case .rename: "Salon, chambre… C'est le nom que tu verras partout."
            case .merge: "Quand le robot a séparé une seule pièce en deux."
            case .split: "Quand le robot a pris deux pièces pour une seule."
            case .noGo: "Il n'y passera plus : gamelles, câbles, jouets…"
            case .noMop: "Il aspire, mais ne lave pas : un tapis, un parquet fragile…"
            case .wall: "Un trait qu'il ne franchit pas, devant une porte par exemple."
            }
        }
        var symbol: String {
            switch self {
            case .rename: "character.cursor.ibeam"
            case .merge: "arrow.right.and.line.vertical.and.arrow.left"
            case .split: "scissors"
            case .noGo: "nosign"
            case .noMop: "drop.halffull"
            case .wall: "line.diagonal"
            }
        }
        var service: String { switch self { case .rename: "rename_segment"; case .merge: "merge_segments"; case .split: "split_segments"; default: "set_restricted_zone" } }
        var tint: Color { switch self { case .noGo, .wall: .red; case .noMop: .blue; default: .robot } }
    }
    @State private var task: Task?
    @State private var selection: Set<Int> = []
    @State private var draft: MapDraft?
    @State private var name = ""
    @State private var busy = false
    @State private var removing: RobotZones.Zone?
    @State private var ask: Ask?
    @State private var mapName = ""
    @State private var problem: String?
    enum Ask: Identifiable { case remap, delete, restore(Int, String), renameMap; var id: String { switch self { case .remap: "a"; case .delete: "b"; case .restore(let i, _): "c\(i)"; case .renameMap: "d" } } }

    private var map: VacuumMap? { device.map.flatMap { VacuumMap($0) } }
    private var locked: Bool { device.isBusy || device.primary["has_temporary_map"].bool == true }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PlanCanvas(vacuum: device, selection: $selection, showDevices: false, draft: $draft, draftTint: task?.tint ?? .robot, remove: task == nil && !locked && home.canRobot("set_restricted_zone") ? { removing = $0 } : nil)
                        .frame(maxHeight: 460)
                    if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.red).card() }
                    if device.primary["has_temporary_map"].bool == true { NewMapChoice(device: device).card() }
                    else if device.isBusy { Label("Le robot est en route. La carte se modifie quand il est à l'arrêt.", systemImage: "robotic.vacuum.fill").font(.subheadline).foregroundStyle(.secondary).card() }
                    if let task { step(task).card() } else { menu.disabled(locked) }
                }
                .padding().column(760)
            }
            #if DEBUG
            .defaultScrollAnchor(UserDefaults.standard.double(forKey: "scroll") > 0 ? UnitPoint(x: 0.5, y: UserDefaults.standard.double(forKey: "scroll")) : nil) // captures d'écran
            #endif
            .background(Color.canvas)
            .navigationTitle(task?.title ?? "Modifier la carte").inlineTitle()
            .toolbar {
                if task != nil { ToolbarItem(placement: .cancellationAction) { Button("Retour") { back() }.disabled(busy) } }
                else { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
            }
        }
        .sheetSize(680, 760)
        .interactiveDismissDisabled(task != nil)
        .onChange(of: selection) { old, now in limit(old, now) }
        #if DEBUG
        .task { // captures d'écran : `-step split -rooms 1`
            guard let t = UserDefaults.standard.string(forKey: "step").flatMap(Task.init) else { return }
            begin(t); try? await _Concurrency.Task.sleep(for: .milliseconds(300))
            for r in (UserDefaults.standard.string(forKey: "rooms") ?? "").split(separator: ",").compactMap({ Int($0) }) { selection.insert(r); try? await _Concurrency.Task.sleep(for: .milliseconds(200)) }
        }
        #endif
        .confirmationDialog("Retirer cette zone ?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { z in
            Button("Retirer", role: .destructive) { save("Le robot peut de nouveau y passer.") { try await put(RobotZones((map?.zones.list ?? []).filter { $0 != z })) } }
        } message: { _ in Text("Le robot pourra y repasser.") }
    }

    // MARK: Choix de l'action

    private var menu: some View {
        VStack(alignment: .leading, spacing: 16) {
            section("Pièces", [.rename, .merge, .split])
            section("Endroits à éviter", [.noGo, .noMop, .wall])
            if map?.zones.list.isEmpty == false { Text("Pour retirer une zone, touche sa croix sur la carte.").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4) }
            maps
        }
    }
    @ViewBuilder private func section(_ t: String, _ l: [Task]) -> some View {
        let l = l.filter { home.canRobot($0.service) }
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(t).font(.headline).padding(.bottom, 6)
                ForEach(l) { x in
                    if x != l.first { Divider().padding(.leading, 46) }
                    row(x.title, x.why, x.symbol, x.tint) { begin(x) }
                }
            }
            .card()
        }
    }
    private func row(_ t: String, _ d: String, _ s: String, _ c: Color, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 14) {
                Image(systemName: s).font(.body.weight(.semibold)).foregroundStyle(c).frame(width: 32)
                VStack(alignment: .leading, spacing: 2) { Text(t).font(.subheadline.weight(.medium)); Text(d).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading) }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 8).frame(minHeight: 56).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var maps: some View {
        let list = device.dreame("selected_map"), id = list?["map_id"].int
        VStack(alignment: .leading, spacing: 0) {
            Text("La carte entière").font(.headline).padding(.bottom, 6)
            if let list, list["options"].strings.count > 1 { EntityRow(entity: list, label: "Carte utilisée"); Text("Une carte par étage ou par logement.").font(.footnote).foregroundStyle(.secondary).padding(.bottom, 10); Divider() }
            if let f = device.dreame("start_fast_mapping") {
                row("Refaire la carte", "Le robot fait le tour de la maison sans nettoyer.", "arrow.triangle.2.circlepath", .robot) { ask = .remap }
                    .confirmationDialog("Refaire la carte ?", isPresented: asking { if case .remap = $0 { true } else { false } }, titleVisibility: .visible) {
                        Button("Lancer le tour") { save("Le robot part faire le tour.") { try await home.backend.callService("button", "press", entities: [f.id]) } }
                    } message: { Text(device.primary["mapping_available"].bool == false ? "La mémoire du robot semble pleine : s'il refuse, supprime d'abord une carte."
                                      : "Avant de commencer : ouvre toutes les portes, ramasse ce qui traîne et retire la serpillière. Le robot doit être sur sa base. L'ancienne carte est gardée si le robot a de la place.") }
            }
            if let r = device.dreame("map_rotation") {
                Divider().padding(.leading, 46)
                row("Tourner la carte", "D'un quart de tour, pour l'avoir dans le bon sens.", "rotate.right", .robot) {
                    let o = r["options"].strings; guard let i = o.firstIndex(of: r.state) else { return }
                    let n = o[(i + 1) % o.count]; home.call(r, "select_option", ["option": .string(n)], expect: n)
                }
            }
            if let b = device.dreame("backup_saved_map") {
                Divider().padding(.leading, 46)
                row("Garder une copie", "À faire avant de grands changements.", "square.and.arrow.down", .robot) { save("Copie de la carte demandée.") { try await home.backend.callService("button", "press", entities: [b.id]) } }
            }
            let copies = device.mapCopies
            if !copies.isEmpty, home.canRobot("restore_map") {
                Divider().padding(.leading, 46)
                Menu {
                    ForEach(copies, id: \.index) { c in Button(c.date) { ask = .restore(c.index, c.date) } }
                } label: { Label("Revenir à une copie", systemImage: "clock.arrow.circlepath").font(.subheadline.weight(.medium)).frame(minHeight: 50) }
                .fixedSize()
                .confirmationDialog("Revenir à cette copie ?", isPresented: asking { if case .restore = $0 { true } else { false } }, titleVisibility: .visible, presenting: ask) { a in
                    if case .restore(let i, _) = a { Button("Remplacer la carte actuelle", role: .destructive) { save("Le robot remet cette carte en place.") { try await home.robot(device, "restore_map", ["recovery_map_index": JSON(i)].merging(id.map { ["map_id": JSON($0)] } ?? [:]) { $1 }) } } }
                } message: { a in if case .restore(_, let d) = a { Text("La carte du \(d) remplace celle d'aujourd'hui.") } }
            }
            if let id, home.canRobot("rename_map") {
                Divider().padding(.leading, 46)
                row("Renommer cette carte", "« Rez-de-chaussée », « Étage »…", "tag", .robot) { mapName = list?.state ?? ""; ask = .renameMap }
                    .alert("Nom de la carte", isPresented: asking { if case .renameMap = $0 { true } else { false } }) {
                        TextField("Nom", text: $mapName)
                        Button("Enregistrer") { let n = clean(mapName); if !n.isEmpty { save("Carte renommée.") { try await home.robot(device, "rename_map", ["map_id": JSON(id), "map_name": .string(n)]) } } }
                        Button("Annuler", role: .cancel) {}
                    }
            }
            if let id, home.canRobot("delete_map") {
                Divider().padding(.leading, 46)
                row("Supprimer cette carte", "Avec ses pièces, leurs réglages et ses zones interdites.", "trash", .red) { ask = .delete }
                    .confirmationDialog("Supprimer « \(list?.state ?? "cette carte") » ?", isPresented: asking { if case .delete = $0 { true } else { false } }, titleVisibility: .visible) {
                        Button("Supprimer", role: .destructive) { save("Carte supprimée.") { try await home.robot(device, "delete_map", ["map_id": JSON(id)]) } }
                    } message: { Text(device.dreame("multi_floor_map")?.isOn == false ? "Attention : comme « plusieurs cartes » est désactivé, le robot efface toutes ses cartes." : "C'est définitif.") }
            }
            if let m = device.dreame("multi_floor_map"), m.isKnown { Divider().padding(.leading, 46); EntityRow(entity: m, label: "Garder plusieurs cartes (étages)") }
        }
        .card()
    }
    private func asking(_ f: @escaping (Ask) -> Bool) -> Binding<Bool> { Binding(get: { ask.map(f) ?? false }, set: { if !$0 { ask = nil } }) }

    // MARK: Une étape

    @ViewBuilder private func step(_ t: Task) -> some View {
        let rooms = map?.rooms ?? [], chosen = rooms.filter { selection.contains($0.id) }
        VStack(alignment: .leading, spacing: 14) {
            switch t {
            case .rename:
                if let r = chosen.first {
                    Text("Nouveau nom de « \(r.name) »").font(.headline)
                    TextField("Nom de la pièce", text: $name).textFieldStyle(.roundedBorder).submitLabel(.done)
                    Chips(items: suggestions(rooms), selected: name, tint: .robot, label: { $0 }) { name = $0 }
                    done("Enregistrer", ready: !clean(name).isEmpty && clean(name) != r.name) {
                        try await home.robot(device, "rename_segment", ["segment_id": JSON(r.id), "segment_name": .string(clean(name))])
                    }
                } else { hint("Touche la pièce à renommer.") }
            case .merge:
                switch chosen.count {
                case 0: hint("Touche la première pièce.")
                case 1: hint("« \(chosen[0].name) », et quelle autre ? Les deux pièces doivent se toucher.")
                default:
                    Text("Réunir « \(chosen[0].name) » et « \(chosen[1].name) » ?").font(.headline)
                    Text("Elles deviendront une seule pièce. Tu pourras la renommer ensuite.").font(.subheadline).foregroundStyle(.secondary)
                    done("Réunir", ready: true) { try await home.robot(device, "merge_segments", with(["segments": .array(chosen.map { JSON($0.id) })])) }
                }
            case .split:
                if let r = chosen.first, let d = draft {
                    Text("Où couper « \(r.name) » ?").font(.headline)
                    Text("Place le trait en tirant sur ses bouts. Il doit traverser la pièce d'un mur à l'autre, et même dépasser un peu.").font(.subheadline).foregroundStyle(.secondary)
                    done("Couper ici", ready: map != nil) { try await home.robot(device, "split_segments", with(["segment": JSON(r.id), "line": .array(map!.box(d).map { JSON($0) })])) }
                } else { hint("Touche la pièce à couper.") }
            case .noGo, .noMop, .wall:
                Text(t == .wall ? "Place le trait que le robot ne doit pas franchir" : "Place le cadre sur l'endroit à éviter").font(.headline)
                Text(t == .wall ? "Tire sur les bouts pour l'allonger, ou sur le milieu pour le déplacer." : "Fais-le glisser, et tire sur un coin pour changer sa taille.").font(.subheadline).foregroundStyle(.secondary)
                done("Enregistrer", ready: map != nil && draft != nil) {
                    guard let map, let d = draft else { return }
                    try await put(RobotZones(map.zones.list + [.init(kind: t == .wall ? .wall : t == .noMop ? .noMop : .noGo, box: map.box(d))]))
                }
            }
        }
    }
    private func hint(_ t: String) -> some View { Label(t, systemImage: "hand.tap.fill").font(.headline).frame(minHeight: 44) }
    private func done(_ t: String, ready: Bool, _ go: @escaping () async throws -> Void) -> some View {
        Button { save("C'est fait.", go) } label: {
            HStack { if busy { ProgressView().controlSize(.small) }; Text(busy ? "Le robot enregistre…" : t) }.font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.robot).disabled(!ready || busy)
    }

    private func suggestions(_ rooms: [VacuumMap.Room]) -> [String] {
        let used = Set(rooms.map(\.name)); var out: [String] = []
        for n in home.areas.map(\.name) + ["Salon", "Cuisine", "Chambre", "Salle de bain", "Couloir", "Bureau", "Entrée", "Toilettes"] where !used.contains(n) && !out.contains(n) { out.append(n) }
        return out
    }
    private func begin(_ t: Task) {
        problem = nil; selection = []; name = ""
        withAnimation(.snappy) {
            task = t
            draft = switch t { case .noGo, .noMop: map?.start(.frame); case .wall: map?.start(.line, in: map?.rooms.max { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }?.id); default: nil }
        }
    }
    private func back() { withAnimation(.snappy) { task = nil; draft = nil; selection = [] }; problem = nil }
    /// Une pièce à la fois, deux pour réunir.
    private func limit(_ old: Set<Int>, _ now: Set<Int>) {
        guard let t = task else { if !now.isEmpty { selection = [] }; return }
        let most = t == .merge ? 2 : [.rename, .split].contains(t) ? 1 : 0
        if now.count > most { selection = most == 0 ? [] : most == 1 ? now.subtracting(old) : Set([old.sorted().last].compactMap { $0 }).union(now.subtracting(old)); return }
        if t == .rename { name = map?.rooms.first { now.contains($0.id) }?.name ?? "" }
        if t == .split, let id = now.first { withAnimation(.snappy) { draft = map?.start(.line, in: id) } }
    }
    private func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func with(_ d: [String: JSON]) -> [String: JSON] { d.merging(device.dreame("selected_map")?["map_id"].int.map { ["map_id": JSON($0)] } ?? [:]) { $1 } }
    private func put(_ z: RobotZones) async throws { try await home.robot(device, "set_restricted_zone", z.payload) }
    private func save(_ said: String, _ go: @escaping () async throws -> Void) {
        busy = true; problem = nil
        _Concurrency.Task {
            defer { busy = false }
            do { try await go(); back(); home.say(said) } catch { problem = error.localizedDescription }
        }
    }
}
