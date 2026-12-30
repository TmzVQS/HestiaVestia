import SwiftUI
import Charts

struct DeviceView: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    let id: String
    @State private var editing = false

    var body: some View {
        if let d = home.device(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !d.isAvailable {
                        Label(d.kind == .light ? "Injoignable. L'interrupteur mural est peut-être coupé." : "Injoignable. Vérifie qu'il est branché et connecté au Wi-Fi.", systemImage: "wifi.slash")
                            .font(.subheadline).foregroundStyle(.secondary).card()
                    }
                    Group {
                        switch d.kind {
                        case .light: LightControls(device: d)
                        case .purifier: PurifierControls(device: d)
                        case .fan: FanControls(device: d)
                        case .vacuum: VacuumControls(device: d)
                        case .climate: ClimateControls(device: d)
                        case .cover, .valve: CoverControls(device: d)
                        case .media: MediaControls(device: d)
                        case .humidifier: HumidifierControls(device: d)
                        case .mower: MowerControls(device: d)
                        case .alarm: AlarmControls(device: d)
                        case .camera: CameraControls(device: d)
                        default: PlainControls(device: d)
                        }
                    }
                    .disabled(!d.isAvailable)
                    ScenarioLinks(device: d)
                    DeviceEnergy(device: d)
                    EntityList(device: d)
                }
                .padding(.horizontal).padding(.bottom, 30).column(720)
            }
            .page()
            .navigationTitle(d.name).inlineTitle()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(home.isFavorite(d) ? "Retirer des favoris" : "Ajouter aux favoris", systemImage: home.isFavorite(d) ? "star.fill" : "star") { home.toggleFavorite(d) }
                }
                ToolbarItem(placement: .primaryAction) { Button("Modifier", systemImage: "pencil") { editing = true }.disabled(!d.isRegistered) }
            }
            .sheet(isPresented: $editing) { DeviceEditor(device: d) }
        } else {
            ContentUnavailableView("Appareil introuvable", systemImage: "questionmark.square.dashed", description: Text("Il a été retiré de Home Assistant."))
        }
    }
}

