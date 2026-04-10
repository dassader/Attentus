import AppKit
import Combine
import CoreGraphics

@MainActor
final class ModifierKeyObserver: ObservableObject {
    @Published private(set) var isCommandPressed = ModifierKeyObserver.currentCommandPressed
    @Published private(set) var isOptionPressed = ModifierKeyObserver.currentOptionPressed

    private var localMonitor: Any?

    init() {
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.flagsChanged, .leftMouseDown, .leftMouseUp, .keyDown, .keyUp]
        ) { [weak self] event in
            self?.isCommandPressed = event.modifierFlags.contains(.command)
            self?.isOptionPressed = event.modifierFlags.contains(.option)
            return event
        }
    }

    deinit {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
    }

    static var currentCommandPressed: Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
    }

    static var currentOptionPressed: Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
    }
}
