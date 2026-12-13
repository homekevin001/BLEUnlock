import AppKit
import os

/// A temporary, nonactivating window. Never paint over a mirror target.
final class PanelCover: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    static func builtInScreen() -> NSScreen? {
        NSScreen.screens.first { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(id) != 0 && CGDisplayIsActive(id) != 0 &&
                CGDisplayIsAsleep(id) == 0 && CGDisplayIsInMirrorSet(id) == 0 &&
                CGDisplayIsInHWMirrorSet(id) == 0
        }
    }

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        backgroundColor = .black
        isOpaque = true
        hasShadow = false
        ignoresMouseEvents = true
        animationBehavior = .none
        isReleasedWhenClosed = false
        isRestorable = false
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        level = .screenSaver
    }
}

/// Keep the desktop awake. A black frame on an OLED panel needs no
/// brightness setting to save, override or restore after a crash.
final class ClosedLidDisplay {
    private var cover: PanelCover?

    func setCovered(_ requested: Bool) {
        guard requested, let screen = PanelCover.builtInScreen() else {
            if let cover {
                cover.orderOut(nil)
                self.cover = nil
                statusLog.notice("Built-in display cover removed")
            }
            return
        }
        if let cover, cover.isVisible, cover.frame == screen.frame { return }
        let window = cover ?? PanelCover(screen: screen)
        cover = window
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        statusLog.notice("Built-in display cover ordered")
    }
}
