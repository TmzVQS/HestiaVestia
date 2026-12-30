import SwiftUI
import ImageIO

extension Color {
    #if os(iOS)
    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let tile = Color(uiColor: .secondarySystemGroupedBackground)
    #else
    static let canvas = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.11, alpha: 1) : NSColor(red: 0.945, green: 0.949, blue: 0.965, alpha: 1)
    })
    static let tile = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.085) : NSColor(white: 1, alpha: 0.92)
    })
    #endif
    static let lamp = Color(red: 1, green: 0.74, blue: 0.36)
    static let air = Color(red: 0.20, green: 0.66, blue: 0.64)
    static let breeze = Color(red: 0.30, green: 0.58, blue: 0.90)
    static let robot = Color(red: 0.53, green: 0.46, blue: 0.86)

    /// Couleur d'un blanc selon sa température, adoucie pour l'écran.
    init(kelvin k: Double) {
        let t = min(max((k - 1700) / 4800, 0), 1)
        let stops: [(Double, Double, Double)] = [(1, 0.62, 0.25), (1, 0.78, 0.48), (1, 0.90, 0.72), (0.96, 0.96, 0.97), (0.78, 0.88, 1)]
        let p = t * 4, i = min(Int(p), 3), f = p - Double(i), a = stops[i], b = stops[i + 1]
        self.init(red: a.0 + (b.0 - a.0) * f, green: a.1 + (b.1 - a.1) * f, blue: a.2 + (b.2 - a.2) * f)
    }
}

extension DeviceKind {
    var tint: Color {
        switch self {
        case .light: .lamp
        case .purifier: .air
        case .fan: .breeze
        case .vacuum: .robot
        case .climate: .orange
        case .outlet: .green
        case .lock: .teal
        case .cover: .brown
        case .media: .pink
        case .mower: .green
        case .valve, .humidifier: .breeze
        case .alarm: .red
        case .camera, .sensor, .other: .secondary
        }
    }
}

extension Entity {
    /// Couleur réelle de la lampe quand on la connaît.
    var glow: Color {
        let hs = self["hs_color"].array
        if !isWhite, hs.count == 2, let h = hs[0].double, let s = hs[1].double {
            return Color(hue: h / 360, saturation: s / 100 * 0.85, brightness: 1)
        }
        if let k = self["color_temp_kelvin"].double { return Color(kelvin: k) }
        return .lamp
    }
    var brightness: Double { (self["brightness"].double ?? 255) / 255 }
}

enum Haptic {
    @MainActor static func tap() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        #endif
    }
}

extension View {
    func card(_ radius: CGFloat = 22, padding: CGFloat = 16) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading).background(Color.tile, in: .rect(cornerRadius: radius))
    }
    @ViewBuilder func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
    /// Verre liquide sur les systèmes récents, matière classique sinon.
    @ViewBuilder func glass<S: Shape>(_ s: S) -> some View {
        if #available(iOS 26, macOS 26, *) { glassEffect(.regular.interactive(), in: s) } else { background(.regularMaterial, in: s) }
    }
    @ViewBuilder func sheetSize(_ w: CGFloat = 520, _ h: CGFloat = 640) -> some View {
        #if os(macOS)
        frame(minWidth: w, idealWidth: w, minHeight: h, idealHeight: h)
        #else
        self
        #endif
    }
    /// Fond de page : la couleur suit l'heure, et le contenu se fond sous la barre de verre.
    func page(_ sky: Bool = true) -> some View {
        #if os(macOS)
        let top: CGFloat = 14
        #else
        let top: CGFloat = 0
        #endif
        return contentMargins(.top, top, for: .scrollContent)
            .background { if sky { Sky().ignoresSafeArea() } }.background(Color.canvas.ignoresSafeArea()).softEdge()
    }
    @ViewBuilder func softEdge() -> some View {
        if #available(iOS 26, macOS 26, *) { scrollEdgeEffectStyle(.soft, for: .all) } else { self }
    }
    /// Bouton de verre, ou bouton bordé sur les systèmes plus anciens.
    @ViewBuilder func glassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26, macOS 26, *) { if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) } } else { if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) } }
    }
    /// Léger relief au survol, sur Mac et avec un trackpad sur iPad.
    func lifts() -> some View { modifier(Lift()) }
    /// Colonne lisible sur grand écran.
    func column(_ w: CGFloat = 1100) -> some View { frame(maxWidth: w).frame(maxWidth: .infinity) }
}

private struct Lift: ViewModifier {
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content
            .overlay { RoundedRectangle(cornerRadius: 24).fill(.primary.opacity(over ? 0.04 : 0)).allowsHitTesting(false) }
            .scaleEffect(over && !still ? 1.015 : 1)
            .animation(still ? nil : .snappy(duration: 0.18), value: over)
            .onHover { over = $0 }
    }
}

struct SectionTitle<T: View>: View {
    let text: String
    @ViewBuilder var trailing: T
    init(_ text: String, @ViewBuilder trailing: () -> T = { EmptyView() }) { self.text = text; self.trailing = trailing() }
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            trailing.font(.subheadline)
        }
        .padding(.top, 6)
    }
}

