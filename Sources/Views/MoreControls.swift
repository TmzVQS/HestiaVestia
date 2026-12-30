import SwiftUI

/// Les choix d'un réglage, à portée de doigt.
struct OptionChips: View {
    @Environment(Home.self) private var home
    let title: String
    let entity: Entity
    var tint: Color = .accentColor
    var body: some View {
        if entity.isKnown {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Chips(items: entity["options"].strings, selected: entity.state, tint: tint, label: { Labels.option(entity, $0) }) { o in
                    home.call(entity, "select_option", ["option": .string(o)], expect: o)
                }
            }
        }
    }
}

/// En-tête commun : l'icône ou le bouton marche, l'état, et depuis quand.
struct StateHeader<Trailing: View>: View {
    let device: Device
    var title: String?
    @ViewBuilder var trailing: Trailing
    init(device: Device, title: String? = nil, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) { self.device = device; self.title = title; self.trailing = trailing() }
    private var e: Entity { device.primary }
    var body: some View {
        HStack(spacing: 18) {
            if e.canToggle, !["cover", "valve", "lawn_mower"].contains(e.domain) { PowerButton(entity: e, tint: device.kind.tint) } else {
                Image(systemName: device.kind.symbol).font(.title).foregroundStyle(e.isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary)).frame(width: 60, height: 60).background(e.isOn ? AnyShapeStyle(device.kind == .sensor ? Color.green.gradient : device.kind.tint.gradient) : AnyShapeStyle(.quaternary), in: .circle)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title ?? Labels.state(e)).font(.title2.weight(.semibold))
                Text(e.changed, format: .relative(presentation: .named).locale(Labels.fr)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            trailing
        }
    }
}

/// Gros bouton d'action, avec son icône au-dessus du texte.
struct ActionButton: View {
    let title: String
    let symbol: String
    var prominent = false
    var tint: Color = .accentColor
    let go: () -> Void
    init(_ title: String, _ symbol: String, prominent: Bool = false, tint: Color = .accentColor, go: @escaping () -> Void) { self.title = title; self.symbol = symbol; self.prominent = prominent; self.tint = tint; self.go = go }
    var body: some View {
        Button { Haptic.tap(); go() } label: {
            VStack(spacing: 4) { Image(systemName: symbol).font(.body.weight(.semibold)); Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8) }
        }
        .buttonStyle(BigButton(fill: prominent ? tint : nil))
    }
}

/// Gros bouton des fiches : le même arrondi sur Mac, iPhone et iPad.
private struct BigButton: ButtonStyle {
    let fill: Color?
    @Environment(\.isEnabled) private var enabled
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .foregroundStyle(fill == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(fill.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary.opacity(over ? 0.12 : 0.08)), in: .rect(cornerRadius: 18, style: .continuous))
            .contentShape(.rect(cornerRadius: 18, style: .continuous))
            .opacity(enabled ? (c.isPressed ? 0.7 : 1) : 0.4)
            .onHover { over = $0 }
    }
}

struct PlainControls: View {
    let device: Device
    var body: some View { StateHeader(device: device).card() }
}

struct ClimateControls: View {
    @Environment(Home.self) private var home
    let device: Device
    @State private var target = 20.0
    @State private var touching = false
    private var e: Entity { device.primary }
    var body: some View {
        let lo = e["min_temp"].double ?? 5, hi = max(lo + 1, e["max_temp"].double ?? 35)
        VStack(alignment: .leading, spacing: 18) {
            StateHeader(device: device) {
                if let t = e["current_temperature"].double {
                    VStack(alignment: .trailing, spacing: 0) { Text(Labels.value(t, "°C")).font(.title2.weight(.semibold).monospacedDigit()); Text("mesurés").font(.caption).foregroundStyle(.secondary) }.accessibilityElement(children: .combine)
                }
            }
            if e["temperature"].double != nil {
                LevelSlider(label: "Température voulue", symbol: "thermometer.medium", tint: .orange, value: $target, range: lo...hi, step: e["target_temp_step"].double ?? 0.5, format: { Labels.value($0, "°C") }) { v, final in
                    touching = !final
                    if final { home.call(e, "set_temperature", ["temperature": JSON(v)], expect: nil, ["temperature": JSON(v)]) }
                }
            }
            modes("Mode", e.domain == "climate" ? e["hvac_modes"].strings : e["operation_list"].strings, e.domain == "climate" ? e.state : e["operation_mode"].string) { m in
                if e.domain == "climate" { home.call(e, "set_hvac_mode", ["hvac_mode": .string(m)], expect: m) } else { home.call(e, "set_operation_mode", ["operation_mode": .string(m)], expect: nil, ["operation_mode": .string(m)]) }
            }
            modes("Préréglage", e["preset_modes"].strings, e["preset_mode"].string) { m in home.call(e, "set_preset_mode", ["preset_mode": .string(m)], expect: nil, ["preset_mode": .string(m)]) }
            modes("Ventilation", e["fan_modes"].strings, e["fan_mode"].string) { m in home.call(e, "set_fan_mode", ["fan_mode": .string(m)], expect: nil, ["fan_mode": .string(m)]) }
        }
        .card()
        .onAppear(perform: sync)
        .onChange(of: e.attributes) { if !touching { sync() } }
    }
    private func sync() { if let t = e["temperature"].double { target = t } }
    @ViewBuilder private func modes(_ t: String, _ list: [String], _ now: String?, _ pick: @escaping (String) -> Void) -> some View {
        if list.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                Text(t).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Chips(items: list, selected: now, tint: .orange, label: { $0 == "off" ? "Arrêt" : Labels.word($0) }, pick: pick)
            }
        }
    }
}

