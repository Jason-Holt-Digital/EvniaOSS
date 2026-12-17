import AppKit

/// The Menu panel's window. A status-item click can't activate EvniaOSS, so the panel has to become key
/// without activation: then the first click acts, controls draw active, and Esc and ⌘ shortcuts reach it
/// while the user's app stays frontmost.
final class MenuPanelWindow: NSPanel {
    var onClose: (() -> Void)?
    private var top: CGFloat?

    init(content: NSViewController) {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        contentViewController = content
        isFloatingPanel = true
        level = .popUpMenu
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .utilityWindow
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        content.view.wantsLayer = true
        content.view.layer?.cornerRadius = 18
        content.view.layer?.cornerCurve = .continuous
        content.view.layer?.masksToBounds = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { onClose?() }

    /// Opens the panel with its top edge just below `anchor`, centered on it and kept on `screen`.
    /// With `key` false the panel shows without taking the keyboard from the user's app; a click in it makes it key.
    func open(below anchor: NSRect, on screen: NSScreen?, key: Bool) {
        let size = contentViewController?.view.fittingSize ?? frame.size
        var x = anchor.midX - size.width / 2
        if let visible = screen?.visibleFrame {
            x = min(max(x, visible.minX + 6), visible.maxX - size.width - 6)
        }
        top = anchor.minY - 5
        setFrame(NSRect(x: x, y: 0, width: size.width, height: size.height), display: false)
        if key { makeKeyAndOrderFront(nil) } else { orderFrontRegardless() }
    }

    // SwiftUI resizes the window when the panel's content changes height; keep the top edge under the icon.
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var frame = frameRect
        if let top { frame.origin.y = top - frame.height }
        super.setFrame(frame, display: flag)
        invalidateShadow()
    }
}
