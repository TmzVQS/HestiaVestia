import SwiftUI

/// L'usure d'un appareil, avec la remise à zéro du compteur après un remplacement.
struct CareCard: View {
    let device: Device
    var body: some View {
        let list = device.care
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                Text("Entretien").font(.headline)
                ForEach(list) { CareRow(care: $0, showDevice: false) }
            }
            .card()
        }
    }
}

/// Tout l'entretien de la maison au même endroit.
struct CareView: View {
    @Environment(Home.self) private var home
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let list = home.care
        NavigationStack {
            Form {
                if list.isEmpty { ContentUnavailableView("Rien à entretenir", systemImage: "checkmark.seal", description: Text("Les filtres et les brosses de tes appareils apparaîtront ici.")) }
                let worn = list.filter { $0.level >= .warning }, fine = list.filter { $0.level < .warning }
                if !worn.isEmpty { Section { ForEach(worn) { CareRow(care: $0, showDevice: true) } } header: { Text("À remplacer") } footer: { Text("Change la pièce, puis remets son compteur à zéro. Le compteur mesure un temps d'utilisation : regarde aussi l'état réel de la pièce.") } }
                if !fine.isEmpty { Section("En bon état") { ForEach(fine) { CareRow(care: $0, showDevice: true) } } }
            }
            .formStyle(.grouped).navigationTitle("Entretien").inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
        .sheetSize()
    }
}

struct CareRow: View {
    @Environment(Home.self) private var home
    let care: Care
    let showDevice: Bool
    @State private var asking = false
    var body: some View {
        let c = care
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 5)
                Circle().trim(from: 0, to: max(0.02, c.percent / 100)).stroke(c.level.color, style: .init(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                Text("\(Int(c.percent))").font(.caption.weight(.semibold).monospacedDigit())
            }
            .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name).font(.subheadline.weight(.medium))
                Text(showDevice ? c.device.name : detail).font(.footnote).foregroundStyle(.secondary)
                if showDevice, c.lastReset != nil { Text(detail).font(.footnote).foregroundStyle(.secondary) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue("\(Int(c.percent)) % restants")
            Spacer(minLength: 8)
            if c.reset != nil {
                Button("Remplacé") { asking = true }.buttonStyle(.bordered).buttonBorderShape(.capsule).font(.footnote.weight(.semibold)).disabled(!c.device.isAvailable)
                    .confirmationDialog("\(c.name) : pièce remplacée ?", isPresented: $asking, titleVisibility: .visible) {
                        Button("Remettre le compteur à zéro") { home.reset(c) }
                    } message: { Text("Le compteur de « \(c.device.name) » repartira à 100 %. Ça ne s'annule pas : fais-le seulement après avoir changé la pièce.") }
            }
        }
        .padding(.vertical, 2)
    }
    private var detail: String {
        if let d = care.lastReset { return "Remplacé \(d.formatted(.relative(presentation: .named).locale(Labels.fr)))" }
        return care.advice
    }
}