/// Grande réglette tactile : on glisse n'importe où, la valeur suit le doigt.
struct LevelSlider: View {
    let label: String
    let symbol: String
    var tint: Color
    var gradient: [Color]? = nil
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var step = 0.01
    var format: (Double) -> String = { "\(Int(($0 * 100).rounded())) %" }
    var onChange: (Double, Bool) -> Void
    @State private var dragging = false
    @State private var startValue = 0.0
    /// Remis à faux par le système, même quand le défilement de la page interrompt le geste.
    @GestureState private var finger = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still

    private var fraction: Double { (value - range.lowerBound) / (range.upperBound - range.lowerBound) }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                if let gradient {
                    LinearGradient(colors: gradient, startPoint: .leading, endPoint: .trailing)
                    Capsule().fill(.white).frame(width: 6, height: 34).shadow(color: .black.opacity(0.3), radius: 2)
                        .offset(x: max(8, min(w - 14, w * fraction - 3)))
                } else {
                    Rectangle().fill(.quaternary.opacity(0.6))
                    Rectangle().fill(tint.gradient).frame(width: max(0, w * fraction))
                }
                HStack {
                    Image(systemName: symbol).font(.title3)
                    Spacer()
                    Text(format(value)).font(.headline.monospacedDigit())
                }
                .foregroundStyle(gradient == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.black.opacity(0.7)))
                .padding(.horizontal, 18)
            }
            .clipShape(.rect(cornerRadius: 20))
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 6).updating($finger) { _, on, _ in on = true }.onChanged { d in
                if !dragging { dragging = true; startValue = value }
                // Un glissement vertical sert à faire défiler la page.
                move(startValue + d.translation.width / w * (range.upperBound - range.lowerBound), false)
            }.onEnded { _ in if dragging { dragging = false; onChange(value, true) } })
            // Geste interrompu : sans ça, la réglette resterait bloquée et ne suivrait plus l'appareil.
            .onChange(of: finger) { _, on in if !on, dragging { dragging = false; onChange(value, true) } }
            .simultaneousGesture(SpatialTapGesture().onEnded { t in
                move(range.lowerBound + t.location.x / w * (range.upperBound - range.lowerBound), true)
            })
        }
        .frame(height: 60)
        .opacity(enabled ? 1 : 0.45)
        .animation(dragging || still ? nil : .snappy(duration: 0.25), value: value)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { a in
            let d = max(step, (range.upperBound - range.lowerBound) / 10)
            move(value + (a == .increment ? d : -d), true)
        }
    }

    private func move(_ v: Double, _ final: Bool) {
        let n = min(max((v / step).rounded() * step, range.lowerBound), range.upperBound)
        if n != value || final { value = n; onChange(n, final) }
    }
}

/// Pendant un glissement, une commande à la fois et quatre par seconde au plus ; la dernière part toujours.
/// Envoyées sans attendre, elles pouvaient arriver dans le désordre et la lampe finissait sur une ancienne valeur.
@MainActor final class Throttle {
    private var next: (@MainActor () -> Task<Void, Never>)?
    private var loop: Task<Void, Never>?
    func run(_ work: @escaping @MainActor () -> Task<Void, Never>) {
        next = work
        guard loop == nil else { return }
        loop = Task {
            while let go = next {
                next = nil
                let start = Date()
                await go().value
                let left = 0.25 - Date().timeIntervalSince(start)
                if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            }
            loop = nil
        }
    }
}

struct Chips<T: Hashable>: View {
    let items: [T]
    let selected: T?
    var tint: Color = .accentColor
    let label: (T) -> String
    let pick: (T) -> Void
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(items, id: \.self) { i in
                    Button { Haptic.tap(); pick(i) } label: {
                        Text(label(i)).font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(minHeight: 40)
                            .foregroundStyle(i == selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .background(i == selected ? AnyShapeStyle(tint) : AnyShapeStyle(.quaternary.opacity(0.6)), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(i == selected ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}

struct Gauge270: View {
    let value: Double
    let text: String
    let unit: String
    let color: Color
    var body: some View {
        ZStack {
            Circle().trim(from: 0, to: 0.75).stroke(.quaternary, style: .init(lineWidth: 12, lineCap: .round)).rotationEffect(.degrees(135))
            Circle().trim(from: 0, to: 0.75 * min(max(value, 0.01), 1)).stroke(color.gradient, style: .init(lineWidth: 12, lineCap: .round)).rotationEffect(.degrees(135))
            VStack(spacing: 0) {
                Text(text).font(.system(size: 44, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(6)
        .animation(.snappy, value: value)
    }
}

struct Banner: View {
    let toast: Home.Toast
    var body: some View {
        Label(toast.text, systemImage: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.subheadline.weight(.medium)).foregroundStyle(toast.isError ? .red : .primary)
            .padding(.horizontal, 18).padding(.vertical, 12).glass(.rect(cornerRadius: 22)).padding(.horizontal)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}

extension Image {
    init?(data: Data) {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        self.init(decorative: i, scale: 1)
    }
}
