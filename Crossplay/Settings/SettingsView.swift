import SwiftUI

/// Crossplay's settings window.
struct SettingsView: View {
    let account: SpotifyAccount
    @State private var launchAtLogin = LaunchAtLogin()

    @State private var clientIDText = ""
    @FocusState private var clientIDFocused: Bool

    var body: some View {
        Form {
            Section { header }
            Section("General") { launchAtLoginRows }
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
        .onAppear {
            clientIDText = account.clientID
            launchAtLogin.refresh()
        }
    }

    @ViewBuilder
    private var launchAtLoginRows: some View {
        Toggle("Open at login", isOn: Binding(
            get: { launchAtLogin.isEnabled },
            set: { launchAtLogin.set($0) }))
        if launchAtLogin.needsApproval {
            HStack {
                Text("Allow Crossplay in Login Items to finish turning this on.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Open Login Items") { launchAtLogin.openLoginItems() }
            }
        }
        if let error = launchAtLogin.errorText {
            Text(error).font(.callout).foregroundStyle(.red)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Crossplay").font(.title2.weight(.semibold))
                Text("Plays what Spotify plays in Apple Music.")
                    .foregroundStyle(.secondary)
                Text(versionText).font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(version) (\(build))"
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
