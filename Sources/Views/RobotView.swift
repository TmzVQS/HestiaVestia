import SwiftUI

extension Scenario {
    static func timedCleaning(_ robot: String, rooms: [Int] = []) -> Scenario {
        Scenario(name: "Ménage du matin", icon: "robotic.vacuum.fill", mode: .moment, triggers: [.window(from: .clock(10 * 60), to: .clock(20 * 60), days: [1, 2, 3, 4, 5])], steps: [.clean(entity: robot, rooms: rooms)])
    }
}

/// Tout ce qu'on demande au robot, au même endroit et de la même façon sur le plan et sur sa fiche.
struct RobotPanel: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    let device: Device
    @Binding var selection: Set<Int>
    @Binding var draft: MapDraft?
    var boxed = true
    @State private var passes = 1
    private var e: Entity { device.primary }
    private var map: VacuumMap? { device.map.flatMap { VacuumMap($0) } }

    var body: some View {
        if boxed { content.card() } else { content }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let err = device.dreame("error"), err.isKnown, err.state != "no_error" {
                Label(Labels.state(err), systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.medium)).foregroundStyle(.orange)
            }
            if e["has_temporary_map"].bool == true, home.canRobot("save_temporary_map") { NewMapChoice(device: device) }
            if e.isOn { running }
            else if draft != nil { zone }
            else if selection.isEmpty { idle }
            else { chosen }
        }
        .onChange(of: e.isOn) { _, on in if on { draft = nil; selection = [] } }
    }

    // En route, jamais de bouton qui relance le nettoyage : on le toucherait en voulant arrêter le robot.
    private var running: some View {
        VStack(alignment: .leading, spacing: 12) {
            if boxed { Text(Labels.state(e)).font(.headline) }
            if let r = device.dreame("current_room"), r.isKnown { Label("En ce moment : \(Labels.room(Labels.state(r)))", systemImage: "location.fill").font(.subheadline).foregroundStyle(.secondary) }
            HStack(spacing: 10) {
                if e.robotCan(.pause) { ActionButton("Pause", "pause.fill", prominent: true, tint: .robot) { home.call(e, "pause", expect: "paused") } }
                else if e.robotCan(.stop) { ActionButton("Arrêter", "stop.fill", prominent: true, tint: .robot) { home.call(e, "stop", expect: "idle") } }
                base
            }
        }
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 14) {
            if map != nil {
                Text(home.cleanService == nil ? "Le robot nettoie toute la maison." : "Touche une ou plusieurs pièces sur la carte, ou lance tout.").font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                ActionButton(e.state == "paused" ? "Reprendre" : "Tout nettoyer", "play.fill", prominent: true, tint: .robot) { home.set(e, on: true) }
                if let map, home.canRobot("clean_zone") {
                    ActionButton("Une zone", "rectangle.dashed") { withAnimation(.snappy) { draft = map.start(.frame) } }
                }
                base
            }
            if device.map != nil, home.isAdmin, home.canRobot("rename_segment") || home.canRobot("set_restricted_zone") {
                HStack(spacing: 10) {
                    link("Modifier la carte", "pencil.and.outline") { nav.sheet = .editMap }
                    link("Programmer", "calendar.badge.clock") { nav.newScenario(.timedCleaning(e.id)) }
                }
            }
            if !device.roomsHaveSettings { common }
        }
    }

    private var chosen: some View {
        VStack(alignment: .leading, spacing: 16) {
            let names = map?.rooms.filter { selection.contains($0.id) }.map(\.name) ?? []
            HStack(alignment: .firstTextBaseline) {
                Text(names.formatted(.list(type: .and).locale(Labels.fr))).font(.title3.weight(.semibold))
                Spacer()
                if let all = map?.rooms, selection.count < all.count { Button("Toutes") { withAnimation(.snappy) { selection = Set(all.map(\.id)) } }.font(.subheadline) }
                Button("Annuler") { withAnimation(.snappy) { selection = [] } }.font(.subheadline)
            }
            ActionButton(selection.count > 1 ? "Nettoyer ces \(selection.count) pièces" : "Nettoyer cette pièce", "play.fill", prominent: true, tint: .robot) {
                home.cleanRooms(device, selection.sorted(), passes: passes); home.say("Le robot part nettoyer.")
            }
            .disabled(home.cleanService == nil)
            if device.roomsHaveSettings {
                RoomSettings(device: device, rooms: selection)
                Text(selection.count > 1 ? "Retenu pour ces pièces, à chaque ménage." : "Retenu pour cette pièce, à chaque ménage.").font(.footnote).foregroundStyle(.secondary)
            } else {
                passesChips
                common
            }
        }
    }

    private var zone: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Où doit-il passer ?").font(.title3.weight(.semibold))
                Text("Fais glisser le cadre à l'endroit voulu, et tire sur un coin pour l'agrandir.").font(.subheadline).foregroundStyle(.secondary)
            }
            passesChips
            HStack(spacing: 10) {
                ActionButton("Annuler", "xmark") { withAnimation(.snappy) { draft = nil } }
                ActionButton("Nettoyer ici", "play.fill", prominent: true, tint: .robot) {
                    guard let map, let d = draft else { return }
                    home.cleanZone(device, map.box(d), passes: passes); home.say("Le robot part nettoyer cet endroit.")
                }
            }
        }
    }

    private var passesChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Nombre de passages").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            Chips(items: [1, 2, 3], selected: passes, tint: .robot, label: { Labels.word("\($0)x") }) { passes = $0 }
        }
    }

    /// Réglages valables pour toute la maison.
    @ViewBuilder private var common: some View {
        let speeds = e["fan_speed_list"].strings
        if speeds.isEmpty, let m = device.xiaomi("cleaning_mode") { OptionChips(title: "Aspiration", entity: m, tint: .robot) }
        if !speeds.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Aspiration").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Chips(items: speeds, selected: e["fan_speed"].string, tint: .robot, label: Labels.preset) { s in home.call(e, "set_fan_speed", ["fan_speed": .string(s)], expect: nil, ["fan_speed": .string(s)]) }
            }
        }
        if let m = device.dreame("water_volume") ?? device.xiaomi("mop_mode") { OptionChips(title: "Eau de la serpillière", entity: m, tint: .breeze) }
        if let m = device.dreame("cleaning_mode") { OptionChips(title: "Mode", entity: m, tint: .robot) }
    }

    private var base: some View {
        ActionButton(e.state == "returning" ? "Il rentre" : "Base", "house.fill", prominent: e.state == "cleaning" && !e.robotCan(.pause) && !e.robotCan(.stop), tint: .robot) { home.set(e, on: false) }
            .disabled(["docked", "returning"].contains(e.state))
    }
    private func link(_ t: String, _ s: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Label(t, systemImage: s).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, minHeight: 30) }.buttonStyle(.bordered).buttonBorderShape(.capsule)
    }
}

