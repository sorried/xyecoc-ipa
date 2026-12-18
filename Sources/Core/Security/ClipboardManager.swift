import UIKit

@MainActor
final class ClipboardManager: ObservableObject {
    static let shared = ClipboardManager()

    private init() {}

    func copySecurely(text: String, timeout: TimeInterval = 60) {
        UIPasteboard.general.setItems(
            [["public.utf8-plain-text": text]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(timeout)]
        )
    }
}
