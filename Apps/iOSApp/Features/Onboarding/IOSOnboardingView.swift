import SwiftUI

struct IOSOnboardingView: View {
    @Environment(AuthManager.self) private var authManager

    @State private var serverURLText = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case serverURL
        case username
        case password
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Server URL", text: $serverURLText)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .serverURL)
                        .accessibilityIdentifier("serverURLField")

                    TextField("Username", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .username)
                        .accessibilityIdentifier("usernameField")

                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .focused($focusedField, equals: .password)
                        .accessibilityIdentifier("passwordField")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        Task { await signIn() }
                    } label: {
                        HStack {
                            Text(isLoading ? "Connecting" : "Connect")
                            Spacer()
                            if isLoading {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isLoading)
                    .accessibilityIdentifier("connectButton")
                }
            }
            .navigationTitle("TunerGrid")
            .submitLabel(.go)
            .onSubmit {
                Task { await signIn() }
            }
        }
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