struct PowerButton: View {
    @Environment(Home.self) private var home
    let entity: Entity
    let tint: Color
    var body: some View {
        Button { Haptic.tap(); home.toggle(entity) } label: {
            Image(systemName: "power").font(.system(size: 26, weight: .semibold))
                .foregroundStyle(entity.isOn ? AnyShapeStyle(.black.opacity(0.75)) : AnyShapeStyle(.secondary))
                .frame(width: 68, height: 68)
                .background(entity.isOn ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(.quaternary), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entity.isOn ? "Éteindre" : "Allumer")
    }
}

// MARK: Lampe

private struct LightControls: View {
    @Environment(Home.self) private var home
    let device: Device
    @State private var level = 1.0
    @State private var kelvin = 3000.0
    @State private var hue = 0.0
    @State private var sat = 0.0
    @State private var colorTab = false
    @State private var touching = false
    @State private var throttle = Throttle()
    private var e: Entity { device.primary }
    private var modes: Set<String> { Set(e["supported_color_modes"].strings) }
    private var hasWhite: Bool { modes.contains("color_temp") }
    private var hasColor: Bool { !modes.isDisjoint(with: ["hs", "rgb", "xy", "rgbw", "rgbww"]) }
    private var dimmable: Bool { modes.isEmpty || modes != ["onoff"] }

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 18) {
                PowerButton(entity: e, tint: e.glow)
                VStack(alignment: .leading, spacing: 3) {
                    Text(e.isOn ? "Allumée" : "Éteinte").font(.title2.weight(.semibold))
                    Text(e.changed, format: .relative(presentation: .named).locale(Labels.fr)).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
            }
            if dimmable {
                LevelSlider(label: "Luminosité", symbol: "sun.max.fill", tint: e.isOn ? e.glow : .lamp, value: $level, range: 0.01...1) { v, final in
                    touching = !final
                    let b = max(1, (v * 255).rounded())
                    throttle.run(final: final) { home.call(e, "turn_on", ["brightness_pct": JSON(max(1, Int((v * 100).rounded())))], expect: "on", ["brightness": JSON(b)]) }
                }
            }
            if hasWhite && hasColor {
                Picker("Type de lumière", selection: $colorTab) { Text("Blancs").tag(false); Text("Couleurs").tag(true) }.pickerStyle(.segmented).labelsHidden()
            }
            if hasWhite && !(colorTab && hasColor) {
                let r = (e["min_color_temp_kelvin"].double ?? 2000)...max((e["min_color_temp_kelvin"].double ?? 2000) + 1, e["max_color_temp_kelvin"].double ?? 6500)
                LevelSlider(label: "Température du blanc", symbol: "thermometer.sun.fill", tint: .lamp,
                            gradient: stride(from: r.lowerBound, through: r.upperBound, by: (r.upperBound - r.lowerBound) / 5).map { Color(kelvin: $0) },
                            value: $kelvin, range: r, step: 50, format: { "\(Int($0)) K" }) { v, final in
                    touching = !final
                    throttle.run(final: final) { home.call(e, "turn_on", ["color_temp_kelvin": JSON(v)], expect: "on", ["color_temp_kelvin": JSON(v), "color_mode": "color_temp"]) }
                }
                Chips(items: [2200, 2700, 4000, 5500].filter { r.contains(Double($0)) }, selected: e.isOn && e["color_mode"].string == "color_temp" ? Int(kelvin) : nil, tint: .orange,
                      label: { [2200: "Bougie", 2700: "Chaud", 4000: "Neutre", 5500: "Jour"][$0] ?? "\($0) K" }) { k in
                    home.call(e, "turn_on", ["color_temp_kelvin": JSON(k)], expect: "on", ["color_temp_kelvin": JSON(k), "color_mode": "color_temp"])
                }
            }
            if hasColor && (colorTab || !hasWhite) {
                ColorPad(hue: $hue, sat: $sat) { final in
                    touching = !final
                    let hs: JSON = [JSON((hue * 360).rounded()), JSON((sat * 100).rounded())]
                    throttle.run(final: final) { home.call(e, "turn_on", ["hs_color": hs], expect: "on", ["hs_color": hs, "color_mode": "hs"]) }
                }
            }
        }
        .card()
        .onAppear { sync(); colorTab = hasColor && e["color_mode"].string != nil && e["color_mode"].string != "color_temp" }
        .onChange(of: e.attributes) { if !touching { sync() } }
    }

    private func sync() {
        if e.isOn { level = max(0.01, e.brightness) }
        if let k = e["color_temp_kelvin"].double { kelvin = k }
        let hs = e["hs_color"].array
        if hs.count == 2 { hue = (hs[0].double ?? 0) / 360; sat = (hs[1].double ?? 0) / 100 }
    }
}

/// Nuancier : teinte en largeur, intensité en hauteur.
struct ColorPad: View {
    @Binding var hue: Double
    @Binding var sat: Double
    var onChange: (Bool) -> Void
    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    LinearGradient(colors: stride(from: 0.0, through: 1, by: 1 / 12).map { Color(hue: $0, saturation: 1, brightness: 1) }, startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .bottom, endPoint: .top)
                    Circle().fill(Color(hue: hue, saturation: sat, brightness: 1)).stroke(.white, lineWidth: 3).frame(width: 30, height: 30).shadow(radius: 3)
                        .offset(x: hue * g.size.width - 15, y: (1 - sat) * g.size.height - 15)
                }
                .clipShape(.rect(cornerRadius: 20))
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { set($0.location, g.size); onChange(false) }.onEnded { set($0.location, g.size); onChange(true) })
            }
            .frame(height: 170)
            .accessibilityElement()
            .accessibilityLabel("Couleur")
            .accessibilityValue("Teinte \(Int(hue * 360)) degrés, intensité \(Int(sat * 100)) %")
            .accessibilityAdjustableAction { hue = (hue + ($0 == .increment ? 0.05 : 0.95)).truncatingRemainder(dividingBy: 1); if sat < 0.2 { sat = 1 }; onChange(true) }
            HStack(spacing: 0) {
                ForEach([("Rouge", 0.0), ("Orange", 0.07), ("Jaune", 0.14), ("Vert", 0.36), ("Turquoise", 0.5), ("Bleu", 0.62), ("Violet", 0.76), ("Rose", 0.9)], id: \.0) { n, h in
                    Button { hue = h; sat = 0.9; onChange(true) } label: {
                        Circle().fill(Color(hue: h, saturation: 0.85, brightness: 1)).frame(width: 30, height: 30).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityLabel(n)
                }
            }
        }
    }
    private func set(_ p: CGPoint, _ s: CGSize) {
        hue = min(max(p.x / s.width, 0), 0.999)
        sat = 1 - min(max(p.y / s.height, 0), 1)
    }
}

