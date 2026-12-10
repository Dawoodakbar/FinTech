import SwiftUI

/// Everything shown on a receipt after money is sent.
struct TransferReceipt: Identifiable, Hashable {
    /// Transaction reference returned by the backend.
    let id: UUID
    let amount: Money
    let fromName: String
    let toName: String
    /// Extra line under the recipient, e.g. "A***** K*** · •••• 3004".
    let toDetail: String?
    let note: String
    let date: Date

    var reference: String { String(id.uuidString.prefix(8)).uppercased() }
}

/// Success screen with the receipt and a "Share receipt" button (shares a PNG image).
struct TransferReceiptView: View {
    let receipt: TransferReceipt
    let onDone: () -> Void

    @Environment(\.displayScale) private var displayScale
    @State private var shareImage: Image?

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text("Money sent").font(.title2.bold())

                ReceiptCard(receipt: receipt)
                    .background(.background.secondary, in: .rect(cornerRadius: 16))

                if let shareImage {
                    ShareLink(item: shareImage,
                              preview: SharePreview("Transfer receipt \(receipt.reference)", image: shareImage)) {
                        Label("Share receipt", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                Button("Done", action: onDone)
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
            }
            .padding()
        }
        .navigationTitle("Receipt")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .interactiveDismissDisabled()
        .onAppear { shareImage = renderImage() }
    }

    /// Draws the receipt card into an image (always light mode, white background) for sharing.
    private func renderImage() -> Image? {
        let card = VStack(spacing: 12) {
            Text("FinTech").font(.headline)
            ReceiptCard(receipt: receipt)
        }
        .padding(20)
        .frame(width: 380)
        .background(Color.white)
        .environment(\.colorScheme, .light)

        let renderer = ImageRenderer(content: card)
        renderer.scale = displayScale
        return renderer.uiImage.map { Image(uiImage: $0) }
    }
}

/// The receipt itself — used on screen and for the shared image.
struct ReceiptCard: View {
    let receipt: TransferReceipt

    var body: some View {
        VStack(spacing: 16) {
            Text(receipt.amount.formatted())
                .font(.largeTitle.bold())
                .monospacedDigit()

            VStack(spacing: 10) {
                row("To") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(receipt.toName)
                        if let detail = receipt.toDetail {
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                row("From") { Text(receipt.fromName) }
                if !receipt.note.isEmpty { row("Note") { Text(receipt.note) } }
                row("Date") { Text(receipt.date.formatted(date: .abbreviated, time: .shortened)) }
                row("Reference") { Text(receipt.reference).font(.body.monospaced()) }
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 16)
            content().multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

#Preview("Receipt") {
    NavigationStack {
        TransferReceiptView(receipt: PreviewData.receipt) {}
    }
}

#Preview("Receipt card", traits: .sizeThatFitsLayout) {
    ReceiptCard(receipt: PreviewData.receipt)
        .frame(width: 360)
}
