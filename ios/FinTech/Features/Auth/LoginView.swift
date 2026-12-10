import SwiftUI

@MainActor
@Observable
final class LoginViewModel {
    var fullName = ""
    var email = ""
    var password = ""
    var isSignUp = false
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    private let auth: any AuthService

    init(auth: any AuthService) {
        self.auth = auth
    }

    var canSubmit: Bool {
        let emailOK = email.contains("@") && email.contains(".")
        let nameOK = !isSignUp || !fullName.trimmingCharacters(in: .whitespaces).isEmpty
        return emailOK && password.count >= 8 && nameOK && !isLoading
    }

    /// Returns the session on success so the caller (view) can hand it to AppState.
    func submit() async -> UserSession? {
        guard canSubmit else { return nil }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let trimmedEmail = email.trimmingCharacters(in: .whitespaces)
            let session = isSignUp
                ? try await auth.signUp(fullName: fullName, email: trimmedEmail, password: password)
                : try await auth.signIn(email: trimmedEmail, password: password)
            password = ""   // don't keep secrets in memory longer than needed
            return session
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
}

struct LoginView: View {
    @Environment(AppState.self) private var appState
    @State private var model: LoginViewModel

    init(auth: any AuthService) {
        _model = State(initialValue: LoginViewModel(auth: auth))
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
                    if !model.isSignUp {
                        Text("Demo: \(MockBackend.demoEmail) / \(MockBackend.demoPassword)")
                    }
                }

                if let error = model.errorMessage {
                    Section { Text(error).foregroundStyle(.red) }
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

                    Button(model.isSignUp ? "I already have an account" : "Create a new account") {
                        model.isSignUp.toggle()
                    }
                }
            }
            .navigationTitle(model.isSignUp ? "Sign up" : "Welcome")
        }
    }
}

#Preview {
    let container = AppContainer.preview()
    LoginView(auth: container.auth)
        .environment(AppState(container: container))
}