// MARK: Air

private struct SpeedControl: View {
    @Environment(Home.self) private var home
    let device: Device
    @State private var speed = 0.5
    @State private var touching = false
    @State private var throttle = Throttle()
    private var e: Entity { device.primary }
    var body: some View {
        VStack(spacing: 14) {
            let presets = e["preset_modes"].strings
            if !presets.isEmpty {
                Chips(items: presets, selected: e.isOn ? e["preset_mode"].string : nil, tint: device.kind.tint, label: Labels.preset) { p in
                    home.call(e, "set_preset_mode", ["preset_mode": .string(p)], expect: "on", ["preset_mode": .string(p)])
                }
            }
            if e["percentage"].double != nil || e["percentage_step"].double != nil {
                let step = max(0.01, (e["percentage_step"].double ?? 1) / 100)
                LevelSlider(label: "Vitesse", symbol: "wind", tint: device.kind.tint, value: $speed, step: step) { v, final in
                    touching = !final
                    // Un ventilateur accélère lentement : inutile de l'inonder de commandes.
                    if final {
                        let p = Int((v * 100).rounded())
                        home.call(e, "set_percentage", ["percentage": JSON(p)], expect: p > 0 ? "on" : "off", ["percentage": JSON(p)])
                    }
                }
            }
        }
        .onAppear { sync() }
        .onChange(of: e.attributes) { if !touching { sync() } }
        .onChange(of: e.state) { if !touching { sync() } }
    }
    private func sync() { speed = e.isOn ? (e["percentage"].double ?? 0) / 100 : 0 }
}

private struct PurifierControls: View {
    @Environment(Home.self) private var home
    let device: Device
    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 20) {
                if let p = device.pm25, let v = p.number {
                    let g = AirQuality.pm25(v)
                    Gauge270(value: v / 100, text: "\(Int(v))", unit: "µg/m³ PM2,5", color: g.level.color).frame(width: 148, height: 148)
                        .accessibilityElement(children: .combine)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(g.label).font(.title2.weight(.semibold))
                        Text(g.advice).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        PowerButton(entity: device.primary, tint: .air).padding(.top, 4)
                    }
                } else {
                    PowerButton(entity: device.primary, tint: .air)
                    Text(device.primary.isOn ? "Allumé" : "Éteint").font(.title2.weight(.semibold))
                }
                Spacer(minLength: 0)
            }
            SpeedControl(device: device)
        }
        .card()
        let extra = [device.temperature, device.humidity].compactMap { $0 }.filter(\.isKnown)
        if !extra.isEmpty { HStack(spacing: 12) { ForEach(extra) { MeasureCard(entity: $0, device: device) } } }
        CareCard(device: device)
    }
}

