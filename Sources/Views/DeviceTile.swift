import SwiftUI

/// Tuile d'un appareil : l'icône allume ou éteint, le reste ouvre la fiche.
struct DeviceTile: View {
    @Environment(Home.self) private var home
    @Environment(\.accessibilityReduceMotion) private var still
    let device: Device
    var open: (Device) -> Void
    #if os(macOS)
    @ScaledMetric(relativeTo: .subheadline) private var height = 134.0
    #else
    @ScaledMetric(relativeTo: .subheadline) private var height = 148.0
    #endif
    private var e: Entity { device.primary }
    private var on: Bool { e.isOn }
    private var color: Color { device.kind == .light && on ? e.glow : device.kind.tint }

    var detail: String {
        guard e.isAvailable else { return "Injoignable" }
        switch device.kind {
        case .light: return on ? "\(max(1, Int((e.brightness * 100).rounded()))) %" : "Éteinte"
        case .purifier:
            let mode = on ? device.shownPreset.map(device.presetLabel) ?? "\(e["percentage"].int ?? 0) %" : "Éteint"
            return device.pm25?.number.map { "\(mode) · \(Labels.value($0, "µg/m³"))" } ?? mode
        case .fan: return on ? "\(e["percentage"].int ?? 100) %" : "Éteint"
        case .vacuum:
            let b = device.battery?.number.map { " · \(Int($0)) %" } ?? ""
            return Labels.state(e) + b
        default: return Labels.state(e)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                if e.canToggle {
                    Button { Haptic.tap(); home.toggle(e) } label: { icon }
                        .buttonStyle(.plain)
                        .accessibilityLabel(on ? "Éteindre \(device.name)" : "Allumer \(device.name)")
                        .disabled(!e.isAvailable)
                } else { icon.accessibilityHidden(true) }
                Spacer()
                if !e.isAvailable { Image(systemName: "wifi.slash").font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name).font(.subheadline.weight(.semibold)).lineLimit(2, reservesSpace: false)
                Text(detail).font(.footnote.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).contentTransition(.numericText())
            }
        }
        .padding(14)
        // Toutes les cartes ont la hauteur d'un nom sur deux lignes : une rangée reste bien droite.
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 24).fill(Color.tile)
            RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.14), lineWidth: 0.8)
            if on {
                RoundedRectangle(cornerRadius: 24).fill(LinearGradient(colors: [color.opacity(0.42), color.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .contentShape(.rect(cornerRadius: 24))
        .lifts()
        .onTapGesture { open(device) }
        .opacity(e.isAvailable ? 1 : 0.6)
        .animation(still ? nil : .smooth(duration: 0.3), value: on)
        .contextMenu {
            if e.canToggle && e.isAvailable { Button(on ? "Éteindre" : "Allumer", systemImage: "power") { home.toggle(e) } }
            Button(home.isFavorite(device) ? "Retirer des favoris" : "Ajouter aux favoris", systemImage: home.isFavorite(device) ? "star.slash" : "star") { home.toggleFavorite(device) }
            Button("Ouvrir", systemImage: "slider.horizontal.3") { open(device) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Ouvrir la fiche") { open(device) }
    }

    private var icon: some View {
        Image(systemName: device.kind.symbol)
            .font(.system(size: 19, weight: .medium))
            .symbolEffect(.rotate.byLayer, options: .repeat(.continuous), isActive: on && device.kind == .fan && !still)
            .foregroundStyle(on ? AnyShapeStyle(.black.opacity(0.75)) : AnyShapeStyle(.secondary))
            .frame(width: 46, height: 46)
            .background(on ? AnyShapeStyle(color.gradient) : AnyShapeStyle(.quaternary.opacity(0.7)), in: .circle)
            .contentShape(.circle)
    }
}

struct TileGrid: View {
    let devices: [Device]
    let open: (Device) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 156, maximum: 260), spacing: 12)], spacing: 12) {
            ForEach(devices) { DeviceTile(device: $0, open: open) }
        }
    }
}