/// Passages, aspiration et eau d'une ou plusieurs pièces. Le robot les garde en mémoire.
private struct RoomSettings: View {
    @Environment(Home.self) private var home
    let device: Device
    let rooms: Set<Int>
    var body: some View {
        if device.isBusy {
            Text("Les réglages se changent quand le robot est à l'arrêt.").font(.subheadline).foregroundStyle(.secondary)
        } else {
            row("Nombre de passages", "cleaning_times", .robot)
            row("Aspiration", "suction_level", .robot)
            row("Eau de la serpillière", "water_volume", .breeze)
            if let t = device.dreame("water_tank"), t.state == "not_installed" { Label("La serpillière n'est pas en place : il va seulement aspirer.", systemImage: "drop.triangle").font(.footnote).foregroundStyle(.secondary) }
            row("Mode", "cleaning_mode", .robot)
        }
    }
    @ViewBuilder private func row(_ title: String, _ key: String, _ tint: Color) -> some View {
        let list = rooms.sorted().compactMap { device.room($0, key) }.filter(\.isKnown)
        if let first = list.first, list.count == rooms.count {
            let now = Set(list.map(\.state))
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    if now.count > 1 { Text("Différent selon la pièce").font(.footnote).foregroundStyle(.tertiary) }
                }
                Chips(items: first["options"].strings, selected: now.count == 1 ? now.first : nil, tint: tint, label: { Labels.option(first, $0) }) { home.setRooms(device, rooms, key, $0) }
            }
        }
    }
}