struct MeasureCard: View {
    let entity: Entity
    let device: Device
    var body: some View {
        NavigationLink(value: Route.sensor(entity.id)) {
            VStack(alignment: .leading, spacing: 4) {
                Label(device.label(entity), systemImage: SensorSymbol.of(entity)).font(.footnote.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                Text(Labels.state(entity)).font(.system(.title2, design: .rounded).weight(.semibold)).monospacedDigit()
                if let v = entity.number {
                    if let g = AirQuality.grade(entity, v) { Text(g.label).font(.footnote).foregroundStyle(g.level.color) }
                }
            }
            .card(20, padding: 14)
        }
        .buttonStyle(.plain)
    }
}

enum SensorSymbol {
    @MainActor static func of(_ e: Entity) -> String {
        switch e.deviceClass {
        case "temperature": return "thermometer.medium"
        case "humidity": return "humidity.fill"
        case "pm25", "pm10", "aqi": return "aqi.medium"
        case "battery": return "battery.75percent"
        case "power", "energy", "current", "voltage": return "bolt.fill"
        case "illuminance": return "sun.max.fill"
        case "carbon_dioxide", "volatile_organic_compounds": return "carbon.dioxide.cloud.fill"
        case "occupancy", "presence", "motion": return "figure.walk.motion"
        case "door", "window", "opening": return "door.left.hand.open"
        case "duration", "timestamp": return "clock.fill"
        case "area": return "square.dashed"
        default: break
        }
        return switch e.domain {
        case "switch": "switch.2"
        case "select": "list.bullet"
        case "number": "slider.horizontal.3"
        case "button": "hand.tap.fill"
        default: "gauge.with.dots.needle.33percent"
        }
    }
}

private struct FanControls: View {
    @Environment(Home.self) private var home
    let device: Device
    private var e: Entity { device.primary }
    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 18) {
                PowerButton(entity: e, tint: .breeze)
                VStack(alignment: .leading, spacing: 3) {
                    Text(e.isOn ? "En marche" : "Arrêté").font(.title2.weight(.semibold))
                    Text(e.changed, format: .relative(presentation: .named).locale(Labels.fr)).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
            }
            SpeedControl(device: device)
            if let o = e["oscillating"].bool {
                Toggle("Oscillation", systemImage: "arrow.left.and.right", isOn: Binding(get: { o }, set: { v in home.call(e, "oscillate", ["oscillating": .bool(v)], expect: nil, ["oscillating": .bool(v)]) }))
                    .labelsHidden().trailing(Label("Oscillation", systemImage: "arrow.left.and.right"))
            }
        }
        .card()
    }
}

// MARK: Robot

private struct VacuumControls: View {
    @Environment(Home.self) private var home
    let device: Device
    @State private var rooms: Set<Int> = []
    private var e: Entity { device.primary }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                Image(systemName: "robotic.vacuum.fill").font(.system(size: 30)).foregroundStyle(e.isOn ? Color.robot : .secondary).frame(width: 60, height: 60).background(.quaternary.opacity(0.6), in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    Text(Labels.state(e)).font(.title2.weight(.semibold))
                    if let b = device.battery, b.isKnown { Label(Labels.state(b), systemImage: "battery.75percent").font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            if device.map != nil { PlanCanvas(vacuum: device, selection: $rooms, showDevices: false).frame(maxHeight: 420) }
            HStack(spacing: 10) {
                // En route, jamais de bouton qui relance le nettoyage : on le toucherait en voulant arrêter le robot.
                if e.isOn {
                    if e.robotCan(.pause) { action("Pause", "pause.fill", prominent: true) { home.call(e, "pause", expect: "paused") } }
                    else if e.robotCan(.stop) { action("Arrêter", "stop.fill", prominent: true) { home.call(e, "stop", expect: "idle") } }
                } else {
                    action(rooms.isEmpty ? (e.state == "paused" ? "Reprendre" : "Tout nettoyer") : "Nettoyer \(rooms.count) pièce\(rooms.count > 1 ? "s" : "")", "play.fill", prominent: true) {
                        if rooms.isEmpty { home.set(e, on: true) } else { home.cleanRooms(device, rooms.sorted()); rooms = [] }
                    }
                }
                action(e.state == "returning" ? "Il rentre" : "Base", "house.fill", prominent: e.state == "cleaning" && !e.robotCan(.pause) && !e.robotCan(.stop)) { home.set(e, on: false) }.disabled(["docked", "returning"].contains(e.state))
                if e.robotCan(.locate) { action("Le trouver", "speaker.wave.2.fill") { home.call(e, "locate"); home.say("Le robot va sonner.") } }
            }
            let speeds = e["fan_speed_list"].strings
            if speeds.isEmpty, let m = device.xiaomi("cleaning_mode") { OptionChips(title: "Aspiration", entity: m, tint: .robot) }
            let own = device.dreame("customized_cleaning")?.isOn == true
            if own { Text("L'aspiration et l'eau se règlent pièce par pièce, plus bas.").font(.subheadline).foregroundStyle(.secondary) }
            if !own, let m = device.dreame("water_volume") { OptionChips(title: "Eau de la serpillière", entity: m, tint: .breeze) }
            if !own, let m = device.dreame("cleaning_mode") { OptionChips(title: "Mode", entity: m, tint: .robot) }
            if let m = device.xiaomi("mop_mode") { OptionChips(title: "Eau de la serpillière", entity: m, tint: .breeze) }
            if !speeds.isEmpty, !own {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Aspiration").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    Chips(items: speeds, selected: e["fan_speed"].string, tint: .robot, label: Labels.preset) { s in
                        home.call(e, "set_fan_speed", ["fan_speed": .string(s)], expect: nil, ["fan_speed": .string(s)])
                    }
                }
            }
        }
        .card()
        CareCard(device: device)
        RobotRooms(device: device)
    }
    private func action(_ t: String, _ s: String, prominent: Bool = false, _ go: @escaping () -> Void) -> some View { ActionButton(t, s, prominent: prominent, tint: .robot, go: go) }
}

