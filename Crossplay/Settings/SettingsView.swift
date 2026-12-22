import SwiftUI

/// Crossplay's settings window. Launch at login joins it under its own section later.
struct SettingsView: View {
    let account: SpotifyAccount

    @State private var clientIDText = ""
    @FocusState private var clientIDFocused: Bool

    var body: some View {
        Form {
            Section("Spotify") {
                LabeledContent("Status") { Text(statusText) }
                TextField("Client ID", text: $clientIDText)
                    .disabled(account.state == .signingIn)
                    .focused($clientIDFocused)
                    .onSubmit(commitClientID)
                    .onChange(of: clientIDFocused) { _, focused in
                        if !focused { commitClientID() }
                    }
                signInButton
                DisclosureGroup("How to set up") { SpotifySetupGuide() }
                Text("Signing in lets Crossplay read your Spotify playback queue, and nothing else. It needs Spotify Premium on the account that owns the app.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .onAppear { clientIDText = account.clientID }
    }

    @ViewBuilder
    private var signInButton: some View {
        switch account.state {
        case .signedIn:
            Button("Sign out") { account.signOut() }
        default:
            Button("Sign in to Spotify") {
                commitClientID()
                Task { await account.signIn() }
            }
            .disabled(clientIDText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || account.state == .signingIn)
        }
    }

    private func commitClientID() {
        account.setClientID(clientIDText)
        clientIDText = account.clientID
    }

    private var statusText: String {
        switch account.state {
        case .noClientID, .signedOut: "Not signed in"
        case .signingIn: "Signing in…"
        case .signedIn:
            account.quotaExceeded
                ? "Spotify API quota reached; matching by title until Crossplay restarts" : "Signed in"
        case .error(let message): message
        }
    }
}
