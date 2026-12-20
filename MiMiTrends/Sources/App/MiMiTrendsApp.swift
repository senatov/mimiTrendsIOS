import SwiftUI

@main
struct MiMiTrendsApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if os(macOS)
        LocalAccountInstanceGuard.activateExistingInstanceOrExit()
        #endif
        let log = AppDiagnostics.shared
        log.record(.info, "App", "launched", "version=\(AppIdentity.version) pid=\(ProcessInfo.processInfo.processIdentifier)")
        if let url = log.fileURL() {
            log.record(.info, "App", "diagnostics-ready", "file=\(url.path)")
        }
    }
    
    /// App version from CFBundleShortVersionString (e.g. "0.9.4")
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0"
    }

    var body: some Scene {
        WindowGroup(AppIdentity.windowTitle) {
            #if os(macOS) && DEVELOPER_ID_DMG
            MacReleaseStartupView()
            #elseif DEBUG
            if ProcessInfo.processInfo.arguments.contains("--chart-diagnostics") {
                RadarChartDiagnosticView()
            } else {
                ContentView()
            }
            #else
            ContentView()
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 1180, height: 780)
        #endif
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { AppDiagnostics.shared.flushHTTPSummary() }
            AppDiagnostics.shared.record(.info, "App", "scene-phase", "phase=\(phase)")
        }
    }
}
