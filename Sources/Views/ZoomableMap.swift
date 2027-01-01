import SwiftUI

struct MapViewport {
    let base: CGSize
    let zoom: MapZoom
    let pinching: Bool
    /// Taille de la carte agrandie.
    var size: CGSize { CGSize(width: base.width * zoom.scale, height: base.height * zoom.scale) }
    /// Un repère sorti du cadre ne doit plus réagir.
    func shows(_ p: CGPoint) -> Bool { !zoom.isZoomed || CGRect(origin: .zero, size: base).contains(CGPoint(x: p.x + zoom.origin.x * base.width, y: p.y + zoom.origin.y * base.height)) }
}

/// Agrandit la carte : pincement (iPhone, iPad, trackpad) ou molette, puis on la fait glisser. Les repères gardent leur taille.
struct ZoomableMap<Content: View>: View {
    /// Cadre ou trait en cours de placement, en fraction de la carte : il ne doit pas apparaître hors de la vue.
    var focus: CGRect?
    /// Repart de la carte entière quand cette valeur change.
    var restart: Bool
    var tap: (CGPoint) -> Void
    @ViewBuilder var content: (MapViewport) -> Content
    @State private var zoom = MapZoom()
    @State private var pinching = false
    @State private var last = CGSize.zero

    var body: some View {
        GeometryReader { g in
            let s = g.size, v = MapViewport(base: s, zoom: zoom, pinching: pinching)
            ZStack(alignment: .topLeading) { content(v) }
                .frame(width: v.size.width, height: v.size.height, alignment: .topLeading)
                .offset(x: zoom.origin.x * s.width, y: zoom.origin.y * s.height)
                .frame(width: s.width, height: s.height, alignment: .topLeading)
                // Carte entière : un appareil posé au bord peut dépasser un peu. Agrandie : elle s'arrête au bord de sa tuile.
                .clipShape(RoundedRectangle(cornerRadius: zoom.isZoomed ? 16 : 0).inset(by: zoom.isZoomed ? -10 : -40))
                .contentShape(.rect)
                .onTapGesture { p in if !pinching { tap(zoom.onMap(unit(p, s))) } }
                .gesture(DragGesture(minimumDistance: 6).onChanged { d in
                    let t = d.translation
                    if !pinching { zoom.pan(CGSize(width: (t.width - last.width) / s.width, height: (t.height - last.height) / s.height)) }
                    last = t
                }.onEnded { _ in last = .zero }, isEnabled: zoom.isZoomed)
                #if os(macOS)
                .background { ScrollCatcher { change($0, s) } }
                #else
                .gesture(Pinch(active: $pinching) { f, p, d in
                    zoom.zoom(by: f, at: unit(p, s))
                    zoom.pan(CGSize(width: d.width / s.width, height: d.height / s.height))
                })
                #endif
                .overlay(alignment: .topTrailing) {
                    if zoom.isZoomed {
                        Button("Voir toute la carte", systemImage: "arrow.down.right.and.arrow.up.left") { whole() }
                            .labelStyle(.iconOnly).font(.system(size: 14, weight: .semibold)).buttonStyle(.plain)
                            .frame(width: 36, height: 36).background(.regularMaterial, in: .circle).shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                            .frame(width: 44, height: 44).contentShape(.circle)
                            .help("Voir toute la carte").transition(.opacity)
                    }
                }
        }
        .onChange(of: focus == nil) { if let f = focus, !zoom.visible.contains(CGPoint(x: f.midX, y: f.midY)) { whole() } }
        .onChange(of: restart) { whole() }
        .accessibilityZoomAction { a in withAnimation(.snappy) { zoom.zoom(by: a.direction == .zoomIn ? 1.5 : 1 / 1.5, at: CGPoint(x: 0.5, y: 0.5)) } }
    }

    private func unit(_ p: CGPoint, _ s: CGSize) -> CGPoint { CGPoint(x: p.x / max(s.width, 1), y: p.y / max(s.height, 1)) }
    private func whole() { withAnimation(.snappy) { zoom = MapZoom() } }

