import SwiftUI

@MainActor
@Observable
final class DashboardViewModel {
    private(set) var accounts: [Account] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    let banking: any BankingService

    init(banking: any BankingService) {
        self.banking = banking
    }

    /// Total across accounts (all mock accounts share one currency).
    var totalBalance: Money? {
        guard let first = accounts.first else { return nil }
        return accounts.dropFirst().reduce(first.balance) { $0 + $1.balance }
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            accounts = try await banking.accounts()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct DashboardView: View {
    @Environment(AppState.self) private var appState
    @State private var model: DashboardViewModel
    @State private var showTransfer = false

    init(banking: any BankingService) {
        _model = State(initialValue: DashboardViewModel(banking: banking))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Hello, \(appState.session?.fullName ?? "")").font(.subheadline).foregroundStyle(.secondary)
                        Text(model.totalBalance?.formatted() ?? "—").font(.largeTitle.bold())
                        Text("Total balance").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }

                if let error = model.errorMessage {
                    Section {
                        if model.accounts.isEmpty {
                            ContentUnavailableView {
                                Label("Couldn't load your accounts", systemImage: "wifi.exclamationmark")
                            } description: {
                                Text(error)
                            } actions: {
                                Button("Try again") { Task { await model.load() } }
                                    .buttonStyle(.borderedProminent)
                            }
                        } else {
                            // Keep showing the last good data, with a small warning.
                            Label("Couldn't refresh: \(error)", systemImage: "exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                    }
                }

                Section("Accounts") {
                    ForEach(model.accounts) { account in
                        NavigationLink(value: account) {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(account.name).font(.headline)
                                    Text("\(account.type.displayName) · \(account.maskedNumber)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(account.balance.formatted()).monospacedDigit()
                            }
                        }
                    }
                }

                Section("Send money") {
                    NavigationLink {
                        PayeesView(banking: model.banking) { Task { await model.load() } }
                    } label: {
                        Label("Pay someone", systemImage: "person.2")
                    }
                    .disabled(model.accounts.isEmpty)
                    Button { showTransfer = true } label: {
                        Label("Between my accounts", systemImage: "arrow.left.arrow.right")
                    }
                    .disabled(model.accounts.count < 2)
                }

                AppLockSettingsSection(lock: appState.lock)
            }
            .navigationTitle("Vaultly")
            .navigationDestination(for: Account.self) { account in
                AccountDetailView(account: account, banking: model.banking)
            }
            .toolbar {
                Button("Sign out") { Task { await appState.signOut() } }
            }
            .overlay { if model.isLoading && model.accounts.isEmpty { ProgressView() } }
            .task { await model.load() }
            .refreshable { await model.load() }
            .sheet(isPresented: $showTransfer, onDismiss: { Task { await model.load() } }) {
                TransferView(accounts: model.accounts, banking: model.banking)
            }
        }
    }
}

#Preview("Dashboard") {
    DashboardView(banking: PreviewData.banking)
        .environment(AppState.preview())
}

#Preview("Dashboard – dark") {
    DashboardView(banking: PreviewData.banking)
        .environment(AppState.preview())
        .preferredColorScheme(.dark)
}

#Preview("Dashboard – offline") {
    DashboardView(banking: PreviewBankingStub(.offline))
        .environment(AppState.preview())
}

#Preview("Dashboard – loading") {
    DashboardView(banking: PreviewBankingStub(.loading))
        .environment(AppState.preview())
}
