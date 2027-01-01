import Foundation

/// Ce que l'on voit de la carte. Tout est en fraction de sa taille : le réglage survit à un changement de fenêtre ou d'orientation.
struct MapZoom: Equatable {
    static let most = 6.0
    private(set) var scale = 1.0
    /// Coin haut gauche de la carte agrandie, entre `1 - scale` et 0.
    private(set) var origin = CGPoint.zero
    var isZoomed: Bool { scale > 1.001 }

    /// Le point visé (fraction du cadre) reste sous le doigt ou le pointeur.
    mutating func zoom(by f: Double, at p: CGPoint) {
        guard f.isFinite, f > 0 else { return }
        let n = min(max(scale * f, 1), Self.most), r = n / scale
        scale = n
        origin = CGPoint(x: p.x - (p.x - origin.x) * r, y: p.y - (p.y - origin.y) * r)
        pan(.zero)
    }
    mutating func pan(_ d: CGSize) {
        origin = CGPoint(x: min(max(origin.x + d.width, 1 - scale), 0), y: min(max(origin.y + d.height, 1 - scale), 0))
    }
    /// Du cadre vers la carte entière.
    func onMap(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - origin.x) / scale, y: (p.y - origin.y) / scale) }
    /// La partie visible de la carte.
    var visible: CGRect { CGRect(x: -origin.x / scale, y: -origin.y / scale, width: 1 / scale, height: 1 / scale) }
}