    #if os(macOS)
    /// Vrai si la carte a utilisé le geste ; sinon la page défile comme d'habitude.
    private func change(_ e: ScrollCatcher.Move, _ s: CGSize) -> Bool {
        let old = zoom
        switch e {
        case .zoom(let f, let p): zoom.zoom(by: f, at: unit(p, s)); return zoom != old
        case .pinch(let f, let p): zoom.zoom(by: f, at: unit(p, s)); return true
        case .toggle(let p): withAnimation(.snappy) { if zoom.isZoomed { zoom = MapZoom() } else { zoom.zoom(by: 2.5, at: unit(p, s)) } }; return true
        case .pan(let d): guard zoom.isZoomed else { return false }; zoom.pan(CGSize(width: d.width / s.width, height: d.height / s.height)); return true
        }
    }
    #endif
}

#if os(macOS)
/// Molette, défilement à deux doigts et pincement du trackpad au-dessus de la carte.
private struct ScrollCatcher: NSViewRepresentable {
    enum Move { case zoom(Double, CGPoint), pinch(Double, CGPoint), toggle(CGPoint), pan(CGSize) }
    var handle: (Move) -> Bool

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ v: Catcher, context: Context) { v.handle = handle }

    final class Catcher: NSView {
        var handle: (Move) -> Bool = { _ in false }
        private var monitor: Any?
        /// La page défilait déjà : arriver sur la carte en route ne doit pas l'agrandir.
        private var pageScrolled = 0.0
        /// Un défilement à deux doigts reste à la page ou à la carte du début à la fin, élan compris.
        private var mine = false
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .smartMagnify]) { [weak self] e in
                MainActor.assumeIsolated { self?.take(e) ?? false } ? nil : e
            }
        }

        private func take(_ e: NSEvent) -> Bool {
            guard let window, e.window === window else { return false }
            let p = convert(e.locationInWindow, from: nil)
            let over = visibleRect.contains(p) && window.contentLayoutRect.contains(e.locationInWindow) && window.attachedSheet == nil
            switch e.type {
            case .magnify: return over && handle(.pinch(1 + e.magnification, p))
            case .smartMagnify: return over && handle(.toggle(p))
            default: break
            }
            if e.phase.isEmpty && e.momentumPhase.isEmpty || e.modifierFlags.contains(.command) { // molette, ou ⌘ et n'importe quel défilement
                let step = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 100 : min(max(e.scrollingDeltaY, -4), 4) * 0.12
                guard step != 0 else { return false }
                if over, e.timestamp - pageScrolled > 0.35, handle(.zoom(exp(step), p)) { return true }
                pageScrolled = e.timestamp
                return false
            }
            let d = CGSize(width: e.scrollingDeltaX, height: e.scrollingDeltaY)
            if e.phase.contains(.began) || e.phase.contains(.mayBegin) { mine = over && handle(.pan(d)); return mine }
            if mine { _ = handle(.pan(d)) }
            return mine
        }
    }
}
#else
/// Pincement d'UIKit : il sait arrêter le défilement de la page, et suit aussi le milieu des deux doigts.
private struct Pinch: UIGestureRecognizerRepresentable {
    @Binding var active: Bool
    var change: (Double, CGPoint, CGSize) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var last: CGPoint?
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let r = UIPinchGestureRecognizer()
        r.delegate = context.coordinator
        return r
    }
    func handleUIGestureRecognizerAction(_ r: UIPinchGestureRecognizer, context: Context) {
        let p = context.converter.localLocation, c = context.coordinator
        switch r.state {
        case .began, .changed:
            if r.state == .began { active = true; c.last = nil; stopPage(r.view) }
            // Un doigt levé : le milieu saute, on attend la fin.
            guard r.numberOfTouches != 1 else { c.last = nil; r.scale = 1; return }
            let from = c.last ?? p
            change(r.scale, from, CGSize(width: p.x - from.x, height: p.y - from.y))
            c.last = p; r.scale = 1
        default: active = false; c.last = nil
        }
    }
    private func stopPage(_ view: UIView?) {
        var v = view
        while let x = v {
            if let s = x as? UIScrollView, s.panGestureRecognizer.isEnabled { s.panGestureRecognizer.isEnabled = false; s.panGestureRecognizer.isEnabled = true }
            v = x.superview
        }
    }
}
#endif
