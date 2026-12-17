import AppKit
import ApplicationServices

@MainActor
enum EvniaWindowFocus {
    struct Display {
        let id: CGDirectDisplayID
        let bounds: CGRect
    }

    static func focusedDisplay() -> CGDirectDisplayID? {
        guard let window = frontWindow() else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: 64)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success,
            count < ids.count
        else { return nil }
        let displays = ids.prefix(Int(count)).map { Display(id: $0, bounds: CGDisplayBounds($0)) }
        guard let id = largestIntersection(window: window, displays: displays),
            CGDisplayIsBuiltin(id) == 0, CGDisplayIsInMirrorSet(id) == 0,
            CGDisplayIsAsleep(id) == 0, CGDisplayIsActive(id) != 0,
            CGDisplayIsOnline(id) != 0
        else { return nil }
        return id
    }

    static func largestIntersection(window: CGRect, displays: [Display]) -> CGDirectDisplayID? {
        guard valid(window) else { return nil }
        var largest: CGFloat = 0
        var winner: CGDirectDisplayID?
        for display in displays {
            guard display.id != kCGNullDirectDisplay, valid(display.bounds) else { return nil }
            let overlap = window.intersection(display.bounds)
            if overlap.isEmpty { continue }
            let area = overlap.width * overlap.height
            if area > largest {
                largest = area
                winner = display.id
            } else if area == largest {
                winner = nil
            }
        }
        return winner
    }

    private static func valid(_ rect: CGRect) -> Bool {
        rect.size.width > 0 && rect.size.height > 0 && rect.minX.isFinite && rect.minY.isFinite && rect.maxX.isFinite && rect.maxY.isFinite
            && !rect.isInfinite
    }

    private static func frontWindow() -> CGRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid > 0 else {
            return nil
        }
        let app = AXUIElementCreateApplication(pid)
        // Bound each cross-process call without changing the app's global AX timeout.
        guard AXUIElementSetMessagingTimeout(app, 0.015) == .success,
            let window = focusedWindow(in: app),
            AXUIElementSetMessagingTimeout(window, 0.015) == .success
        else { return nil }

        let attributes = [kAXPositionAttribute, kAXSizeAttribute, kAXMinimizedAttribute] as CFArray
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(window, attributes, .stopOnError, &values) == .success,
            let data = values as? [AnyObject], data.count == 3,
            data[2] as? Bool == false,
            CFGetTypeID(data[0]) == AXValueGetTypeID(),
            CFGetTypeID(data[1]) == AXValueGetTypeID()
        else { return nil }

        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(data[0] as! AXValue, .cgPoint, &position),
            AXValueGetValue(data[1] as! AXValue, .cgSize, &size),
            let current = focusedWindow(in: app), CFEqual(current, window),
            NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        else { return nil }
        // AX and Quartz both measure in global points from the main screen's upper left.
        return CGRect(origin: position, size: size)
    }

    private static func focusedWindow(in app: AXUIElement) -> AXUIElement? {
        var values: CFArray?
        let attributes = [kAXFrontmostAttribute, kAXFocusedWindowAttribute] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(app, attributes, .stopOnError, &values) == .success,
            let data = values as? [AnyObject], data.count == 2,
            data[0] as? Bool == true, CFGetTypeID(data[1]) == AXUIElementGetTypeID()
        else { return nil }
        return (data[1] as! AXUIElement)
    }
}
