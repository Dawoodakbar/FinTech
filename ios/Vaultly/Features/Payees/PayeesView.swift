import SwiftUI

@MainActor
@Observable
final class PayeesViewModel {
    private(set) var payees: [Payee] = []
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var errorMessage: String?

    let banking: any BankingService

    init(banking: any BankingService) {
        self.banking = banking
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            payees = try await banking.payees()
            errorMessage = nil
            hasLoaded = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func added(_ payee: Payee) {
        payees.append(payee)
    }

    /// Removes the row straight away; puts it back if the server says no.
    func delete(_ payee: Payee) async {
        payees.removeAll { $0.id == payee.id }
        do {
            try await banking.deletePayee(id: payee.id)
        } catch {
            errorMessage = error.localizedDescription
            await load()
        }
    }
}

/// "Pay someone": the list of saved payees.
struct PayeesView: View {
    @State private var model: PayeesViewModel
    @State private var showAdd = false
    @State private var payeeToDelete: Payee?
    private let onMoneySent: () -> Void

    init(banking: any BankingService, onMoneySent: @escaping () -> Void) {
        _model = State(initialValue: PayeesViewModel(banking: banking))
        self.onMoneySent = onMoneySent
    }

    var body: some View {
        List {
            if !model.hasLoaded && model.isLoading {
                HStack { Spacer(); ProgressView("Loading payees…"); Spacer() }
                    .padding(.vertical, 24)
            } else if let error = model.errorMessage, !model.hasLoaded {
                ContentUnavailableView {
                    Label("Couldn't load payees", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try again") { Task { await model.load() } }.buttonStyle(.borderedProminent)
                }
            } else if model.payees.isEmpty {
                ContentUnavailableView {
                    Label("No payees yet", systemImage: "person.crop.circle.badge.plus")
                } description: {
                    Text("Save someone's account number once, then send them money any time.")
                } actions: {
                    Button("Add payee") { showAdd = true }.buttonStyle(.borderedProminent)
                }
            } else {
                if let error = model.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
                Section {
                    ForEach(model.payees) { payee in
                        // A direct link: a `navigationDestination(for:)` declared on this pushed screen
                        // was ignored on iOS 27, so tapping a payee did nothing.
                        NavigationLink {
                            PayPayeeView(payee: payee, banking: model.banking, onSent: onMoneySent)
                        } label: {
                            PayeeRow(payee: payee)
                        }
                            .swipeActions {
                                Button("Delete", role: .destructive) { payeeToDelete = payee }
                            }
                    }
                } footer: {
                    Text("Swipe left on a payee to delete it.")
                }
            }
        }
        .navigationTitle("Pay someone")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAdd = true } label: { Label("Add payee", systemImage: "plus") }
            }
        }
        .task { if !model.hasLoaded { await model.load() } }
        .refreshable { await model.load() }
        .sheet(isPresented: $showAdd) {
            AddPayeeView(banking: model.banking) { model.added($0) }
        }
        .confirmationDialog("Delete \(payeeToDelete?.nickname ?? "payee")?",
                            isPresented: Binding(get: { payeeToDelete != nil },
                                                 set: { if !$0 { payeeToDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete payee", role: .destructive) {
                if let payee = payeeToDelete { Task { await model.delete(payee) } }
            }
        } message: {
            Text("You can add them again later with their account number.")
        }
    }
}

struct PayeeRow: View {
    let payee: Payee

    var body: some View {
        HStack(spacing: 12) {
            Text(String(payee.nickname.prefix(1)).uppercased())
                .font(.headline)
                .frame(width: 36, height: 36)
                .background(Color.accentColor.opacity(0.15), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(payee.nickname).font(.body)
                Text("\(payee.holderName) · \(payee.maskedNumber)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("Payees") {
    NavigationStack {
        PayeesView(banking: PreviewData.banking) {}
    }
    .environment(AppState.preview())
}

#Preview("Payees – none yet") {
    NavigationStack {
        PayeesView(banking: PreviewBankingStub(.empty)) {}
    }
    .environment(AppState.preview())
}

#Preview("Payees – offline") {
    NavigationStack {
        PayeesView(banking: PreviewBankingStub(.offline)) {}
    }
    .environment(AppState.preview())
}

#Preview("Payee rows", traits: .sizeThatFitsLayout) {
    List {
        PayeeRow(payee: PreviewData.payee)
        PayeeRow(payee: PreviewData.otherPayee)
    }
    .frame(height: 180)
}
