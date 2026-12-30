import SwiftUI

/// Champ de mot de passe avec un œil : une faute de frappe cachée fait croire que le compte ne marche pas.
struct SecretField: View {
    let title: String
    @Binding var text: String
    @State private var shown = false
    @FocusState private var focus: Bool
    init(_ title: String, text: Binding<String>) { self.title = title; _text = text }
    var body: some View {
        HStack(spacing: 8) {
            Group { if shown { TextField(title, text: $text).plainInput() } else { SecureField(title, text: $text) } }.focused($focus)
            Button { shown.toggle(); focus = true } label: { Image(systemName: shown ? "eye.slash" : "eye").foregroundStyle(.secondary).frame(minWidth: 28, minHeight: 22).contentShape(.rect) }
                .buttonStyle(.plain).accessibilityLabel(shown ? "Cacher le mot de passe" : "Afficher le mot de passe")
        }
    }
}
