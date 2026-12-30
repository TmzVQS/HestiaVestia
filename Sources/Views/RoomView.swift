import SwiftUI

/// Une pièce : ses mesures, ses appareils, et de quoi tout éteindre.
struct RoomView: View {
    @Environment(Home.self) private var home
    @Environment(Nav.self) private var nav
    let id: String
    var body: some View {
        let list = home.devices(in: id)
        let on = list.filter { $0.primary.isOn && $0.primary.canToggle && ![.vacuum, .lock, .mower].contains($0.kind) }
        let measures = list.flatMap { d in [d.temperature, d.humidity, d.pm25].compactMap { $0 }.filter(\.isKnown).map { (d, $0) } }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if !measures.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) { ForEach(measures, id: \.1.id) { MeasureCard(entity: $0.1, device: $0.0) } }
                }
                if !list.isEmpty { SectionTitle("Appareils"); TileGrid(devices: list) { nav.open($0) } }
                if list.isEmpty { ContentUnavailableView("Rien dans cette pièce", systemImage: "square.dashed", description: Text("Range un appareil ici depuis sa fiche.")) }
            }
            .padding(.horizontal).padding(.bottom, 30).column()
        }
        .page()
        .navigationTitle(home.area(id)?.name ?? "Pièce")
        .toolbar {
            if !on.isEmpty { ToolbarItem(placement: .primaryAction) { Button("Tout éteindre", systemImage: "power") { Haptic.tap(); home.turnOff(on) }.help("Tout éteindre dans cette pièce") } }
        }
    }
}

enum RoomSymbol {
    static func of(_ name: String) -> String {
        let n = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Labels.fr).lowercased()
        let list = [("salon", "sofa.fill"), ("sejour", "sofa.fill"), ("chambre", "bed.double.fill"), ("cuisine", "refrigerator.fill"), ("bureau", "desktopcomputer"), ("bain", "bathtub.fill"), ("douche", "shower.fill"), ("toilette", "toilet.fill"), ("wc", "toilet.fill"),
                    ("manger", "fork.knife"), ("couloir", "door.left.hand.open"), ("entree", "door.left.hand.open"), ("garage", "car.fill"), ("jardin", "tree.fill"), ("terrasse", "sun.max.fill"), ("balcon", "sun.max.fill"), ("buanderie", "washer.fill"), ("cave", "archivebox.fill"), ("sport", "dumbbell.fill"), ("jeux", "gamecontroller.fill"), ("enfant", "teddybear.fill"), ("dressing", "hanger")]
        return list.first { n.contains($0.0) }?.1 ?? "square.split.bottomrightquarter.fill"
    }
}
