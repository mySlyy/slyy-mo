import SwiftUI
import VisionKit

struct PairView: View {
    @EnvironmentObject private var model: AppModel
    let revoked: Bool
    @State private var scanning = false
    @State private var pasting = false
    @State private var code = ""
    @State private var busy = false
    @State private var notice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 10) {
                Circle().fill(Palette.blue).frame(width: 22, height: 22)
                Text(verbatim: "slyy").font(.system(size: 32, weight: .bold))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("pair.title").font(.system(size: 26, weight: .semibold))
                Text("pair.body").foregroundStyle(Palette.muted)
            }
            if let notice { Text(notice).foregroundStyle(Palette.danger) }
            else if revoked { Text("conn.revoked").foregroundStyle(Palette.danger) }
            Spacer()
            if pasting {
                TextField("pair.paste.hint", text: $code, axis: .vertical)
                    .lineLimit(2...4)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .overlay(Rectangle().stroke(Palette.ink))
                primary("pair.connect") { submit(code) }.disabled(busy || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                if DataScannerViewController.isSupported {
                    primary("pair.scan") { scanning = true }.disabled(busy)
                }
                Button { pasting = true } label: {
                    Text("pair.paste").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 52)
                }
                .foregroundStyle(Palette.ink)
                .overlay(Rectangle().stroke(Palette.ink))
            }
            Text("pair.help").font(.footnote).foregroundStyle(Palette.muted)
        }
        .padding(EdgeInsets(top: 60, leading: 24, bottom: 24, trailing: 24))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.paper.ignoresSafeArea())
        .sheet(isPresented: $scanning) {
            QRScanner { value in
                scanning = false
                submit(value)
            }
            .ignoresSafeArea()
        }
    }

    private func primary(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 52)
        }
        .foregroundStyle(.white)
        .background(Palette.ink)
    }

    private func submit(_ value: String) {
        guard !busy else { return }
        busy = true
        notice = nil
        Task {
            notice = await model.pair(code: value)
            busy = false
        }
    }
}

/// VisionKit's live QR scanner; nothing is stored or uploaded.
struct QRScanner: UIViewControllerRepresentable {
    let onCode: @MainActor (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        // Start once the controller is in the hierarchy; never restart after a hit.
        guard !scanner.isScanning, !context.coordinator.done else { return }
        try? scanner.startScanning()
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: @MainActor (String) -> Void
        private(set) var done = false

        init(onCode: @escaping @MainActor (String) -> Void) {
            self.onCode = onCode
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for case .barcode(let code) in items {
                if let value = code.payloadStringValue {
                    done = true
                    scanner.stopScanning()
                    onCode(value)
                    return
                }
            }
        }
    }
}
