import AppKit
import Foundation

/// Full-screen borderless window floating above menu bar and Dock for instant Lightshot-style selection.
public final class OverlayWindow: NSWindow {
    public init(screenFrame: CGRect) {
        super.init(
            contentRect: screenFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.setFrame(screenFrame, display: false)
        self.level = .screenSaver
        self.animationBehavior = .none
        self.isOpaque = true
        self.backgroundColor = .black
        self.hasShadow = false
        self.acceptsMouseMovedEvents = true
        self.ignoresMouseEvents = false
        self.isReleasedWhenClosed = false
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }
}
