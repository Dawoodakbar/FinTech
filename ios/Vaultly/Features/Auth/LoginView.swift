import SwiftUI

@MainActor
@Observable
final class LoginViewModel {
    var fullName = ""
    var email = ""
    var password = ""
    var isSignUp = false {
        didSet { errorMessage = nil; infoMessage = nil }
    }
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    /// Non-error notices, e.g. "check your inbox".
    private(set) var infoMessage: String?

    private let auth: any AuthService

    init(auth: any AuthService) {
        self.auth = auth
    }

    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespaces) }
    var isEmailValid: Bool { trimmedEmail.contains("@") && trimmedEmail.contains(".") }

    var canSubmit: Bool {
        let nameOK = !isSignUp || !fullName.trimmingCharacters(in: .whitespaces).isEmpty
        return isEmailValid && password.count >= 8 && nameOK && !isLoading
    }

    /// Returns the session on success so the caller (view) can hand it to AppState.
    func submit() async -> UserSession? {
        guard canSubmit else { return nil }
        isLoading = true
        errorMessage = nil
        infoMessage = nil
        defer { isLoading = false }
        do {
            if isSignUp {
                switch try await auth.signUp(fullName: fullName, email: trimmedEmail, password: password) {
                case .signedIn(let session):
                    password = ""
                    return session
                case .confirmationRequired(let email):
                    password = ""
                    isSignUp = false
                    infoMessage = "We sent a confirmation link to \(email). Tap it, then sign in here."
                    return nil
                }
            } else {
                let session = try await auth.signIn(email: trimmedEmail, password: password)
                password = ""   // don't keep secrets in memory longer than needed
                return session
            }
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func forgotPassword() async {
        guard isEmailValid else {
            errorMessage = "Enter your email above first."
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            try await auth.sendPasswordReset(email: trimmedEmail)
            // Same message whether or not the email exists (prevents account discovery).
            infoMessage = "If an account exists for \(trimmedEmail), a reset link is on its way."
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct LoginView: View {
    @Environment(AppState.self) private var appState
    @State private var model: LoginViewModel
    private let showDemoHint: Bool

    init(auth: any AuthService, showDemoHint: Bool) {
        _model = State(initialValue: LoginViewModel(auth: auth))
        self.showDemoHint = showDemoHint
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model.isSignUp {
                        TextField("Full name", text: $model.fullName)
                            .textContentType(.name)
                    }
                    TextField("Email", text: $model.email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password (min 8 characters)", text: $model.password)
                        .textContentType(model.isSignUp ? .newPassword : .password)
                } footer: {
                    if showDemoHint && !model.isSignUp {
                        Text("Mock mode — demo: \(MockBackend.demoEmail) / \(MockBackend.demoPassword)")
                    }
                }

                if let error = model.errorMessage {
                    Section { Text(error).foregroundStyle(.red) }
                }
                if let info = model.infoMessage {
                    Section { Label(info, systemImage: "envelope.badge").foregroundStyle(.blue) }
                }

                Section {
                    Button {
                        Task {
                            if let session = await model.submit() { appState.didSignIn(session) }
                        }
                    } label: {
                        HStack {
                            Text(model.isSignUp ? "Create account" : "Sign in")
                            if model.isLoading { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(!model.canSubmit)

                    if !model.isSignUp {
                        Button("Forgot password?") { Task { await model.forgotPassword() } }
                            .disabled(model.isLoading)
                    }

                    Button(model.isSignUp ? "I already have an account" : "Create a new account") {
                        model.isSignUp.toggle()
                    }
                }
            }
            .navigationTitle(model.isSignUp ? "Sign up" : "Welcome")
        }
    }
}

#Preview("Login") {
    let container = AppContainer.preview()
    LoginView(auth: container.auth, showDemoHint: true)
        .environment(AppState(container: container))
}

#Preview("Login – Supabase mode (no demo hint)") {
    let container = AppContainer.preview()
    LoginView(auth: container.auth, showDemoHint: false)
        .environment(AppState(container: container))
}
