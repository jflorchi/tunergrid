import SwiftUI

@main
struct TunerGridTVApp: App {
    @State private var authManager = AuthManager()

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environment(authManager)
        }
    }
}
