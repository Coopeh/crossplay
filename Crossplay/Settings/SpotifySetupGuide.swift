import AppKit
import CrossplayCore
import SwiftUI

/// The steps for creating the Spotify app whose Client ID Crossplay signs in with.
struct SpotifySetupGuide: View {
    private static let dashboard = URL(string: "https://developer.spotify.com/dashboard")!

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Open Spotify Developer Dashboard") { NSWorkspace.shared.open(Self.dashboard) }
            Text("1. Create an app.")
            HStack {
                Text("2. Add the redirect URI")
                Text(SpotifyPKCE.redirectURI).textSelection(.enabled).monospaced()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(SpotifyPKCE.redirectURI, forType: .string)
                }
            }
            Text("3. Tick Web API.")
            Text("4. Save, then copy the Client ID into the field above.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
