import SwiftUI

struct LoadingView: View {
    var body: some View {
        VStack(spacing: 28) {
            ProgressView()
                .controlSize(.large)
            Text("Loading…")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