struct CoverControls: View {
    @Environment(Home.self) private var home
    let device: Device
    @State private var position = 0.0
    @State private var touching = false
    private var e: Entity { device.primary }
    private func can(_ bit: Int) -> Bool { e["supported_features"].int.map { $0 & bit != 0 } ?? true }
    var body: some View {
        let valve = e.domain == "valve", noun = valve ? "valve" : "cover"
        VStack(spacing: 18) {
            StateHeader(device: device)
            HStack(spacing: 10) {
                ActionButton("Ouvrir", "arrow.up.to.line", prominent: true, tint: device.kind.tint) { home.set(e, on: true) }
                if can(8) { ActionButton("Arrêter", "stop.fill") { home.call(e, "stop_\(noun)") } }
                ActionButton("Fermer", "arrow.down.to.line", prominent: true, tint: device.kind.tint) { home.set(e, on: false) }
            }
            if can(4), e["current_position"].double != nil {
                LevelSlider(label: "Ouverture", symbol: "blinds.vertical.open", tint: device.kind.tint, value: $position) { v, final in
                    touching = !final
                    if final { let p = Int((v * 100).rounded()); home.call(e, "set_\(noun)_position", ["position": JSON(p)], expect: nil, ["current_position": JSON(p)]) }
                }
            }
        }
        .card()
        .onAppear(perform: sync)
        .onChange(of: e.attributes) { if !touching { sync() } }
    }
    private func sync() { position = (e["current_position"].double ?? 0) / 100 }
}

struct MediaControls: View {
    @Environment(Home.self) private var home
    let device: Device
    @State private var volume = 0.3
    @State private var touching = false
    private var e: Entity { device.primary }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            StateHeader(device: device)
            if let t = e["media_title"].string, e.isOn {
                VStack(alignment: .leading, spacing: 2) { Text(t).font(.headline).lineLimit(2); if let a = e["media_artist"].string { Text(a).font(.subheadline).foregroundStyle(.secondary) } }
            }
            HStack(spacing: 10) {
                ActionButton("Précédent", "backward.fill") { home.call(e, "media_previous_track") }
                ActionButton(e.state == "playing" ? "Pause" : "Lecture", e.state == "playing" ? "pause.fill" : "play.fill", prominent: true, tint: .pink) { home.call(e, "media_play_pause", expect: e.state == "playing" ? "paused" : "playing") }
                ActionButton("Suivant", "forward.fill") { home.call(e, "media_next_track") }
            }
            .disabled(!e.isOn)
            if e["volume_level"].double != nil {
                LevelSlider(label: "Volume", symbol: "speaker.wave.2.fill", tint: .pink, value: $volume) { v, final in
                    touching = !final
                    if final { home.call(e, "volume_set", ["volume_level": JSON(v)], expect: nil, ["volume_level": JSON(v)]) }
                }
            }
            let sources = e["source_list"].strings
            if !sources.isEmpty {
                Picker("Source", selection: Binding(get: { e["source"].string ?? "" }, set: { home.call(e, "select_source", ["source": .string($0)], expect: nil, ["source": .string($0)]) })) {
                    if !sources.contains(e["source"].string ?? "") { Text("Aucune").tag(e["source"].string ?? "") }
                    ForEach(sources, id: \.self) { Text($0).tag($0) }
                }
            }
        }
        .card()
        .onAppear(perform: sync)
        .onChange(of: e.attributes) { if !touching { sync() } }
    }
    private func sync() { if let v = e["volume_level"].double { volume = v } }
}

