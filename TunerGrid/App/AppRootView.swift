import SwiftUI

struct AppRootView: View {
    @Environment(AuthManager.self) private var authManager

    var body: some View {
        if authManager.isAuthenticated {
            EPGGuideView()
        } else {
            OnboardingView()
        }
    }
}