// MARK: Sections communes

private struct ScenarioLinks: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    let device: Device
    var body: some View {
        let ids = Set(device.entities.map(\.id))
        let used = home.scenarios.filter { !ids.isDisjoint(with: $0.usedEntities) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Scénarios").font(.headline)
                Spacer()
                if device.primary.canToggle {
                    Button("Créer", systemImage: "plus") {
                        nav.newScenario(Scenario(name: "", icon: device.kind.symbol, mode: .always, steps: [device.kind == .light ? .light(entities: [device.primary.id], brightness: 80, color: nil) : .power(entities: [device.primary.id], on: true)]))
                    }.buttonStyle(.borderless).font(.subheadline)
                }
            }
            if used.isEmpty { Text("Aucun scénario n'utilise cet appareil.").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(used) { s in
                Button { nav.sheet = .scenario(s, new: false) } label: {
                    HStack { Image(systemName: s.icon).foregroundStyle(.tint).frame(width: 28); Text(s.name); Spacer(); Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary) }.frame(minHeight: 32).contentShape(.rect)
                }.buttonStyle(.plain)
            }
        }
        .card()
    }
}

private struct DeviceEnergy: View {
    @Environment(Home.self) private var home
    let device: Device
    @State private var editing = false
    var body: some View {
        let src = home.energy.source(device)
        if src != .unknown || device.primary.canToggle {
            let week = home.energy.total(device, in: DateInterval(start: Date().addingTimeInterval(-7 * 86_400), end: Date()))
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Énergie").font(.headline)
                    Spacer()
                    switch src {
                    case .estimate, .unknown: Button(src == .unknown ? "Indiquer sa puissance" : "Ajuster") { editing = true }.buttonStyle(.borderless).font(.subheadline)
                    default: Text("Mesurée").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if src == .unknown { Text("Cet appareil n'annonce pas sa consommation.").font(.subheadline).foregroundStyle(.secondary) } else {
                    HStack(spacing: 24) {
                        if let w = home.energy.watts(device) { stat("Maintenant", Labels.watts(w)) }
                        stat("7 derniers jours", Labels.energy(week.wh))
                        stat("Coût", Labels.euros(week.cost))
                    }
                    if case .estimate = src { Text("Estimation d'après son état : cet appareil n'a pas de compteur.").font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .card()
            .sheet(isPresented: $editing) { ProfileEditor(device: device) }
        }
    }
    private func stat(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(t).font(.caption).foregroundStyle(.secondary); Text(v).font(.headline.monospacedDigit()) }.accessibilityElement(children: .combine)
    }
}

struct ProfileEditor: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let device: Device
    @State private var max = 10.0
    @State private var standby = 1.0
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Au maximum (W)") { TextField("W", value: $max, format: .number.locale(Labels.fr)).multilineTextAlignment(.trailing).decimalPad() }
                    LabeledContent("Éteint, en veille (W)") { TextField("W", value: $standby, format: .number.locale(Labels.fr)).multilineTextAlignment(.trailing).decimalPad() }
                } footer: { Text("La puissance maximale est écrite sur l'appareil ou sa boîte. Pour une vraie mesure, une prise connectée avec compteur reste la plus fiable. Les dix derniers jours seront recalculés.") }
                if PowerProfile.standard(device.kind) != nil { Button("Remettre les valeurs de départ") { home.setProfile(nil, for: device); dismiss() } }
            }
            .formStyle(.grouped).navigationTitle(device.name).inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { home.setProfile(PowerProfile(max: max, standby: standby), for: device); dismiss() }.disabled(!(max > 0 && max <= 10_000 && standby >= 0 && standby <= max)) }
            }
        }
        .sheetSize(440, 360)
        .onAppear { if case .estimate(let p) = home.energy.source(device) { max = p.max; standby = p.standby } }
    }
}

