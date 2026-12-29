import BodyCore
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Share sheet, Body Tracker: makes the photo small, puts it in the queue and is gone. The app shows it to the
/// meal scan the next time it opens; an extension may not open the app itself.
final class ShareViewController: UIViewController {
    private let label = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.059, green: 0.075, blue: 0.102, alpha: 1)
        label.textColor = .white
        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = .preferredFont(forTextStyle: .title3)
        label.text = "Saving…"
        label.frame = view.bounds.insetBy(dx: 24, dy: 24)
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(label)
        Task { await take() }
    }

    private func take() async {
        let items = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }.prefix(3)
        var saved = 0
        for item in items { if await save(item) { saved += 1 } }
        label.text = AppGroup.id == nil ? "This copy of the app cannot take photos from other apps: its App Group is missing."
            : saved == 0 ? "That photo could not be read." : "Saved.\nOpen Body Tracker to look at the meal."
        try? await Task.sleep(for: .seconds(saved == 0 ? 2.5 : 1.1))
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func save(_ item: NSItemProvider) async -> Bool {
        await withCheckedContinuation { done in
            // As a file, so that a large photo is never whole in this small process.
            item.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                guard AppGroup.id != nil, let url, let jpeg = Photo.small(url) else { return done.resume(returning: false) }
                done.resume(returning: (try? ShareQueue.add(jpeg)) != nil)
            }
        }
    }
}
