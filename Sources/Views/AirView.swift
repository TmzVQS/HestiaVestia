import SwiftUI
import Charts

struct AirView: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    @State private var span = Span.day
    var body: some View {
        let sensors = home.devices.flatMap(\.entities).filter { $0.domain == "sensor" && ["pm25", "pm10", "humidity", "temperature", "carbon_dioxide", "volatile_organic_compounds"].contains($0.deviceClass) && $0.registry.category == nil && $0.isKnown }
            .sorted { (rank($0), $0.id) < (rank($1), $1.id) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if sensors.isEmpty {
                    ContentUnavailableView { Label("Aucune mesure", systemImage: "aqi.medium") } description: { Text("Ajoute ton purificateur : il mesure les particules fines, l'humidité et la température.") } actions: { Button("Ajouter un appareil") { nav.sheet = .addDevice }.buttonStyle(.borderedProminent) }
                } else {
                    Picker("Période", selection: $span) { ForEach(Span.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                    ForEach(sensors) { SensorCard(entity: $0, span: span) }
                }
            }
            .padding(.horizontal).padding(.bottom, 30).column(820)
        }
        .background(Color.canvas)
        .navigationTitle("Air")
    }
    private func rank(_ e: Entity) -> Int { ["pm25", "humidity", "temperature"].firstIndex(of: e.deviceClass) ?? 9 }
}

struct SensorView: View {
    @Environment(Home.self) private var home
    let id: String
    @State private var span = Span.day
    var body: some View {
        if let e = home.entity(id) {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Période", selection: $span) { ForEach(Span.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                    SensorCard(entity: e, span: span)
                }.padding(.horizontal).padding(.bottom, 30).column(820)
            }
            .background(Color.canvas).navigationTitle(home.device(owning: id)?.label(e) ?? e.friendlyName).inlineTitle()
        } else { ContentUnavailableView("Mesure introuvable", systemImage: "questionmark.square.dashed") }
    }
}

struct SensorCard: View {
    @Environment(Home.self) private var home
    let entity: Entity
    let span: Span
    @State private var points: [Point] = []
    @State private var state = Load.loading
    @State private var picked: Date?
    enum Load { case loading, ready, failed }

    private var grade: AirQuality.Grade? {
        guard let v = entity.number else { return nil }
        return switch entity.deviceClass { case "pm25": AirQuality.pm25(v); case "humidity": AirQuality.humidity(v); case "temperature": AirQuality.temperature(v); default: nil }
    }
    private var tint: Color { switch entity.deviceClass { case "pm25", "pm10": .air; case "humidity": .blue; case "temperature": .orange; default: .accentColor } }
    /// Zone de confort dessinée derrière la courbe.
    private var comfort: ClosedRange<Double>? { switch entity.deviceClass { case "humidity": 40...60; case "pm25": 0...15; default: nil } }

