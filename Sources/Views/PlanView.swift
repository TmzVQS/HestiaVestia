import SwiftUI

struct PlanView: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    @State private var selection: Set<Int> = []
    @State private var arranging = false
    @State private var draft: MapDraft?
    /// Sur Mac, la carte laisse voir ce qu'on peut demander au robot.
    #if os(macOS)
    private static let mapHeight: CGFloat = 430
    #else
    private static let mapHeight: CGFloat = 620
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let v = home.vacuum, let m = v.map {
                    PlanCanvas(vacuum: v, selection: $selection, showDevices: true, arranging: arranging, draft: $draft).frame(maxHeight: Self.mapHeight)
                    if arranging { Text("Fais glisser chaque appareil à sa place. Ceux qui ne sont pas encore placés attendent en haut du plan.").font(.footnote).foregroundStyle(.secondary) }
                    if !arranging {
                        RobotPanel(device: v, selection: $selection, draft: $draft).disabled(!v.isAvailable)
                        if let map = VacuumMap(m), draft == nil { rooms(map) }
                    }
                    if home.isAdmin, home.prefs.tidyMap != true, m.registry.platform == "dreame_vacuum", !arranging { tidy }
                } else { noMap }
                PresenceByRoom()
            }
            .padding(.horizontal).padding(.bottom, 30).column()
        }
        .page()
        .navigationTitle("Plan")
        #if DEBUG
        .task { // captures d'écran : `-rooms 1,2` ou `-zone YES`
            try? await Task.sleep(for: .seconds(1))
            if let r = UserDefaults.standard.string(forKey: "rooms") { selection = Set(r.split(separator: ",").compactMap { Int($0) }) }
            if UserDefaults.standard.bool(forKey: "zone"), let m = home.vacuum?.map { draft = VacuumMap(m)?.start(.frame) }
        }
        #endif
        .toolbar {
            if home.vacuum?.map != nil {
                ToolbarItem(placement: .primaryAction) { Button(arranging ? "Terminé" : "Placer les appareils") { withAnimation(.snappy) { arranging.toggle(); selection = []; draft = nil } } }
            }
        }
    }

    private var tidy: some View {
        HStack(spacing: 12) {
            Image(systemName: "wand.and.sparkles").foregroundStyle(.tint)
            Text("Les noms sont écrits en double ? HestiaVestia peut épurer la carte.").font(.subheadline)
            Spacer(minLength: 8)
            Button("Épurer") { home.perform { [home] in try await home.tidyRobotMap(); home.say("La carte se redessine.") } }.buttonStyle(.bordered).buttonBorderShape(.capsule)
        }
        .card(18, padding: 12)
    }

    /// Les appareils des pièces touchées sur le plan.
    @ViewBuilder private func rooms(_ map: VacuumMap) -> some View {
        if !selection.isEmpty {
            let chosen = map.rooms.filter { selection.contains($0.id) }
            ForEach(chosen) { r in
                if chosen.count == 1 {
                    Picker("Pièce de la maison", selection: Binding(get: { home.areaID(for: r) }, set: { home.prefs.roomAreas[String(r.id)] = $0 })) {
                        Text("Aucune").tag(String?.none)
                        ForEach(home.areas) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .card(18, padding: 12)
                }
                if let a = home.areaID(for: r) { TileGrid(devices: home.devices(in: a)) { nav.open($0) } }
            }
        }
    }

    @ViewBuilder private var noMap: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Pas encore de plan", systemImage: "map").font(.headline)
            Text(home.vacuum == nil ? "Ajoute ton robot aspirateur : sa carte devient le plan de la maison."
                 : "Le robot est là, mais il n'envoie pas sa carte. HestiaVestia peut installer l'extension qui l'apporte. Ensuite, fais-lui faire un nettoyage complet.").font(.subheadline).foregroundStyle(.secondary)
            Button(home.robotWithoutMap == nil ? "Ajouter le robot" : "Ajouter sa carte") { nav.sheet = home.robotWithoutMap == nil ? .addDevice : .robotMap }.buttonStyle(.borderedProminent)
        }
        .card()
        ForEach(home.areas) { a in
            let l = home.devices(in: a.id)
            if !l.isEmpty { SectionTitle(a.name); TileGrid(devices: l) { nav.open($0) } }
        }
    }
}

