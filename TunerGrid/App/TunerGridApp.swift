import SwiftUI
import AVFoundation

@main
struct TunerGridApp: App {
    @State private var authManager = AuthManager()

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environment(authManager)
                .task {
                    try? AVAudioSession.sharedInstance().setCategory(.playback)
                }
        }
    }
}
