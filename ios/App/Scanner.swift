import AVFoundation
import BodyCore
import UIKit
import VisionKit

/// Apple's own barcode reader. Codes are checked and written the way the food databases know them.
@MainActor
final class Scanner: UIViewController, DataScannerViewControllerDelegate {
    private let camera = DataScannerViewController(
        recognizedDataTypes: [.barcode(symbologies: [.ean8, .ean13, .upce, .itf14])],
        qualityLevel: .balanced, recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
    private let continuous: Bool
    private let onCode: (String) -> Void
    private let onClose: () -> Void
    private var suppressor = Barcode.Suppressor()
    private let label = UILabel()
    private var isClosed = false

    init(continuous: Bool, onCode: @escaping (String) -> Void, onClose: @escaping () -> Void) {
        self.continuous = continuous
        self.onCode = onCode
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { nil }

    /// Why it cannot be opened. The web screen then offers typing the number.
    static func problem() async -> String? {
        guard DataScannerViewController.isSupported else { return "This device cannot scan barcodes." }
        guard await AVCaptureDevice.requestAccess(for: .video) else { return "The camera is not allowed for Body Tracker. Allow it in Settings." }
        return DataScannerViewController.isAvailable ? nil : "The camera is not available right now."
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        camera.delegate = self
        addChild(camera)
        camera.view.frame = view.bounds
        camera.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(camera.view)
        camera.didMove(toParent: self)

        var style = UIButton.Configuration.glass()
        style.title = continuous ? "Done" : "Cancel"
        style.buttonSize = .large
        let close = UIButton(configuration: style, primaryAction: UIAction { [weak self] _ in self?.close() })
        label.text = "Point at the barcode"
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .headline)
        label.shadowColor = .black
        for item in [close, label] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
            item.centerXAnchor.constraint(equalTo: view.centerXAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            close.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
            label.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        do { try camera.startScanning() } catch { label.text = "The camera could not start." }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        camera.stopScanning()
        if !isClosed {
            isClosed = true
            onClose()
        }
    }

    private func close() { dismiss(animated: true) }

    private func see(_ items: [RecognizedItem]) {
        for case let .barcode(item) in items {
            guard let raw = item.payloadStringValue, let code = Barcode.normalize(raw), suppressor.isNew(code, at: .now) else { continue }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            label.text = code
            onCode(code)
            if !continuous { return close() }
        }
    }

    func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) { see(added) }
    func dataScanner(_ scanner: DataScannerViewController, didUpdate updated: [RecognizedItem], allItems: [RecognizedItem]) { see(updated) }
    func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
        label.text = "The camera stopped."
    }
}