struct HumidifierControls: View {
    @Environment(Home.self) private var home
    let device: Device
    @State private var target = 50.0
    @State private var touching = false
    private var e: Entity { device.primary }
    var body: some View {
        let lo = e["min_humidity"].double ?? 30, hi = max(lo + 1, e["max_humidity"].double ?? 80)
        VStack(alignment: .leading, spacing: 18) {
            StateHeader(device: device) { if let h = e["current_humidity"].double { Text(Labels.value(h, "%")).font(.title2.weight(.semibold).monospacedDigit()).accessibilityLabel("Humidité mesurée") } }
            if e["humidity"].double != nil {
                LevelSlider(label: "Humidité voulue", symbol: "humidity.fill", tint: .breeze, value: $target, range: lo...hi, step: 1, format: { "\(Int($0)) %" }) { v, final in
                    touching = !final
                    if final { home.call(e, "set_humidity", ["humidity": JSON(Int(v))], expect: nil, ["humidity": JSON(Int(v))]) }
                }
            }
            let modes = e["available_modes"].strings
            if !modes.isEmpty { Chips(items: modes, selected: e["mode"].string, tint: .breeze, label: Labels.preset) { m in home.call(e, "set_mode", ["mode": .string(m)], expect: nil, ["mode": .string(m)]) } }
        }
        .card()
        .onAppear(perform: sync)
        .onChange(of: e.attributes) { if !touching { sync() } }
        CareCard(device: device)
    }
    private func sync() { if let h = e["humidity"].double { target = h } }
}

struct MowerControls: View {
    @Environment(Home.self) private var home
    let device: Device
    private var e: Entity { device.primary }
    var body: some View {
        VStack(spacing: 18) {
            StateHeader(device: device)
            HStack(spacing: 10) {
                if e.state == "mowing" { ActionButton("Pause", "pause.fill", prominent: true, tint: .green) { home.call(e, "pause", expect: "paused") } }
                else { ActionButton("Tondre", "play.fill", prominent: true, tint: .green) { home.set(e, on: true) } }
                ActionButton("Base", "house.fill") { home.set(e, on: false) }.disabled(e.state == "docked")
            }
        }
        .card()
        CareCard(device: device)
    }
}

struct AlarmControls: View {
    @Environment(Home.self) private var home
    let device: Device
    @State private var code = ""
    private var e: Entity { device.primary }
    private func can(_ bit: Int) -> Bool { (e["supported_features"].int ?? 3) & bit != 0 }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            StateHeader(device: device)
            // Le code sert une fois : il n'est gardé nulle part.
            if !e["code_format"].isNull { SecretField("Code de l'alarme", text: $code) }
            HStack(spacing: 10) {
                if e.state == "disarmed" {
                    if can(2) { ActionButton("Je pars", "figure.walk", prominent: true, tint: .red) { send("alarm_arm_away") } }
                    if can(1) { ActionButton("Je reste", "house.fill") { send("alarm_arm_home") } }
                    if can(4) { ActionButton("Nuit", "moon.fill") { send("alarm_arm_night") } }
                } else { ActionButton("Désarmer", "lock.open.fill", prominent: true, tint: .green) { send("alarm_disarm") } }
            }
        }
        .card()
    }
    private func send(_ s: String) { home.call(e, s, code.isEmpty ? [:] : ["code": .string(code)]); code = "" }
}

/// Image de la caméra, renouvelée toutes les deux secondes tant qu'elle est à l'écran.
struct CameraControls: View {
    @Environment(Home.self) private var home
    let device: Device
    @State private var image: CGImage?
    @State private var failed = false
    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
            else if failed { Label("Pas d'image pour l'instant", systemImage: "video.slash").foregroundStyle(.secondary) }
            else { ProgressView() }
        }
        .aspectRatio(16 / 9, contentMode: .fit).clipShape(.rect(cornerRadius: 22))
        .accessibilityLabel("Image de \(device.name)")
        .task(id: device.primary.id) {
            while !Task.isCancelled {
                if let d = try? await home.backend.data("api/camera_proxy/\(device.primary.id)"), let s = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) { image = i; failed = false } else { failed = image == nil }
                try? await Task.sleep(for: .seconds(failed ? 10 : 2))
            }
        }
    }
}
