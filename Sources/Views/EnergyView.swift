import SwiftUI
import Charts

struct EnergyView: View {
    @Environment(Home.self) private var home
    enum Range: String, CaseIterable, Identifiable {
        case day = "Jour", week = "Semaine", month = "Mois", year = "Année"
        var id: String { rawValue }
        var unit: Calendar.Component { switch self { case .day: .day; case .week: .weekOfYear; case .month: .month; case .year: .year } }
        var bar: Calendar.Component { switch self { case .day: .hour; case .week, .month: .day; case .year: .month } }
    }
    @State private var range = Range.week
    @State private var offset = 0
    @State private var euros = false

    fileprivate static let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.locale = Labels.fr; c.firstWeekday = 2; return c }()
    private var cal: Calendar { Self.cal }
    private func interval(_ o: Int) -> DateInterval {
        let d = cal.date(byAdding: range.unit, value: o, to: Date()) ?? Date()
        return cal.dateInterval(of: range.unit, for: d) ?? DateInterval(start: d, duration: 86_400)
    }

    var body: some View {
        let store = home.energy
        let known = home.devices.filter { store.source($0) != .unknown }
        let span = interval(offset)
        let bars = store.bars(known, in: span, by: range.bar)
        let total = bars.reduce(into: EnergyStore.Total()) { $0.wh += $1.wh; $0.cost += $1.cost }
        let now = known.compactMap { store.watts($0) }.reduce(0, +)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Période", selection: $range) { ForEach(Range.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                    .onChange(of: range) { offset = 0 }
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Button("Période précédente", systemImage: "chevron.left") { offset -= 1 }.disabled(span.start <= (store.since ?? Date()))
                        Spacer()
                        Text(title(span)).font(.subheadline.weight(.semibold))
                        Spacer()
                        Button("Période suivante", systemImage: "chevron.right") { offset += 1 }.disabled(offset >= 0)
                    }
                    .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(euros ? Labels.euros(total.cost) : Labels.energy(total.wh)).font(.system(size: 38, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                            Text(euros ? Labels.energy(total.wh) : Labels.euros(total.cost)).font(.subheadline).foregroundStyle(.secondary)
                            comparison(known, total)
                        }
                        Spacer()
                        Picker("Unité", selection: $euros) { Text("kWh").tag(false); Text("€").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    chart(bars, span)
                }
                .card()
                if !known.isEmpty {
                    HStack { Label("En ce moment", systemImage: "bolt.fill").font(.headline); Spacer(); Text("≈ " + Labels.watts(now)).font(.title3.weight(.semibold).monospacedDigit()) }.card()
                    list(known, span, total)
                }
                unknown
                about(known)
            }
            .padding(.horizontal).padding(.bottom, 30).column(820)
        }
        .background(Color.canvas)
        .navigationTitle("Énergie")
        .task { await store.refresh(home) }
        .refreshable { await store.refresh(home, force: true) }
    }

    private func title(_ s: DateInterval) -> String {
        let f = Date.FormatStyle(locale: Labels.fr)
        switch range {
        case .day: return offset == 0 ? "Aujourd'hui" : offset == -1 ? "Hier" : s.start.formatted(f.weekday(.wide).day().month(.wide))
        case .week: return offset == 0 ? "Cette semaine" : "\(s.start.formatted(f.day().month(.abbreviated))) – \(s.end.addingTimeInterval(-1).formatted(f.day().month(.abbreviated)))"
        case .month: return s.start.formatted(f.month(.wide).year())
        case .year: return s.start.formatted(f.year())
        }
    }

    /// Compare avec la même durée de la période d'avant, seulement si elle est entièrement connue.
    @ViewBuilder private func comparison(_ known: [Device], _ total: EnergyStore.Total) -> some View {
        let p = interval(offset - 1), cur = interval(offset)
        let elapsed = offset == 0 ? Date().timeIntervalSince(cur.start) : cur.duration
        let before = DateInterval(start: p.start, duration: min(elapsed, p.duration))
        if let s = home.energy.since, s <= p.start, elapsed > 3600 {
            let wh = home.energy.totals(known, in: before).values.map(\.wh).reduce(0, +)
            if wh > 0 {
                let d = Int(((total.wh - wh) / wh * 100).rounded())
                Label(d == 0 ? "Comme la période d'avant" : "\(abs(d)) % de \(d < 0 ? "moins" : "plus") que la période d'avant", systemImage: d <= 0 ? "arrow.down.right" : "arrow.up.right")
                    .font(.footnote.weight(.medium)).foregroundStyle(d <= 0 ? .green : .orange).padding(.top, 4)
            }
        }
    }

    @ViewBuilder private func chart(_ bars: [EnergyStore.Bar], _ span: DateInterval) -> some View {
        if bars.isEmpty {
            VStack(spacing: 8) { if home.energy.loading { ProgressView() }; Text(home.energy.loading ? "Lecture de l'historique…" : "Rien d'enregistré sur cette période.").font(.subheadline).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, minHeight: 200)
        } else {
            let names = home.devices.map(\.name).filter { n in bars.contains { $0.device == n } }
            EnergyChart(bars: bars, span: span, range: range, euros: euros, names: names, colors: palette(names)).id("\(range.rawValue)|\(offset)")
        }
    }

    private static let colors: [Color] = [.orange, .teal, .blue, .purple, .pink, .green, .brown, .indigo, .mint, .red]
    private func palette(_ names: [String]) -> [Color] {
        // Couleur fixe par appareil, quelle que soit la période affichée.
        let all = home.devices.map(\.name)
        return names.map { Self.colors[(all.firstIndex(of: $0) ?? 0) % Self.colors.count] }
    }

    @ViewBuilder private func list(_ known: [Device], _ span: DateInterval, _ total: EnergyStore.Total) -> some View {
        let sums = home.energy.totals(known, in: span)
        let rows = known.map { ($0, sums[$0.id] ?? .init()) }.sorted { $0.1.wh > $1.1.wh }
        VStack(alignment: .leading, spacing: 0) {
            Text("Par appareil").font(.headline).padding(.bottom, 6)
            ForEach(Array(rows.enumerated()), id: \.element.0.id) { i, r in
                if i > 0 { Divider() }
                NavigationLink(value: Route.device(r.0.id)) {
                    HStack(spacing: 12) {
                        Image(systemName: r.0.kind.symbol).foregroundStyle(palette([r.0.name])[0]).frame(width: 28)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack { Text(r.0.name).font(.subheadline.weight(.medium)); Spacer(); Text(euros ? Labels.euros(r.1.cost) : Labels.energy(r.1.wh)).font(.subheadline.monospacedDigit()) }
                            ProgressView(value: total.wh > 0 ? min(1, r.1.wh / total.wh) : 0).tint(palette([r.0.name])[0])
                        }
                    }.frame(minHeight: 54).contentShape(.rect)
                }.buttonStyle(.plain)
            }
        }
        .card()
    }

    @ViewBuilder private var unknown: some View {
        let l = home.controllable.filter { home.energy.source($0) == .unknown }
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Sans mesure ni estimation").font(.headline)
                Text("Ouvre leur fiche pour indiquer leur puissance.").font(.subheadline).foregroundStyle(.secondary)
                ForEach(l) { d in NavigationLink(value: Route.device(d.id)) { HStack { Label(d.name, systemImage: d.kind.symbol); Spacer(); Image(systemName: "chevron.right").foregroundStyle(.tertiary) }.frame(minHeight: 40).contentShape(.rect) }.buttonStyle(.plain) }
            }
            .card()
        }
    }

    private func about(_ known: [Device]) -> some View {
        let measured = known.filter { if case .estimate = home.energy.source($0) { false } else { true } }.count
        return VStack(alignment: .leading, spacing: 6) {
            Text(measured == 0 ? "Ce sont des estimations : tes appareils n'ont pas de compteur. Logis calcule leur consommation d'après leur état (allumé, luminosité, vitesse)." : "\(measured) appareil\(measured > 1 ? "s ont un compteur" : " a un compteur"), le reste est estimé d'après l'état.")
            Text("Hors abonnement, au tarif réglé dans Réglages (\(home.energy.tariff.offPeak ? "heures creuses" : "option Base")).")
            if let s = home.energy.since { Text("Historique depuis le \(s.formatted(Date.FormatStyle(locale: Labels.fr).day().month(.wide).year())). Ouvre Logis au moins une fois tous les dix jours pour ne pas avoir de trou.") }
        }
        .font(.footnote).foregroundStyle(.secondary)
    }
}

