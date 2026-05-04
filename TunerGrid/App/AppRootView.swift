import SwiftUI

struct AppRootView: View {
    @Environment(AuthManager.self) private var authManager
    @Environment(\.scenePhase) private var scenePhase

    @State private var authenticatedContentID = UUID()
    @State private var backgroundedAt: Date?

    private let freshRestoreThreshold: TimeInterval = 2 * 60

    var body: some View {
        Group {
            if authManager.isAuthenticated {
                EPGGuideView()
                    .id(authenticatedContentID)
            } else {
                OnboardingView()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                backgroundedAt = Date()
            case .active:
                refreshAuthenticatedContentIfNeeded()
                backgroundedAt = nil
            case .inactive:
                break
            @unknown default:
                break
            }
        }
    }

    private func refreshAuthenticatedContentIfNeeded() {
        guard authManager.isAuthenticated,
              let backgroundedAt,
              Date().timeIntervalSince(backgroundedAt) >= freshRestoreThreshold else {
            return
        }
        authenticatedContentID = UUID()
    }
}