/// Le plan du robot, avec la lumière de chaque lampe posée dessus.
struct PlanCanvas: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    @Environment(\.colorScheme) private var scheme
    let vacuum: Device
    @Binding var selection: Set<Int>
    var showDevices: Bool
    var arranging = false
    /// Cadre ou trait en cours de placement.
    var draft: Binding<MapDraft?> = .constant(nil)
    var draftTint: Color = .robot
    /// Fourni par l'éditeur : une croix apparaît alors sur chaque zone interdite.
    var remove: ((RobotZones.Zone) -> Void)?
    @State private var image: Image?
    @State private var size = CGSize(width: 4, height: 3)
    @State private var failed = false
    /// En fraction de la carte.
    @State private var dragged: (id: String, p: CGPoint)?

    var body: some View {
        let entity = vacuum.map
        let map = entity.flatMap { VacuumMap($0) }
        ZStack {
            if let image {
                ZoomableMap(focus: draft.wrappedValue.map { CGRect(x: $0.rect.minX / size.width, y: $0.rect.minY / size.height, width: $0.rect.width / size.width, height: $0.rect.height / size.height) }, restart: arranging, tap: { p in
                    guard !arranging, draft.wrappedValue == nil, let r = map?.room(at: CGPoint(x: p.x * size.width, y: p.y * size.height)) else { return }
                    Haptic.tap()
                    withAnimation(.snappy(duration: 0.2)) { if selection.contains(r.id) { selection.remove(r.id) } else { selection.insert(r.id) } }
                }) { v in
                    let k = v.size.width / size.width
                    image.resizable().interpolation(.high)
                        .brightness(scheme == .dark ? -0.22 : 0).saturation(scheme == .dark ? 0.75 : 0.9)
                    if let map {
                        ForEach(map.rooms.filter { selection.contains($0.id) }) { r in
                            RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.30)).stroke(Color.accentColor, lineWidth: 3)
                                .frame(width: r.rect.width * k, height: r.rect.height * k).offset(x: r.rect.minX * k, y: r.rect.minY * k)
                        }
                    }
                    if showDevices {
                        // Hors de la carte, l'image est transparente : la lumière n'y déborde pas. Dessinée à la taille de base, puis agrandie : bien plus léger.
                        ZStack(alignment: .topLeading) { glows(v.base, map, v.base.width / size.width) }.frame(width: v.base.width, height: v.base.height, alignment: .topLeading)
                            .mask { image.resizable() }.scaleEffect(v.zoom.scale, anchor: .topLeading).blendMode(scheme == .dark ? .plusLighter : .hardLight).allowsHitTesting(false)
                    }
                    if let map {
                        ForEach(map.zones.list) { z in zone(z, map.draft(z), k) }
                        ForEach(map.rooms) { r in label(r, k) }
                        if remove != nil { ForEach(map.zones.list) { z in cross(z, map.draft(z), k, v) } }
                        if let b = map.base { marker("house.fill", b, k, .secondary) }
                        if let p = map.robot, vacuum.primary.state != "docked" { marker("robotic.vacuum.fill", p, k, .robot) }
                    }
                    if showDevices, draft.wrappedValue == nil { ForEach(placed) { pin($0, v) } }
                    if let d = draft.wrappedValue { DraftHandles(draft: Binding(get: { draft.wrappedValue ?? d }, set: { draft.wrappedValue = $0 }), k: k, size: size, tint: draftTint) }
                }
                .aspectRatio(size, contentMode: .fit)
            } else if failed {
                ContentUnavailableView("Carte indisponible", systemImage: "map", description: Text("Le robot n'a pas encore envoyé de carte."))
            } else { ProgressView().frame(height: 260) }
        }
        .frame(maxWidth: .infinity)
        .padding(10).background(Color.tile, in: .rect(cornerRadius: 26))
        .task(id: taskKey) { await load() }
        .accessibilityElement(children: .contain)
    }

    /// L'image change avec la carte ; pendant un nettoyage, on la relit régulièrement.
    private var taskKey: String { "\(vacuum.map?.id ?? "")|\(vacuum.map?["entity_picture"].string ?? "")|\(vacuum.primary.state)|\(vacuum.primary.state == "cleaning" ? "" : vacuum.map?.state ?? "")|\(vacuum.map.map { RobotZones($0).list.count } ?? 0)" }

    private func load() async {
        guard let id = vacuum.map?.id else { failed = true; return }
        repeat {
            if let d = try? await home.backend.data("api/camera_proxy/\(id)"), let (i, s) = await Self.decode(d) { image = i; size = s; failed = false } else if image == nil { failed = true }
            if vacuum.primary.state != "cleaning" && image != nil { return }
            try? await Task.sleep(for: .seconds(image == nil ? 10 : 5))
        } while !Task.isCancelled
    }

    nonisolated private static func decode(_ d: Data) async -> (Image, CGSize)? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let c = CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary), c.width > 0, c.height > 0 else { return nil }
        return (Image(decorative: c, scale: 1), CGSize(width: c.width, height: c.height))
    }

    private var placed: [Device] { home.devices.filter { d in d.id != vacuum.id && (arranging ? d.isRegistered : home.prefs.spots[d.id] != nil) } }

    private func position(_ d: Device, _ s: CGSize) -> CGPoint {
        if let g = dragged, g.id == d.id { return CGPoint(x: g.p.x * s.width, y: g.p.y * s.height) }
        if let p = home.prefs.spots[d.id] { return CGPoint(x: p.x * s.width, y: p.y * s.height) }
        // Pas encore placé : en rang en haut du plan.
        let i = placed.filter { home.prefs.spots[$0.id] == nil }.firstIndex { $0.id == d.id } ?? 0
        return CGPoint(x: min(s.width - 24, 28 + Double(i) * 52), y: 26)
    }

    private func glows(_ s: CGSize, _ map: VacuumMap?, _ k: Double) -> some View {
        ForEach(placed.filter { $0.kind == .light && $0.primary.isOn }) { d in
            let r = s.width * (0.16 + 0.20 * d.primary.brightness), at = position(d, s)
            let wall = map?.room(at: CGPoint(x: at.x / k, y: at.y / k)).map { CGRect(x: $0.rect.minX * k, y: $0.rect.minY * k, width: $0.rect.width * k, height: $0.rect.height * k) } ?? CGRect(origin: .zero, size: s)
            Circle().fill(RadialGradient(colors: [d.primary.glow.opacity(0.85), d.primary.glow.opacity(0.35), .clear], center: .center, startRadius: 0, endRadius: r))
                .frame(width: r * 2, height: r * 2).position(at)
                // La lumière s'arrête aux murs de la pièce.
                .mask(alignment: .topLeading) { Rectangle().frame(width: wall.width, height: wall.height).offset(x: wall.minX, y: wall.minY).blur(radius: 5) }
                .opacity(scheme == .dark ? 0.5 : 0.8)
        }
    }

    private func pin(_ d: Device, _ v: MapViewport) -> some View {
        let s = v.size
        return Image(systemName: d.kind.symbol).font(.system(size: 15, weight: .semibold))
            .foregroundStyle(d.primary.isOn ? AnyShapeStyle(.black.opacity(0.75)) : AnyShapeStyle(.primary))
            .frame(width: 36, height: 36)
            .background(d.primary.isOn ? AnyShapeStyle((d.kind == .light ? d.primary.glow : d.kind.tint).gradient) : AnyShapeStyle(.regularMaterial), in: .circle)
            .overlay { Circle().stroke(.white.opacity(0.7), lineWidth: arranging ? 2 : 0) }
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            .frame(width: 44, height: 44).contentShape(.circle)
            .position(position(d, s))
            .onTapGesture { if !arranging, !v.pinching { if d.primary.canToggle && d.isAvailable { Haptic.tap(); home.toggle(d.primary) } else { nav.open(d) } } }
            .onLongPressGesture { if !arranging, !v.pinching { nav.open(d) } }
            .highPriorityGesture(DragGesture(coordinateSpace: .named("plan")).onChanged { g in
                let start = dragged?.id == d.id ? nil : position(d, s)
                if let start { dragOrigin = start }
                dragged = (d.id, CGPoint(x: min(max((dragOrigin.x + g.translation.width) / s.width, 0), 1), y: min(max((dragOrigin.y + g.translation.height) / s.height, 0), 1)))
            }.onEnded { _ in
                if let p = dragged?.p { home.prefs.spots[d.id] = .init(x: p.x, y: p.y) }
                dragged = nil
            }, isEnabled: arranging)
            .allowsHitTesting(v.shows(position(d, s)))
            .accessibilityElement()
            .accessibilityLabel("\(d.name), \(Labels.state(d.primary))")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { home.toggle(d.primary) }
            .accessibilityAction(named: "Ouvrir la fiche") { nav.open(d) }
    }
    @State private var dragOrigin = CGPoint.zero

    private func label(_ r: VacuumMap.Room, _ k: Double) -> some View {
        HStack(spacing: 4) {
            if showDevices, let a = home.areaID(for: r), home.occupancy(in: a).contains(where: \.isOn) { Image(systemName: "figure.stand").font(.caption2) }
            Text(r.name)
        }
        .font(.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 4).background(.thinMaterial, in: .capsule)
        .position(x: r.center.x * k, y: r.center.y * k)
        .accessibilityAddTraits(selection.contains(r.id) ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { if selection.contains(r.id) { selection.remove(r.id) } else { selection.insert(r.id) } }
        .allowsHitTesting(false)
    }
    @ViewBuilder private func zone(_ z: RobotZones.Zone, _ d: MapDraft, _ k: Double) -> some View {
        let tint: Color = z.kind == .noMop ? .blue : .red
        let r = CGRect(x: d.rect.minX * k, y: d.rect.minY * k, width: d.rect.width * k, height: d.rect.height * k)
        Group {
            if z.kind == .wall {
                Path { $0.move(to: CGPoint(x: d.a.x * k, y: d.a.y * k)); $0.addLine(to: CGPoint(x: d.b.x * k, y: d.b.y * k)) }.stroke(tint, style: .init(lineWidth: 4, lineCap: .round))
            } else {
                RoundedRectangle(cornerRadius: 4).fill(tint.opacity(0.25)).strokeBorder(tint, style: .init(lineWidth: 2, dash: [6, 4]))
                    .frame(width: r.width, height: r.height).rotationEffect(.degrees(Double(z.angle ?? 0))).offset(x: r.minX, y: r.minY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    @ViewBuilder private func cross(_ z: RobotZones.Zone, _ d: MapDraft, _ k: Double, _ v: MapViewport) -> some View {
        let tint: Color = z.kind == .noMop ? .blue : .red
        let r = CGRect(x: d.rect.minX * k, y: d.rect.minY * k, width: d.rect.width * k, height: d.rect.height * k)
        let at = CGPoint(x: z.kind == .wall ? r.midX : r.maxX, y: z.kind == .wall ? r.midY : r.minY)
        if let remove {
            Button { remove(z) } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white).frame(width: 26, height: 26).background(tint, in: .circle).frame(width: 44, height: 44).contentShape(.circle)
            }
            .buttonStyle(.plain).position(at).allowsHitTesting(v.shows(at))
            .accessibilityLabel(z.kind == .wall ? "Retirer ce mur invisible" : z.kind == .noMop ? "Retirer cette zone sans serpillière" : "Retirer cette zone interdite")
        }
    }
    private func marker(_ s: String, _ p: CGPoint, _ k: Double, _ c: Color) -> some View {
        Image(systemName: s).font(.system(size: 13, weight: .bold)).foregroundStyle(.white).frame(width: 26, height: 26).background(c.gradient, in: .circle).position(x: p.x * k, y: p.y * k).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Allumer selon la pièce où l'on se trouve : possible avec un capteur, et l'app le dit clairement.
private struct PresenceByRoom: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    var body: some View {
        let sensors = home.occupancy(in: nil)
        VStack(alignment: .leading, spacing: 12) {
            Label("Présence par pièce", systemImage: "figure.walk.motion").font(.headline)
            if sensors.isEmpty {
                Text("Pour allumer quand tu entres dans une pièce et éteindre quand tu en sors, il faut un petit capteur de présence par pièce. Le robot connaît le plan, mais pas l'endroit où tu es, et le GPS de l'iPhone n'est pas assez précis à l'intérieur.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("Choisis un capteur « présence mmWave » plutôt que « mouvement » : il te détecte même immobile sur le canapé. Une fois ajouté, il apparaît ici.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(sensors) { s in
                    let d = home.device(owning: s.id)
                    HStack {
                        Image(systemName: s.isOn ? "figure.stand" : "figure.stand.line.dotted.figure.stand").foregroundStyle(s.isOn ? .green : .secondary).frame(width: 28)
                        VStack(alignment: .leading) { Text(home.area(d?.areaID)?.name ?? s.friendlyName).font(.subheadline.weight(.medium)); Text(Labels.state(s)).font(.footnote).foregroundStyle(.secondary) }
                        Spacer()
                        Button("Scénario") {
                            let lights = home.devices(in: d?.areaID).filter { $0.kind == .light }.map(\.primary.id)
                            nav.newScenario(Scenario(name: "Présence \(home.area(d?.areaID)?.name ?? "")", icon: "figure.walk.motion", mode: .always,
                                                     criteria: [.occupied(sensor: s.id, grace: 3), .window(from: .sunset(0), to: .clock(23 * 60 + 30), days: Criterion.everyDay)],
                                                     steps: [.light(entities: lights, brightness: 70, color: .white(kelvin: 2700))]))
                        }.buttonStyle(.bordered).buttonBorderShape(.capsule).font(.footnote.weight(.semibold))
                    }
                }
            }
        }
        .card()
    }
}

struct RoomsView: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    @State private var new = ""
    @State private var deleting: Area?
    @State private var renaming: Area?
    @State private var name = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("Pièces") {
                    ForEach(home.areas) { a in
                        HStack {
                            Text(a.name)
                            Spacer()
                            Text("\(home.devices(in: a.id).count)").foregroundStyle(.secondary)
                            Menu("Options", systemImage: "ellipsis.circle") {
                                Button("Renommer", systemImage: "pencil") { name = a.name; renaming = a }
                                Button("Supprimer", systemImage: "trash", role: .destructive) { deleting = a }
                            }.labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.borderless).fixedSize()
                        }
                    }
                    HStack {
                        TextField("Nouvelle pièce", text: $new).onSubmit(add)
                        Button("Ajouter", action: add).disabled(new.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section("Appareils") {
                    ForEach(home.devices.filter(\.isRegistered)) { d in
                        Picker(selection: Binding(get: { home.area(d.areaID)?.id }, set: { v in home.perform { try await home.update(d, area: .some(v)) } })) {
                            Text("Aucune").tag(String?.none)
                            ForEach(home.areas) { Text($0.name).tag(Optional($0.id)) }
                        } label: { Label(d.name, systemImage: d.kind.symbol) }
                    }
                }
            }
            .formStyle(.grouped).navigationTitle("Pièces").inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
            .confirmationDialog("Supprimer « \(deleting?.name ?? "") » ?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { a in
                Button("Supprimer", role: .destructive) { home.perform { try await home.deleteArea(a.id) } }
            } message: { _ in Text("Ses appareils restent, sans pièce.") }
            .alert("Renommer", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { a in
                TextField("Nom", text: $name)
                Button("Annuler", role: .cancel) {}
                Button("Renommer") { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty { home.perform { try await home.renameArea(a.id, n) } } }
            }
        }
        .sheetSize()
    }
    private func add() {
        let n = new.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        new = ""
        home.perform { _ = try await home.createArea(n) }
    }
}