extension View {
    @ViewBuilder func decimalPad() -> some View {
        #if os(iOS)
        keyboardType(.decimalPad)
        #else
        self
        #endif
    }
}

/// Tout ce que l'appareil sait faire d'autre : l'utile d'abord, le reste derrière « Avancé ».
private struct EntityList: View {
    let device: Device
    @State private var advanced = false
    private static let quick: Set<String> = ["cleaning_mode", "mop_mode"]
    private static let robot: Set<String> = ["cleaning_mode", "water_volume", "suction_level", "customized_cleaning", "cleaning_sequence"]
    var body: some View {
        let shown = Set(device.consumables.map(\.id) + [device.primary.id])
        let rest = device.entities.filter { !shown.contains($0.id) && $0.domain != "camera" }.map { ($0, device.place($0)) }
        // Une mesure ou un réglage que l'appareil ne remplit pas n'apprend rien.
        let measures = rest.filter { $0.1 == .measure && $0.0.isKnown }.map(\.0)
        let settings = rest.filter { $0.1 == .setting && ($0.0.isKnown || $0.0.domain == "button") && !Self.quick.contains(Catalog.key($0.0.id) ?? "") && !($0.0.registry.platform == "dreame_vacuum" && Self.robot.contains($0.0.registry.translationKey ?? "")) }.map(\.0)
        let more = rest.filter { $0.1 == .advanced && $0.0.isKnown }.map(\.0)
        if !measures.isEmpty { group("Mesures", measures) }
        if !settings.isEmpty { group("Réglages de l'appareil", settings) }
        if !more.isEmpty {
            DisclosureGroup(isExpanded: $advanced) {
                if advanced { rows(more).padding(.top, 8) }
            } label: { Text("Avancé").font(.headline).frame(minHeight: 28) }
            .card()
        }
        if !device.model.isEmpty { Text([device.maker, device.model].filter { !$0.isEmpty }.joined(separator: " · ")).font(.footnote).foregroundStyle(.tertiary).textSelection(.enabled).frame(maxWidth: .infinity) }
    }
    private func group(_ t: String, _ list: [Entity]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(t).font(.headline).padding(.bottom, 6)
            rows(list)
        }
        .card()
    }
    private func rows(_ list: [Entity]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.id) { i, e in
                if i > 0 { Divider() }
                EntityRow(entity: e, label: device.label(e))
            }
        }
    }
}

extension View {
    /// Le nom à gauche, la commande à droite, comme dans Réglages. Le nom reste lu par VoiceOver avec la commande.
    func trailing(_ title: some View) -> some View { HStack { title.accessibilityHidden(true); Spacer(minLength: 12); self } }
}

