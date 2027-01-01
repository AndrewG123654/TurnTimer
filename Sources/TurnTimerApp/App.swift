#if os(iOS)
import ActivityKit
#endif
import SwiftUI
import TurnUI

@main struct TurnTimerApp: App {
    #if os(iOS)
    init() {
        Phone.awake = { UIApplication.shared.isIdleTimerDisabled = $0 }
        Phone.island = { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first?.safeAreaInsets.top }.max() ?? 0 > 50 }
        Phone.live = { ActivityAuthorizationInfo().areActivitiesEnabled }
        Phone.open = { u, done in UIApplication.shared.open(u, options: [:], completionHandler: done) }
    }
    #endif
    var body: some Scene {
        WindowGroup {
            RootScreen(demo: CommandLine.arguments.contains("--demo"))
            #if os(macOS)
                .frame(width: 390, height: 800).onAppear { NSApplication.shared.setActivationPolicy(.accessory) }
            #endif
        }
        #if os(macOS)
        .windowResizability(.contentSize)
        #endif
    }
}