    var body: some View {
        let device = home.device(owning: entity.id)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(device?.label(entity) ?? entity.friendlyName, systemImage: SensorSymbol.of(entity)).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    Text(Labels.state(entity)).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                }
                Spacer()
                if let g = grade { Text(g.label).font(.subheadline.weight(.semibold)).foregroundStyle(g.level.color).padding(.horizontal, 12).padding(.vertical, 6).background(g.level.color.opacity(0.14), in: .capsule) }
            }
            if let g = grade { Text(g.advice).font(.subheadline).foregroundStyle(.secondary) }
            chart
            if let s = SeriesStats(points) {
                HStack { stat("Moyenne", s.average); Spacer(); stat("Minimum", s.min); Spacer(); stat("Maximum", s.max) }
                if let t = analysis(s) { Text(t).font(.subheadline) }
            }
        }
        .card()
        .task(id: "\(entity.id)|\(span.rawValue)") { await load() }
    }

    private func load() async {
        if points.isEmpty { state = .loading }
        do { let p = try await home.series(entity.id, span); if Task.isCancelled { return }; points = p; state = .ready } catch { if !Task.isCancelled { points = []; state = .failed } }
    }

    @ViewBuilder private var chart: some View {
        if points.count > 1 {
            let lo = min(points.map(\.min).min()!, comfort?.lowerBound ?? .infinity), hi = max(points.map(\.max).max()!, comfort?.upperBound ?? -.infinity), pad = max((hi - lo) * 0.1, 0.5)
            Chart {
                if let c = comfort { RectangleMark(yStart: .value("Bas", c.lowerBound), yEnd: .value("Haut", c.upperBound)).foregroundStyle(.green.opacity(0.10)) }
                ForEach(points) { p in
                    if span != .day { AreaMark(x: .value("Date", p.date), yStart: .value("Min", p.min), yEnd: .value("Max", p.max), series: .value("Partie", "a\(p.segment)")).foregroundStyle(tint.opacity(0.18)) }
                    LineMark(x: .value("Date", p.date), y: .value("Valeur", p.mean), series: .value("Partie", "l\(p.segment)")).foregroundStyle(tint).lineStyle(.init(lineWidth: 2.2, lineCap: .round, lineJoin: .round)).interpolationMethod(.monotone)
                }
                if let picked, let n = points.min(by: { abs($0.date.timeIntervalSince(picked)) < abs($1.date.timeIntervalSince(picked)) }) {
                    RuleMark(x: .value("Choix", n.date)).foregroundStyle(.secondary.opacity(0.5)).annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        VStack(spacing: 0) { Text(n.date.formatted(Date.FormatStyle(locale: Labels.fr).weekday(.abbreviated).day().hour().minute())).font(.caption2).foregroundStyle(.secondary); Text(Labels.value(n.mean, entity.unit)).font(.caption.weight(.semibold)) }
                            .padding(.horizontal, 10).padding(.vertical, 5).background(.regularMaterial, in: .rect(cornerRadius: 10))
                    }
                    PointMark(x: .value("Choix", n.date), y: .value("Valeur", n.mean)).foregroundStyle(tint)
                }
            }
            .chartXSelection(value: $picked)
            .chartYScale(domain: max(entity.deviceClass == "temperature" ? -100 : 0, lo - pad)...(hi + pad))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { AxisGridLine(); AxisValueLabel(format: span == .day ? .dateTime.hour().locale(Labels.fr) : span == .year ? .dateTime.month(.abbreviated).locale(Labels.fr) : .dateTime.day().month(.abbreviated).locale(Labels.fr)) } }
            .frame(height: 190)
            .accessibilityLabel("Courbe sur \(span.rawValue)")
        } else {
            VStack(spacing: 8) {
                if state == .loading { ProgressView() }
                Text(state == .loading ? "Lecture…" : state == .failed ? "Historique indisponible pour l'instant." : "Pas encore assez de mesures sur cette période.").font(.subheadline).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    private func stat(_ t: String, _ v: Double) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(t).font(.caption).foregroundStyle(.secondary); Text(Labels.value(v, entity.unit)).font(.subheadline.weight(.semibold).monospacedDigit()) }.accessibilityElement(children: .combine)
    }

    /// Une phrase tirée des vraies mesures de la période.
    private func analysis(_ s: SeriesStats) -> String? {
        guard points.count >= 12 else { return nil }
        switch entity.deviceClass {
        case "pm25":
            guard s.max >= 25, let top = points.max(by: { $0.max < $1.max }) else { return s.average < 15 ? "L'air est resté sain sur toute la période." : nil }
            let f = Date.FormatStyle(locale: Labels.fr)
            return "Pic à \(Labels.value(top.max, entity.unit)) \(span == .day ? "vers \(top.date.formatted(f.hour()))" : "le \(top.date.formatted(f.weekday(.wide).day().month(.wide)))")."
        case "humidity":
            let out = points.filter { $0.mean < 40 || $0.mean > 60 }.count * 100 / points.count
            return out == 0 ? "Toujours dans la zone de confort." : "Hors de la zone de confort \(out) % du temps."
        case "temperature":
            return s.max - s.min >= 4 ? "Écart de \(Labels.value(s.max - s.min, "°C")) entre le plus froid et le plus chaud." : nil
        default: return nil
        }
    }
}