/// Un résumé de chaque pièce, et l'ordre dans lequel le robot les fait.
struct RobotRooms: View {
    @Environment(Home.self) private var home
    let device: Device
    var body: some View {
        let rooms = device.map.flatMap { VacuumMap($0) }?.rooms ?? []
        if let c = device.dreame("customized_cleaning"), !rooms.isEmpty {
            let s = device.dreame("cleaning_sequence")
            let ordered = s?.isOn == true ? rooms.sorted { rank($0) < rank($1) } : rooms
            VStack(alignment: .leading, spacing: 0) {
                Text("Pièce par pièce").font(.headline).padding(.bottom, 6)
                RobotRow(entity: c, label: "Des réglages propres à chaque pièce", help: c.isOn ? "Touche une pièce sur la carte pour changer les siens." : "Par exemple deux passages dans la cuisine et un seul dans la chambre.")
                if let s, s.isAvailable, home.canRobot("set_cleaning_sequence") { Divider(); RobotRow(entity: s, label: "Choisir l'ordre des pièces", help: s.isOn ? "Remonte une pièce avec la flèche pour qu'il commence par elle." : "Sinon, le robot choisit le trajet le plus court.") }
                if c.isOn || s?.isOn == true {
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { i, r in
                        Divider()
                        HStack(spacing: 12) {
                            if s?.isOn == true { Text("\(i + 1)").font(.footnote.weight(.bold).monospacedDigit()).frame(width: 26, height: 26).background(.quaternary, in: .circle) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.name).font(.subheadline.weight(.medium))
                                if c.isOn { Text(summary(r.id)).font(.footnote).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 8)
                            if s?.isOn == true, i > 0 {
                                Button("Faire \(r.name) plus tôt", systemImage: "arrow.up") { move(ordered.map(\.id), i) }.labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle).disabled(device.isBusy)
                            }
                        }
                        .frame(minHeight: 54)
                    }
                }
            }
            .card()
        }
    }
    private func rank(_ r: VacuumMap.Room) -> Int { device.room(r.id, "order")?.state.split(separator: " ").compactMap { Int($0) }.first ?? 99 }
    private func summary(_ id: Int) -> String {
        let l = [("cleaning_times", ""), ("suction_level", "aspiration "), ("water_volume", "eau ")].compactMap { k, p -> String? in
            guard let e = device.room(id, k), e.isKnown else { return nil }
            let v = Labels.option(e, e.state)
            return p.isEmpty ? v : p + v.lowercased()
        }
        return l.isEmpty ? "Réglages indisponibles pour le moment" : l.joined(separator: " · ")
    }
    private func move(_ ids: [Int], _ i: Int) {
        var l = ids; l.swapAt(i, i - 1)
        let orders = l.map { device.room($0, "order") }
        for (n, o) in orders.enumerated() { o?.expect(String(n + 1)) }
        home.perform {
            do { try await home.robot(device, "set_cleaning_sequence", ["cleaning_sequence": .array(l.map { JSON($0) })]); orders.forEach { $0?.confirm() } } catch { orders.forEach { $0?.rollback() }; throw error }
        }
    }
}

