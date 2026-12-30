import SwiftUI

struct HomeView: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    @State private var newAmbiance = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                StatusStrip()
                if case .offline(let e) = home.status { OfflineCard(error: e) }
                SetupCard()
                ForEach(home.notices) { n in NoticeCard(notice: n) }
                InsightsCard()
                AmbianceRow { newAmbiance = true }
                DeviceSections()
            }
            .padding(.horizontal).padding(.bottom, 30)
            .column()
        }
        .background { Sky().ignoresSafeArea() }
        .background(Color.canvas)
        .navigationTitle(home.config["location_name"].string ?? "Maison")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Ajouter un appareil", systemImage: "lightbulb") { nav.sheet = .addDevice }
                    Button("Créer un scénario", systemImage: "wand.and.stars") { nav.newScenario(nil) }
                    Button("Créer une ambiance", systemImage: "sparkles") { newAmbiance = true }
                    Button("Gérer les pièces", systemImage: "square.split.bottomrightquarter") { nav.sheet = .rooms }
                } label: { Label("Ajouter", systemImage: "plus") }
            }
            #if os(iOS)
            ToolbarItem(placement: .primaryAction) { Button("Réglages", systemImage: "gearshape") { nav.sheet = .settings } }
            #endif
        }
        .sheet(isPresented: $newAmbiance) { AmbianceEditor() }
        .refreshable { await home.backend.wake(); await home.energy.refresh(home, force: true) }
    }
}

// Trois vues à part : une mesure qui change ne redessine plus tout l'accueil.
private struct InsightsCard: View {
    @Environment(Home.self) private var home
    @State private var allInsights = false
    var body: some View {
        let all = home.insights
        if !all.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array((allInsights ? all : Array(all.prefix(2))).enumerated()), id: \.element.id) { i, x in
                    if i > 0 { Divider().padding(.leading, 56) }
                    InsightRow(insight: x)
                }
                if all.count > 2 {
                    Divider()
                    Button(allInsights ? "Réduire" : "Voir les \(all.count - 2) autres") { withAnimation(.snappy) { allInsights.toggle() } }
                        .buttonStyle(.plain).font(.subheadline.weight(.medium)).foregroundStyle(.tint).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                }
            }
            .background(Color.tile, in: .rect(cornerRadius: 22))
        }
    }
}

private struct AmbianceRow: View {
    @Environment(Home.self) private var home
    let create: () -> Void
    var body: some View {
        if !home.ambiances.isEmpty {
            SectionTitle("Ambiances") { Button("Créer", action: create).buttonStyle(.borderless) }
            ScrollView(.horizontal) {
                HStack(spacing: 10) { ForEach(home.ambiances) { AmbianceButton(scene: $0) } }
            }
            .scrollIndicators(.hidden).scrollClipDisabled()
        }
    }
}

private struct DeviceSections: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    var body: some View {
        let open: (Device) -> Void = { nav.open($0) }
        let fav = home.prefs.favorites.compactMap { home.device($0) }
        if !fav.isEmpty {
            SectionTitle("Favoris")
            TileGrid(devices: fav, open: open)
        }
        ForEach(home.areas) { a in
            let list = home.devices(in: a.id)
            if !list.isEmpty {
                SectionTitle(a.name) { RoomSwitch(devices: list) }
                TileGrid(devices: list, open: open)
            }
        }
        let rest = home.devices(in: nil)
        if !rest.isEmpty {
            SectionTitle(home.areas.isEmpty ? "Appareils" : "Sans pièce") { Button("Ranger") { nav.sheet = .rooms }.buttonStyle(.borderless) }
            TileGrid(devices: rest, open: open)
        }
        if home.loaded && home.devices.isEmpty {
            ContentUnavailableView {
                Label("Aucun appareil", systemImage: "lightbulb.slash")
            } description: { Text("Ajoute tes ampoules, ton purificateur ou ton robot. Tu peux entrer leur adresse IP.") }
            actions: { Button("Ajouter un appareil") { nav.sheet = .addDevice }.buttonStyle(.borderedProminent) }
        }
    }
}

/// Éteint tout ce qui est allumé dans une pièce.
private struct RoomSwitch: View {
    @Environment(Home.self) private var home
    let devices: [Device]
    var body: some View {
        let on = devices.filter { $0.primary.isOn && $0.primary.canToggle && $0.kind != .vacuum && $0.kind != .lock }
        if !on.isEmpty { Button("Tout éteindre") { Haptic.tap(); home.turnOff(on) }.buttonStyle(.borderless) }
    }
}