/// À part : suivre la souris ou le doigt ne recalcule pas le reste de l'écran.
private struct EnergyChart: View {
    let bars: [EnergyStore.Bar]
    let span: DateInterval
    let range: EnergyView.Range
    let euros: Bool
    let names: [String]
    let colors: [Color]
    @State private var picked: Date?
    private var cal: Calendar { EnergyView.cal }

    var body: some View {
        Chart {
            ForEach(bars) { b in
                BarMark(x: .value("Date", b.date, unit: range.bar), y: .value(euros ? "Coût" : "Énergie", euros ? b.cost : b.wh / 1000))
                    .foregroundStyle(by: .value("Appareil", b.device)).cornerRadius(3)
                    .opacity(picked == nil || cal.isDate(b.date, equalTo: picked!, toGranularity: range.bar) ? 1 : 0.35)
            }
            if let picked, let start = cal.dateInterval(of: range.bar, for: picked)?.start {
                let sel = bars.filter { cal.isDate($0.date, equalTo: picked, toGranularity: range.bar) }
                if !sel.isEmpty {
                    RuleMark(x: .value("Choix", start, unit: range.bar)).foregroundStyle(.clear).annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        VStack(spacing: 0) {
                            Text(label(start)).font(.caption2).foregroundStyle(.secondary)
                            Text(euros ? Labels.euros(sel.map(\.cost).reduce(0, +)) : Labels.energy(sel.map(\.wh).reduce(0, +))).font(.caption.weight(.semibold))
                        }.padding(.horizontal, 10).padding(.vertical, 5).background(.regularMaterial, in: .rect(cornerRadius: 10))
                    }
                }
            }
        }
        .chartXSelection(value: $picked)
        .chartXScale(domain: span.start...span.end)
        .chartForegroundStyleScale(domain: names, range: colors)
        .chartXAxis {
            switch range {
            case .day: AxisMarks(values: .stride(by: .hour, count: 6)) { AxisGridLine(); AxisValueLabel(format: .dateTime.hour().locale(Labels.fr)) }
            case .week: AxisMarks(values: .stride(by: .day)) { AxisValueLabel(format: .dateTime.weekday(.abbreviated).locale(Labels.fr), centered: true) }
            case .month: AxisMarks(values: .stride(by: .day, count: 7)) { AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(Labels.fr)) }
            case .year: AxisMarks(values: .stride(by: .month)) { AxisValueLabel(format: .dateTime.month(.narrow).locale(Labels.fr), centered: true) }
            }
        }
        .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(euros ? Labels.euros(d) : "\(d.formatted(.number.precision(.fractionLength(0...2)).locale(Labels.fr))) kWh") } } } }
        .chartLegend(position: .bottom, alignment: .leading, spacing: 10)
        .frame(height: 260)
    }

    private func label(_ d: Date) -> String {
        let f = Date.FormatStyle(locale: Labels.fr)
        return switch range { case .day: d.formatted(f.hour()); case .year: d.formatted(f.month(.wide)); default: d.formatted(f.weekday(.abbreviated).day().month(.abbreviated)) }
    }
}
