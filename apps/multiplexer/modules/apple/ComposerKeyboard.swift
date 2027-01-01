#if os(iOS)
import UIKit

// The panel keeps its toolbar reservation until UIKit finishes showing the keyboard.
final class ComposerKeyboardInstance: ExactNativeInstance {
    private let observer: ComposerKeyboardObserver
    override var view: ExactNativeView { observer }

    @MainActor init(_ events: ExactNativeEvents) {
        observer = ComposerKeyboardObserver(events: events)
        super.init(events: events)
    }
}

private final class ComposerKeyboardObserver: UIView {
    private let events: ExactNativeEvents

    init(events: ExactNativeEvents) {
        self.events = events
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardShown(_:)),
                                               name: UIResponder.keyboardDidShowNotification, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func keyboardShown(_ notification: Notification) {
        guard let window, window.isKeyWindow else { return }
        if let screen = notification.object as? UIScreen, screen !== window.screen { return }
        events.message("shown")
    }
}
#endif