/// Fond discret qui suit l'heure du jour.
private struct Sky: View {
    var body: some View {
        TimelineView(.everyMinute) { t in
            let h = Calendar.current.component(.hour, from: t.date)
            let c: [Color] = switch h {
            case 6..<9: [.orange.opacity(0.20), .pink.opacity(0.08)]
            case 9..<17: [.cyan.opacity(0.16), .blue.opacity(0.05)]
            case 17..<21: [.orange.opacity(0.22), .purple.opacity(0.10)]
            default: [.indigo.opacity(0.26), .blue.opacity(0.06)]
            }
            VStack { LinearGradient(colors: c + [.clear], startPoint: .top, endPoint: .bottom).frame(height: 420); Spacer(minLength: 0) }
        }
    }
}

/// Les mesures utiles d'un coup d'œil.
private struct StatusStrip: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    var body: some View {
        let air = home.devices.first { $0.pm25 != nil }
        let temp = home.devices.lazy.compactMap(\.temperature).first { $0.isKnown }
        let hum = home.devices.lazy.compactMap(\.humidity).first { $0.isKnown }
        let watts = home.devices.compactMap { home.energy.watts($0) }.reduce(0, +)
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                if let w = home.weather, let t = w["temperature"].double { chip("Dehors", Labels.value(t, w["temperature_unit"].string ?? "°C"), weather(w.state), .blue) {} }
                if let temp { chip("Dedans", Labels.state(temp), "thermometer.medium", AirQuality.temperature(temp.number ?? 20).level.color) { nav.tab = .air } }
                if let hum { chip("Humidité", Labels.state(hum), "humidity.fill", AirQuality.humidity(hum.number ?? 50).level.color) { nav.tab = .air } }
                if let p = air?.pm25, let v = p.number { chip("Air", AirQuality.pm25(v).label, "aqi.medium", AirQuality.pm25(v).level.color) { nav.tab = .air } }
                if watts > 0 { chip("Maintenant", "≈ " + Labels.watts(watts), "bolt.fill", .yellow) { nav.tab = .energy } }
            }
        }
        .scrollIndicators(.hidden).scrollClipDisabled()
    }

    private func chip(_ title: String, _ value: String, _ symbol: String, _ color: Color, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(color).font(.title3)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.caption).foregroundStyle(.secondary)
                    Text(value).font(.subheadline.weight(.semibold).monospacedDigit())
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 54).background(Color.tile, in: .rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func weather(_ s: String) -> String {
        switch s {
        case "sunny": "sun.max.fill"
        case "clear-night": "moon.stars.fill"
        case "partlycloudy": "cloud.sun.fill"
        case "rainy", "pouring": "cloud.rain.fill"
        case "snowy", "snowy-rainy": "cloud.snow.fill"
        case "lightning", "lightning-rainy": "cloud.bolt.rain.fill"
        case "fog": "cloud.fog.fill"
        case "windy", "windy-variant": "wind"
        default: "cloud.fill"
        }
    }
}

struct InsightRow: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    let insight: Insight
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: insight.symbol).font(.title3).foregroundStyle(insight.level.color).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(insight.title).font(.subheadline.weight(.semibold))
                Text(insight.detail).font(.footnote).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if !insight.actionLabel.isEmpty {
                Button(insight.actionLabel) {
                    switch insight.action {
                    case .turnOff(let ids): ids.compactMap { home.entity($0) }.forEach { home.set($0, on: false) }
                    case .device(let id): if let d = home.device(id) { nav.open(d) }
                    case .scenario(let s): nav.newScenario(s)
                    case .open(let s): nav.sheet = s
                    case .none: break
                    }
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).font(.footnote.weight(.semibold))
            }
        }
        .padding(14)
    }
}

private struct OfflineCard: View {
    @Environment(Home.self) private var home
    @Environment(Session.self) private var session
    let error: HAError
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Hors ligne", systemImage: "wifi.exclamationmark").font(.headline).foregroundStyle(.red)
            Text(error.localizedDescription).font(.subheadline)
            if error == .sessionExpired { Button("Se reconnecter") { session.signOut() }.buttonStyle(.borderedProminent) } else {
                Button("Réessayer") { Task { await home.backend.wake() } }.buttonStyle(.bordered)
            }
        }
        .card()
    }
}

