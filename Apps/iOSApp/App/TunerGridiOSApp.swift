import SwiftUI

@main
struct TunerGridiOSApp: App {
    @State private var authManager = AuthManager()
    @State private var castManager = ChromecastManager()

    var body: some Scene {
        WindowGroup {
            IOSRootView()
                .environment(authManager)
                .environment(castManager)
        }
    }
}
