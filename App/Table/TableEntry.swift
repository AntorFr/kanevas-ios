import SwiftUI
import KanevasCore

/// The way into the table mode (AD-table-10): one button over the site, for whoever put a game master's token in this iPad.
/// Without a token it shows on one page only, the one where tokens are made: a child never meets it. With one, on the home of
/// the site and of a universe, and over E-2: anywhere else it would lie on the buttons of the page.
struct TableEntry: View {
    let site: URL
    let place: WebViewModel.Place
    /// The universe the game master was last in, if any.
    let universe: String?
    let open: () -> Void
    @State private var hasToken = false
    @State private var asksToken = false

    var body: some View {
        ZStack {
            Color.clear.frame(width: 0, height: 0)
            if place == .tokens {
                Button { asksToken = true } label: { Label("Jeton de la table", systemImage: "key") }
                    .modifier(TableButtonStyle())
                    .accessibilityIdentifier("tableToken")
            } else if hasToken, place == .home {
                Button(action: open) { Label("Table de jeu", systemImage: "dice") }
                    .modifier(TableButtonStyle())
                    .accessibilityIdentifier("openTable")
            }
        }
        .onAppear(perform: read)
        .sheet(isPresented: $asksToken, onDismiss: read) { TokenForm(site: site, universe: universe ?? "") }
    }

    private func read() { hasToken = TokenStore(site: site).read() != nil }
}

/// The look of the app's own buttons over a page.
struct TableButtonStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.body.weight(.medium))
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .shadow(radius: 4, y: 2)
            .padding(16)
    }
}

/// Puts the token in the Keychain, once the site has said that it opens the table. The value is never shown again.
private struct TokenForm: View {
    let site: URL
    @State var universe: String
    @State private var token = ""
    @State private var known: TableAccess?
    @State private var problem: String?
    @State private var checks = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Jeton", text: $token)
                        .textContentType(.none)
                        .accessibilityIdentifier("tokenField")
                    TextField("Univers (son numéro ou sa clé)", text: $universe)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("universeField")
                } footer: {
                    Text("""
                    Il fait descendre une séance sur cet iPad et rapporte au site ce qui a été joué. Créez-le sur cette page : \
                    « Lecture + écriture » dans votre univers, « Contenu » et « Séance » cochés, puis collez-le ici.
                    """)
                }
                if let problem {
                    Section { Text(problem).foregroundStyle(.red).accessibilityIdentifier("tokenProblem") }
                }
                if let known {
                    Section {
                        LabeledContent("Univers ouvert", value: known.name)
                        Button("Retirer le jeton de cet iPad", role: .destructive, action: remove)
                            .accessibilityIdentifier("removeToken")
                    } footer: {
                        Text("Les séances déjà descendues restent sur l’iPad et se jouent. Sans jeton, le bouton « Table de jeu » disparaît.")
                    }
                }
            }
            .navigationTitle("Jeton de la table")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if checks {
                        ProgressView()
                    } else {
                        Button("Enregistrer", action: save)
                            .disabled(trimmed(token).isEmpty || trimmed(universe).isEmpty)
                            .accessibilityIdentifier("saveToken")
                    }
                }
            }
        }
        .onAppear { known = TokenStore(site: site).read() }
    }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        checks = true
        problem = nil
        Task { @MainActor in
            do {
                try TokenStore(site: site).write(try await TokenCheck.access(token: trimmed(token), universe: trimmed(universe), site: site))
                dismiss()
            } catch let refusal as TokenCheck.Refusal {
                problem = refusal.message
            } catch {
                NSLog("Kanevas table: token not kept: %@", "\(error)")
                problem = "L’iPad n’a pas pu garder le jeton."
            }
            checks = false
        }
    }

    private func remove() {
        do {
            try TokenStore(site: site).remove()
            dismiss()
        } catch {
            problem = "L’iPad n’a pas pu retirer le jeton."
        }
    }
}