private struct NoticeCard: View {
    @Environment(Home.self) private var home
    let notice: Home.Notice
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "bell.fill").foregroundStyle(.tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(notice.title).font(.subheadline.weight(.semibold))
                Text((try? AttributedString(markdown: notice.message)) ?? AttributedString(notice.message)).font(.footnote).foregroundStyle(.secondary).lineLimit(6)
                Text(notice.date, format: .relative(presentation: .named).locale(Labels.fr)).font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            Button("Effacer", systemImage: "xmark") { home.dismiss(notice) }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
        }
        .card(padding: 14)
    }
}

private struct AmbianceButton: View {
    @Environment(Home.self) private var home
    let scene: Entity
    @State private var done = false
    @State private var confirm = false
    var body: some View {
        Button {
            Haptic.tap()
            home.call(scene, "turn_on", ["transition": 1])
            done = true
            Task { try? await Task.sleep(for: .seconds(1.6)); done = false }
        } label: {
            Label(scene.friendlyName, systemImage: done ? "checkmark" : Ambiance.symbol(scene["icon"].string))
                .contentTransition(.symbolEffect(.replace))
                .font(.subheadline.weight(.semibold)).padding(.horizontal, 18).padding(.vertical, 8).frame(minHeight: 48).background(Color.tile, in: .capsule)
        }
        .buttonStyle(.plain)
        .contextMenu { if scene["id"].string != nil { Button("Supprimer", systemImage: "trash", role: .destructive) { confirm = true } } }
        .confirmationDialog("Supprimer l'ambiance « \(scene.friendlyName) » ?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { home.perform { try await home.deleteAmbiance(scene) } }
        }
    }
}

enum Ambiance {
    static let icons: [(mdi: String, symbol: String, name: String)] = [
        ("mdi:sofa", "sofa.fill", "Canapé"), ("mdi:movie-open", "film.fill", "Film"), ("mdi:book-open-variant", "book.fill", "Lecture"), ("mdi:weather-night", "moon.fill", "Nuit"),
        ("mdi:white-balance-sunny", "sun.max.fill", "Matin"), ("mdi:silverware-fork-knife", "fork.knife", "Repas"), ("mdi:party-popper", "party.popper.fill", "Fête"), ("mdi:laptop", "laptopcomputer", "Travail"), ("mdi:creation", "sparkles", "Autre")]
    static func symbol(_ mdi: String?) -> String { icons.first { $0.mdi == mdi }?.symbol ?? "sparkles" }
}

struct AmbianceEditor: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var icon = "mdi:sofa"
    @State private var chosen: Set<String> = []
    @State private var busy = false

    private var candidates: [Device] { home.controllable.filter { [.light, .fan, .purifier, .outlet].contains($0.kind) } }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nom", text: $name, prompt: Text("Soirée film"))
                    Picker("Icône", selection: $icon) { ForEach(Ambiance.icons, id: \.mdi) { Label($0.name, systemImage: $0.symbol).tag($0.mdi) } }
                } footer: { Text("Règle d'abord tes appareils comme tu veux. L'ambiance garde leur état actuel.") }
                Section("Appareils à retenir") {
                    ForEach(candidates) { d in
                        Toggle(isOn: Binding(get: { chosen.contains(d.id) }, set: { if $0 { chosen.insert(d.id) } else { chosen.remove(d.id) } })) {
                            Label { VStack(alignment: .leading) { Text(d.name); Text(Labels.state(d.primary)).font(.caption).foregroundStyle(.secondary) } } icon: { Image(systemName: d.kind.symbol).foregroundStyle(d.primary.isOn ? d.kind.tint : .secondary) }
                        }
                        .disabled(!d.isAvailable)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Nouvelle ambiance").inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        busy = true
                        Task {
                            defer { busy = false }
                            do {
                                try await home.saveAmbiance(id: nil, name: name.trimmingCharacters(in: .whitespaces), icon: icon, devices: candidates.filter { chosen.contains($0.id) })
                                dismiss()
                            } catch { home.show(error) }
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || chosen.isEmpty || busy)
                }
            }
        }
        .sheetSize()
        .onAppear { chosen = Set(candidates.filter { $0.primary.isOn && $0.kind == .light }.map(\.id)) }
    }
}
