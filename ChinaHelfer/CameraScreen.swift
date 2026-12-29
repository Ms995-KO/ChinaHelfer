import AVFoundation
import SwiftUI
import VisionKit

struct TextLabel: Identifiable, Equatable {
    let id: UUID
    let chinese: String
    let rect: CGRect
    var english: String?
}

@MainActor
final class CameraModel: ObservableObject {
    @Published var labels: [TextLabel] = []
    private var cache: [String: String] = [:]
    private var requested: Set<String> = []

    func update(_ items: [RecognizedItem], translator: Translator) {
        var next: [TextLabel] = []
        for item in items {
            guard case .text(let text) = item else { continue }
            let chinese = text.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.containsChinese(chinese) else { continue }

            let b = item.bounds
            let xs = [b.topLeft.x, b.topRight.x, b.bottomLeft.x, b.bottomRight.x]
            let ys = [b.topLeft.y, b.topRight.y, b.bottomLeft.y, b.bottomRight.y]
            let rect = CGRect(x: xs.min()!, y: ys.min()!,
                              width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)

            // Keep the old translation until the new one arrives, to avoid flicker.
            let previous = labels.first { $0.id == item.id }?.english
            next.append(TextLabel(id: item.id, chinese: chinese, rect: rect,
                                  english: cache[chinese] ?? previous))
            request(chinese, translator: translator)
        }
        labels = next
    }

    private func request(_ chinese: String, translator: Translator) {
        guard cache[chinese] == nil, !requested.contains(chinese) else { return }
        requested.insert(chinese)
        translator.translate(chinese) { [weak self] english in
            guard let self else { return }
            self.requested.remove(chinese)
            guard let english else { return }
            self.cache[chinese] = english
            for i in self.labels.indices where self.labels[i].chinese == chinese {
                self.labels[i].english = english
            }
        }
    }

    private static func containsChinese(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value)
        }
    }
}

struct CameraScreen: View {
    @ObservedObject var translator: Translator
    let isActive: Bool

    @StateObject private var model = CameraModel()
    @State private var allowed: Bool?
    @State private var selected: TextLabel?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !DataScannerViewController.isSupported {
                message("Dieses Gerät unterstützt die Live-Texterkennung nicht (nötig ist ein iPhone XS/XR oder neuer).")
            } else if allowed == false {
                message("Bitte erlaube die Kamera: Einstellungen > Apps > China Helfer > Kamera.")
            } else if allowed == true && isActive {
                ScannerView { items in model.update(items, translator: translator) }
                    .overlay {
                        GeometryReader { geo in
                            ZStack(alignment: .topLeading) {
                                Color.clear
                                ForEach(model.labels) { label in
                                    labelView(label, screenWidth: geo.size.width)
                                }
                            }
                        }
                    }
                    .ignoresSafeArea()
                hint
            }
        }
        .task {
            allowed = await AVCaptureDevice.requestAccess(for: .video)
        }
        .sheet(item: $selected) { label in
            DetailSheet(label: label).presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private func labelView(_ label: TextLabel, screenWidth: CGFloat) -> some View {
        if let english = label.english {
            let room = screenWidth - label.rect.maxX - 14
            let bubble = Button { selected = label } label: {
                Text(english)
                    .font(.system(size: 15, weight: .semibold))
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.blue.opacity(0.9), in: RoundedRectangle(cornerRadius: 7))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if room >= 100 {
                // Enough space: to the right of the Chinese text.
                bubble
                    .frame(width: room, height: label.rect.height, alignment: .leading)
                    .offset(x: label.rect.maxX + 6, y: label.rect.minY)
            } else {
                // Otherwise directly above it.
                let x = min(max(label.rect.minX, 8), max(8, screenWidth - 208))
                bubble
                    .frame(width: screenWidth - x - 8, height: 0, alignment: .bottomLeading)
                    .offset(x: x, y: label.rect.minY - 4)
            }
        }
    }

    private var hint: some View {
        VStack {
            if translator.status == .failed {
                pill("Sprachpaket fehlt – bitte im Tab „Offline“ laden")
            } else if translator.status == .preparing {
                pill("Sprachpaket wird vorbereitet …")
            } else if model.labels.isEmpty {
                pill("Halte die Kamera auf chinesischen Text")
            }
            Spacer()
        }
        .padding(.top, 12)
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(32)
    }
}

struct DetailSheet: View {
    let label: TextLabel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(label.english ?? "").font(.title2.bold())
                Divider()
                Text(label.chinese).font(.title3).foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
    }
}

struct ScannerView: UIViewControllerRepresentable {
    let onChange: ([RecognizedItem]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.text(languages: ["zh-Hans", "zh-Hant"])],
            qualityLevel: .accurate,
            recognizesMultipleItems: true,
            isHighFrameRateTrackingEnabled: true,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: false,
            isHighlightingEnabled: false)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onChange = onChange
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController,
                                          coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onChange: ([RecognizedItem]) -> Void

        init(onChange: @escaping ([RecognizedItem]) -> Void) { self.onChange = onChange }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            onChange(allItems)
        }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            onChange(allItems)
        }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         didRemove removedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            onChange(allItems)
        }
    }
}