/// Une ligne de réglage avec une phrase qui dit à quoi elle sert.
private struct RobotRow: View {
    let entity: Entity
    let label: String
    var help: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EntityRow(entity: entity, label: label)
            if let help { Text(help).font(.footnote).foregroundStyle(.secondary).padding(.bottom, 10).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// Les réglages du robot, rangés par usage et expliqués.
struct RobotSettings: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    let device: Device
    private typealias Row = (key: String, name: String, help: String)
    private static let groups: [(String, String, [Row])] = [
        ("Nuit et voix", "moon.fill", [
            ("dnd", "Ne pas déranger", "La nuit, il ne parle pas et ne reprend pas un ménage interrompu."),
            ("dnd_start", "À partir de", ""), ("dnd_end", "Jusqu'à", ""),
            ("volume", "Volume de la voix", ""),
        ]),
        ("Tapis", "square.grid.3x3.fill", [
            ("carpet_recognition", "Reconnaître les tapis", "Nécessaire pour les deux réglages suivants."),
            ("carpet_boost", "Aspirer plus fort sur les tapis", ""),
            ("carpet_avoidance", "Éviter les tapis avec la serpillière", "Pour ne pas les mouiller."),
        ]),
        ("Pendant le ménage", "sparkles", [
            ("resume_cleaning", "Reprendre après la recharge", "S'il n'a plus de batterie, il se recharge puis termine."),
            ("obstacle_avoidance", "Éviter les obstacles", "Il contourne les chaussures et les câbles au lieu de les pousser."),
            ("tight_mopping", "Lavage soigné", "Des allers-retours plus serrés avec la serpillière. C'est plus long."),
            ("mop_cleaning_remainder", "Rappel pour laver la serpillière", "En minutes de lavage. 0 pour ne pas être prévenu."),
            ("child_lock", "Bloquer les boutons du robot", "Utile avec des enfants ou un animal."),
        ]),
    ]
    static let known = Set(groups.flatMap { $0.2.map(\.key) })

    var body: some View {
        ForEach(Self.groups, id: \.0) { title, symbol, rows in
            let list = rows.compactMap { r in device.dreame(r.key).flatMap { $0.isKnown ? (r, $0) : nil } }.filter { r, _ in !r.key.hasPrefix("dnd_") || device.dreame("dnd")?.isOn == true }
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Label(title, systemImage: symbol).font(.headline).padding(.bottom, 6)
                    ForEach(Array(list.enumerated()), id: \.element.1.id) { i, x in
                        if i > 0 { Divider() }
                        RobotRow(entity: x.1, label: x.0.name, help: x.0.help.isEmpty ? nil : x.0.help)
                    }
                }
                .card()
            }
        }
        let e = device.primary
        if e.robotCan(.locate) || home.canRobot("remote_control_move_step") {
            HStack(spacing: 10) {
                if e.robotCan(.locate) { ActionButton("Le trouver", "speaker.wave.2.fill") { home.call(e, "locate"); home.say("Le robot va sonner.") } }
                if home.canRobot("remote_control_move_step") { ActionButton("Télécommande", "dpad.fill") { nav.sheet = .remote }.disabled(e.isOn) }
            }
            .card()
        }
    }
}

struct RobotHistory: View {
    let device: Device
    @State private var all = false
    var body: some View {
        let l = device.pastCleanings
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Label("Derniers ménages", systemImage: "clock.arrow.circlepath").font(.headline).padding(.bottom, 6)
                ForEach(Array(l.prefix(all ? 30 : 4).enumerated()), id: \.element.id) { i, p in
                    if i > 0 { Divider() }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.date.formatted(.dateTime.weekday(.wide).day().month().hour().minute().locale(Labels.fr)).capitalizedFirst).font(.subheadline)
                            if !p.done { Text("Interrompu").font(.footnote).foregroundStyle(.orange) }
                        }
                        Spacer()
                        Text("\(p.area) · \(p.minutes)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 46)
                }
                if l.count > 4 { Button(all ? "Réduire" : "Tout voir") { withAnimation(.snappy) { all.toggle() } }.font(.subheadline).padding(.top, 8) }
            }
            .card()
        }
    }
}

private extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }

/// Pour le sortir d'un coin, ou l'amener quelque part.
struct RobotRemote: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let device: Device
    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Text("Un appui le fait avancer ou tourner un peu. Reste à côté de lui, et fais attention aux escaliers.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                    GridRow { Color.clear.frame(width: 1, height: 1); pad("Avancer", "arrow.up", 100, 0); Color.clear.frame(width: 1, height: 1) }
                    GridRow { pad("Tourner à gauche", "arrow.turn.up.left", 0, 64); Image(systemName: "robotic.vacuum.fill").font(.system(size: 34)).foregroundStyle(Color.robot); pad("Tourner à droite", "arrow.turn.up.right", 0, -64) }
                    GridRow { Color.clear.frame(width: 1, height: 1); pad("Reculer", "arrow.down", -100, 0); Color.clear.frame(width: 1, height: 1) }
                }
                Button("Le renvoyer à sa base", systemImage: "house.fill") { home.set(device.primary, on: false); dismiss() }.glassButton()
            }
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Télécommande").inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
        .sheetSize(420, 480)
    }
    private func pad(_ t: String, _ s: String, _ v: Int, _ r: Int) -> some View {
        Button { Haptic.tap(); home.perform { try await home.robot(device, "remote_control_move_step", ["velocity": JSON(v), "rotation": JSON(r)]) } } label: {
            Image(systemName: s).font(.title2.weight(.semibold)).frame(width: 72, height: 72).background(.quaternary.opacity(0.7), in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).accessibilityLabel(t)
    }
}
