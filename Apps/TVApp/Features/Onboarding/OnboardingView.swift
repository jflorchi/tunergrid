import SwiftUI

struct OnboardingView: View {
    @Environment(AuthManager.self) private var authManager
    @State private var serverURLText = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case serverURL, username, password }

    var body: some View {
        NavigationStack {
            ZStack {
                TV.bg.ignoresSafeArea()
                guideBackdrop

                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 52)
                    connectionPanel
                    Spacer(minLength: 52)
                }
                .padding(.horizontal, 64)
            }
        }
    }

    private var topBar: some View {
        HStack {
            HStack(spacing: 12) {
                Image("AppLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 78, height: 78)
                (Text("Tuner").foregroundStyle(TV.ink)
                 + Text("Grid").foregroundStyle(TV.accent))
                    .font(.system(size: 44, weight: .bold))
            }
            Spacer()
            Text("SIGN IN")
                .font(.system(size: 24, weight: .bold, design: .monospaced))
                .foregroundStyle(TV.ink3)
        }
        .frame(height: TV.topBarH)
    }

    private var connectionPanel: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 26) {
                Text("Connect to Server")
                    .font(.system(size: 56, weight: .bold))
                    .foregroundStyle(TV.ink)

                Text("Enter your Dispatcharr server details to load your channel guide.")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(TV.ink2)
                    .lineLimit(2)
            }
            .frame(width: 620, alignment: .leading)
            .padding(.trailing, 56)

            VStack(spacing: 24) {
                TextField("Server URL", text: $serverURLText)
                    .font(.system(size: 26, weight: .medium))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .autocorrectionDisabled()
                    .focused($focus, equals: .serverURL)
                    .accessibilityIdentifier("serverURLField")

                TextField("Username", text: $username)
                    .font(.system(size: 26, weight: .medium))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .username)
                    .accessibilityIdentifier("usernameField")

                SecureField("Password", text: $password)
                    .font(.system(size: 26, weight: .medium))
                    .focused($focus, equals: .password)
                    .accessibilityIdentifier("passwordField")

                if let error = errorMessage {
                    Text(error)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }

                Button {
                    Task { await signIn() }
                } label: {
                    if isLoading {
                        ProgressView()
                    } else {
                        HStack(spacing: 12) {
                            Image(systemName: "play.rectangle.fill")
                            Text("Connect")
                        }
                        .font(.system(size: 30, weight: .bold))
                        .frame(maxWidth: .infinity)
                    }
                }
                .disabled(isLoading)
                .accessibilityIdentifier("connectButton")
            }
            .frame(width: 640)
        }
        .padding(56)
        .background(TV.panel.opacity(0.92))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(TV.line2, lineWidth: 1)
        }
        .overlay(alignment: .top) {
            TV.accent.opacity(0.82).frame(height: 4)
        }
    }

    private var guideBackdrop: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: TV.topBarH)
            ForEach(0..<8, id: \.self) { index in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(index == 2 ? TV.panel2.opacity(0.58) : TV.panel.opacity(0.42))
                        .frame(width: 168, height: 72)
                    ForEach(0..<5, id: \.self) { slot in
                        RoundedRectangle(cornerRadius: 10)
                            .fill(slot == 1 && index == 2 ? TV.accent.opacity(0.18) : TV.panel.opacity(0.34))
                            .frame(height: 72)
                    }
                }
                .padding(.horizontal, 64)
                TV.line2.opacity(0.45).frame(height: 1)
            }
            Spacer()
        }
        .opacity(0.45)
        .allowsHitTesting(false)
    }

    private func signIn() async {
        errorMessage = nil
        guard !serverURLText.isEmpty, !username.isEmpty, !password.isEmpty else {
            errorMessage = "Please fill in all fields."
            return
        }
        let trimmed = serverURLText.trimmingCharacters(in: .whitespaces)
        guard let serverURL = URL(string: trimmed),
              ["http", "https"].contains(serverURL.scheme?.lowercased()),
              serverURL.host?.isEmpty == false else {
            errorMessage = "Server URL is not valid."
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let client = DispatcharrClient()
            let tokens = try await client.authenticate(
                serverURL: serverURL,
                username: username,
                password: password
            )
            try authManager.signIn(
                serverURL: serverURL,
                accessToken: tokens.access,
                refreshToken: tokens.refresh,
                username: username,
                password: password
            )
        } catch {
            errorMessage = (error as? DispatcharrError)?.errorDescription ?? error.localizedDescription
        }
    }
}
