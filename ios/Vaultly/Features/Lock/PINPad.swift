import SwiftUI

/// Six dots and a number pad. Calls `onComplete` when the sixth digit is typed, then clears itself.
/// Our own pad (not the system keyboard), so the PIN is never offered to autocorrect or third-party keyboards.
struct PINPad: View {
    let onComplete: (String) -> Void
    @State private var digits = ""

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 14) {
                ForEach(0..<PINVault.length, id: \.self) { index in
                    Circle()
                        .fill(index < digits.count ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                        .frame(width: 14, height: 14)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(digits.count) of \(PINVault.length) digits entered")

            Grid(horizontalSpacing: 20, verticalSpacing: 12) {
                ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]], id: \.self) { row in
                    GridRow { ForEach(row, id: \.self) { key($0) } }
                }
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    key("0")
                    Button {
                        if !digits.isEmpty { digits.removeLast() }
                    } label: {
                        Image(systemName: "delete.left").font(.title2).frame(width: 68, height: 56)
                    }
                    .accessibilityLabel("Delete")
                }
            }
        }
    }

    private func key(_ digit: String) -> some View {
        Button {
            guard digits.count < PINVault.length else { return }
            digits += digit
            if digits.count == PINVault.length {
                let pin = digits
                digits = ""
                onComplete(pin)
            }
        } label: {
            Text(digit).font(.title2.weight(.medium)).frame(width: 68, height: 56)
        }
        .buttonStyle(.bordered)
    }
}

#Preview("PIN pad") {
    PINPad { _ in }
}
