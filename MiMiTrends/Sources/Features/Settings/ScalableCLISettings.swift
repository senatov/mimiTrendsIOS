#if os(macOS) && (DEBUG || DEVELOPER_ID_DMG)
import SwiftUI

struct ScalableCLISettings: View {
    @AppStorage(ScalableCLI.enabledKey) private var enabled = false
    @State private var checking = false
    @State private var message: String?

    var body: some View {
        SettingsGroup(title: "Scalable", compact: true) {
            if enabled {
                Text("Radar checks Scalable quotes for visible and upcoming Radar rows when its ISIN is available.")
                TrendsActionButton(title: "Disconnect Scalable", systemImage: "link.badge.minus") {
                    enabled = false
                    message = nil
                }
            } else {
                Text("Enable Agentic Investing in Scalable, then run this command in Terminal and confirm sign-in in your browser.")
                Text("sc login --local-read-only")
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                TrendsActionButton(title: "Connect Scalable", systemImage: "link") {
                    Task { await connect() }
                }
                .disabled(checking)
            }
            if checking {
                ProgressView("Checking Scalable session…")
            }
            if let message {
                Text(message)
            }
        }
        .font(.callout)
    }

    private func connect() async {
        checking = true
        message = nil
        defer { checking = false }
        do {
            try await ScalableCLI.verifySession()
            enabled = true
        } catch ScalableCLI.Failure.missingCLI {
            message = ScalableCLI.Failure.missingCLI.localizedDescription
        } catch {
            message = "Could not verify the session. Check Scalable CLI sign-in in Terminal and try again."
        }
    }
}
#endif
