import AppKit

/// Passive, observe-only: it learns THAT a click or keypress happened, never what was typed or
/// where. The event is never read, stored or sent (NFR-03), and Firefly never injects input.
final class InputObserver {
    private var monitor: Any?

    func start(_ onInput: @escaping () -> Void) {
        stop()
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { _ in
            onInput()
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
