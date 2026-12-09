#if os(macOS) && DEVELOPER_ID_DMG
import SwiftUI

struct MacReleaseStartupView: View {
    @State private var ready = false
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if ready {
                ContentView()
            } else if let error {
                VStack(spacing: 12) {
                    ContentUnavailableView("Could not migrate app data", systemImage: "externaldrive.badge.exclamationmark",
                                           description: Text(error))
                    TrendsActionButton(title: "Retry migration", systemImage: "arrow.clockwise") {
                        self.error = nil
                        attempt += 1
                    }
                }
            } else {
                ProgressView("Preparing app data…")
            }
        }
        .task(id: attempt) {
            guard !ready else { return }
            do {
                try await MacReleaseDataMigration.shared.run()
                ready = true
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
#endif