/// Chaque pièce du robot garde ses propres réglages quand « Nettoyage personnalisé » est actif.
private struct RobotRooms: View {
    @Environment(Home.self) private var home
    let device: Device
    private static let order = ["cleaning_mode", "suction_level", "water_volume", "cleaning_times", "order", "floor_material", "name"]
    private static let names = ["cleaning_mode": "Mode", "suction_level": "Aspiration", "water_volume": "Eau", "cleaning_times": "Passages", "order": "Ordre", "floor_material": "Sol", "name": "Type de pièce"]
    var body: some View {
        let rooms = Dictionary(grouping: device.entities.filter { $0.isKnown && $0.registry.platform == "dreame_vacuum" }) { Catalog.robotRoom($0.id) ?? 0 }.filter { $0.key > 0 }
        if let c = device.dreame("customized_cleaning"), !rooms.isEmpty {
            let names = Dictionary((device.map.flatMap { VacuumMap($0) }?.rooms ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { $1 })
            VStack(alignment: .leading, spacing: 0) {
                Text("Pièce par pièce").font(.headline).padding(.bottom, 6)
                EntityRow(entity: c, label: "Des réglages propres à chaque pièce")
                if c.isOn {
                    if let s = device.dreame("cleaning_sequence"), s.isKnown { Divider(); EntityRow(entity: s, label: "Suivre l'ordre des pièces") }
                    ForEach(rooms.keys.sorted(), id: \.self) { id in
                        Divider()
                        DisclosureGroup {
                            ForEach((rooms[id] ?? []).sorted { rank($0) < rank($1) }, id: \.id) { e in EntityRow(entity: e, label: Self.names[e.registry.translationKey ?? ""] ?? device.label(e)) }
                        } label: { Text(names[id] ?? "Pièce \(id)").font(.subheadline.weight(.medium)).frame(minHeight: 46) }
                    }
                }
            }
            .card()
        }
    }
    private func rank(_ e: Entity) -> Int { Self.order.firstIndex(of: e.registry.translationKey ?? "") ?? 99 }
}

struct EntityRow: View {
    @Environment(Home.self) private var home
    let entity: Entity
    let label: String
    private var e: Entity { entity }
    var body: some View {
        Group {
            switch e.domain {
            case "sensor":
                if e.number != nil && !e.unit.isEmpty {
                    NavigationLink(value: Route.sensor(e.id)) { HStack { title; Spacer(); value; Image(systemName: "chart.xyaxis.line").font(.footnote).foregroundStyle(.tertiary) }.contentShape(.rect) }.buttonStyle(.plain)
                } else { HStack { title; Spacer(); value } }
            case "switch", "light", "fan", "input_boolean", "siren", "humidifier":
                Toggle(isOn: Binding(get: { e.isOn }, set: { home.set(e, on: $0) })) { title }.labelsHidden().trailing(title)
            case "select" where Set(e["options"].strings.map { $0.lowercased() }) == ["open", "close"]:
                // Xiaomi écrit « Open » et « Close » pour un simple interrupteur.
                Toggle(isOn: Binding(get: { e.state.lowercased() == "open" }, set: { v in
                    if let o = e["options"].strings.first(where: { $0.lowercased() == (v ? "open" : "close") }) { home.call(e, "select_option", ["option": .string(o)], expect: o) }
                })) { title }.labelsHidden().trailing(title)
            case "text" where TimeRow.minutes(e.state) != nil, "time": TimeRow(entity: e, label: label)
            case "select", "input_select":
                Picker(selection: Binding(get: { e.state }, set: { home.call(e, "select_option", ["option": .string($0)], expect: $0) })) {
                    if !e["options"].strings.contains(e.state) { Text(Labels.option(e, e.state)).tag(e.state) }
                    ForEach(e["options"].strings, id: \.self) { Text(Labels.option(e, $0)).tag($0) }
                } label: { title }
                .pickerStyle(.menu).labelsHidden().trailing(title)
            case "number", "input_number": NumberRow(entity: e, label: label)
            case "button":
                HStack { title; Spacer(); Button("Lancer") { home.call(e, "press"); home.say("Commande envoyée.") }.buttonStyle(.bordered).buttonBorderShape(.capsule) }
            default: HStack { title; Spacer(); value }
            }
        }
        .frame(minHeight: 46)
        .disabled(!e.isAvailable)
    }
    private var title: some View { Text(label).font(.subheadline) }
    private var value: some View { Text(Labels.state(e)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
}

private struct NumberRow: View {
    @Environment(Home.self) private var home
    let entity: Entity
    let label: String
    @State private var v = 0.0
    @State private var editing = false
    var body: some View {
        let lo = entity["min"].double ?? 0, hi = max(lo + 1, entity["max"].double ?? 100), step = max(0.001, entity["step"].double ?? 1)
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(label).font(.subheadline); Spacer(); Text(Labels.value(v, entity.unit.isEmpty ? Catalog.entry(entity)?.unit ?? "" : entity.unit)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
            Slider(value: $v, in: lo...hi) { Text(label) } onEditingChanged: { on in
                editing = on
                if !on { v = min(hi, max(lo, lo + ((v - lo) / step).rounded() * step)); home.call(entity, "set_value", ["value": JSON(v)], expect: String(v)) }
            }.labelsHidden()
        }
        .padding(.vertical, 6)
        .onAppear { v = min(hi, max(lo, entity.number ?? lo)) }
        .onChange(of: entity.state) { if !editing { v = min(hi, max(lo, entity.number ?? lo)) } }
    }
}

/// Une heure de début ou de fin, que l'appareil garde sous forme de texte.
private struct TimeRow: View {
    @Environment(Home.self) private var home
    let entity: Entity
    let label: String
    static func minutes(_ s: String) -> Int? {
        let p = s.split(separator: ":").compactMap { Int($0) }
        return p.count >= 2 && (0..<24).contains(p[0]) && (0..<60).contains(p[1]) ? p[0] * 60 + p[1] : nil
    }
    var body: some View {
        let day = Calendar.current.startOfDay(for: Date())
        DatePicker(selection: Binding(get: { day.addingTimeInterval(Double(Self.minutes(entity.state) ?? 0) * 60) }, set: { d in
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            let t = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0) + (entity.domain == "time" ? ":00" : "")
            home.call(entity, "set_value", [entity.domain == "time" ? "time" : "value": .string(t)], expect: t)
        }), displayedComponents: .hourAndMinute) { Text(label).font(.subheadline) }
    }
}

private struct DeviceEditor: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    let device: Device
    @State private var name = ""
    @State private var area: String?
    @State private var busy = false
    var body: some View {
        NavigationStack {
            Form {
                TextField("Nom", text: $name)
                AreaPicker(area: $area)
            }
            .formStyle(.grouped).navigationTitle("Modifier").inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        busy = true
                        Task {
                            defer { busy = false }
                            do { try await home.update(device, name: name == device.name ? nil : name.trimmingCharacters(in: .whitespaces), area: .some(area)); dismiss() } catch { home.show(error) }
                        }
                    }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                }
            }
        }
        .sheetSize(440, 320)
        .onAppear { name = device.name; area = home.area(device.areaID)?.id }
    }
}

struct AreaPicker: View {
    @Environment(Home.self) private var home
    @Binding var area: String?
    @State private var adding = false
    @State private var new = ""
    var body: some View {
        Picker("Pièce", selection: $area) {
            Text("Aucune").tag(String?.none)
            ForEach(home.areas) { Text($0.name).tag(Optional($0.id)) }
        }
        Button("Nouvelle pièce", systemImage: "plus") { adding = true }
            .alert("Nouvelle pièce", isPresented: $adding) {
                TextField("Nom", text: $new)
                Button("Annuler", role: .cancel) { new = "" }
                Button("Créer") {
                    let n = new.trimmingCharacters(in: .whitespaces)
                    new = ""
                    if !n.isEmpty { home.perform { area = try await home.createArea(n) } }
                }
            }
    }
}
