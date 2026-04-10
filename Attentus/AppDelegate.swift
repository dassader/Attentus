import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var prepareToQuit: (() async -> Void)?
    var performInitialLaunch: (() async -> Void)?
    var handleDidBecomeActive: (() async -> Void)?
    var isRecordingActive: (() -> Bool)?

    private var quitRequestedFromMenuBar = false

    func requestQuit() {
        Task { @MainActor in
            if let prepareToQuit {
                await prepareToQuit()
            }

            quitRequestedFromMenuBar = true
            NSApplication.shared.terminate(nil)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            await performInitialLaunch?()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { @MainActor in
            await handleDidBecomeActive?()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quitRequestedFromMenuBar {
            return .terminateNow
        }

        return isRecordingActive?() == true ? .terminateCancel : .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
