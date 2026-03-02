import ApplicationServices
import CoreGraphics

/// Thin wrappers over the Accessibility API. Every call fails quietly without permission.
@MainActor
enum AX {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// A stuck app must not freeze Clearstage for the default six seconds.
    private static let shortTimeout: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
    }()

    static func application(_ pid: pid_t) -> AXUIElement {
        _ = shortTimeout
        return AXUIElementCreateApplication(pid)
    }

    static func windows(of pid: pid_t) -> [AXUIElement] {
        value(application(pid), kAXWindowsAttribute) as? [AXUIElement] ?? []
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &out) == .success ? out : nil
    }

    static func title(_ e: AXUIElement) -> String? { value(e, kAXTitleAttribute) as? String }
    static func isMinimized(_ e: AXUIElement) -> Bool { value(e, kAXMinimizedAttribute) as? Bool ?? false }
    static func isFullScreen(_ e: AXUIElement) -> Bool { value(e, "AXFullScreen") as? Bool ?? false }

    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let position = value(e, kAXPositionAttribute), let size = value(e, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        AXValueGetValue(position as! AXValue, .cgPoint, &origin)
        AXValueGetValue(size as! AXValue, .cgSize, &extent)
        return CGRect(origin: origin, size: extent)
    }

    static func set(_ e: AXUIElement, position: CGPoint) {
        var point = position
        guard let v = AXValueCreate(.cgPoint, &point) else { return }
        AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, v)
    }

    static func set(_ e: AXUIElement, size: CGSize) {
        var extent = size
        guard let v = AXValueCreate(.cgSize, &extent) else { return }
        AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, v)
    }

    /// Size, position, size: a window coming from a smaller display is clamped until it has moved.
    static func set(_ e: AXUIElement, frame: CGRect) {
        set(e, size: frame.size)
        set(e, position: frame.origin)
        set(e, size: frame.size)
    }

    static func set(_ e: AXUIElement, minimized: Bool) -> Bool {
        AXUIElementSetAttributeValue(e, kAXMinimizedAttribute as CFString, minimized as CFBoolean) == .success
    }

    static func raise(_ e: AXUIElement) {
        AXUIElementSetAttributeValue(e, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(e, kAXRaiseAction as CFString)
    }

    static func setFrontmost(_ pid: pid_t) {
        AXUIElementSetAttributeValue(application(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }
}
