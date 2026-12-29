import AppKit
import ApplicationServices
import OpenTileCore

struct ManagedWindow {
    let element: AXUIElement
    let app: NSRunningApplication
}

class WindowDriver {
    var target: ManagedWindow?
    var lastExternal: NSRunningApplication?
    static var trusted: Bool { AXIsProcessTrusted() }
    private var blockedApp: NSRunningApplication?

    static var permissionPath: String {
        if #available(macOS 27.3, *) {
            return "Privacy & Security → System & App Protection Override"
        }
        if #available(macOS 27, *) {
            return "Privacy & Security → Device Control and Data Access"
        }
        return "Privacy & Security → Accessibility"
    }

    var permissionMessage: String {
        let name = blockedApp?.localizedName ?? "the active app"
        if #available(macOS 27.3, *) {
            return "To tile \(name), click Enable window control, then choose + → Recently Requested → OpenTile.app in System Settings."
        }
        return "macOS denied access to \(name). Allow OpenTile in \(Self.permissionPath)."
    }

    var needsPermission: Bool { blockedApp != nil || !Self.trusted }

    @discardableResult
    func requestPermission() -> NSRunningApplication? {
        let app = blockedApp ?? lastExternal
        var options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        #if compiler(>=6.4)
        if #available(macOS 27.3, *), let id = app?.bundleIdentifier {
            options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = id
        }
        #endif
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        return app
    }

    // The trust query is advisory. A target can accept a request even when
    // the preliminary check returns false, or deny an individual operation.
    func checkAccess(_ result: AXError, to app: NSRunningApplication) throws {
        if result == .apiDisabled {
            blockedApp = app
            throw ConfigError.invalid(permissionMessage)
        }
        blockedApp = nil
    }

    func capture() throws {
        target = nil
        blockedApp = nil
        let front = NSWorkspace.shared.frontmostApplication
        let app = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? lastExternal : front
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { throw ConfigError.invalid("Activate a window in another application first.") }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.5)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &value)
        try checkAccess(error, to: app)
        guard error == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { throw ConfigError.invalid("\(app.localizedName ?? "The application") has no accessible focused window.") }
        target = ManagedWindow(element: unsafeBitCast(value, to: AXUIElement.self), app: app)
    }
    func frame() -> CGRect? {
        guard let element = target?.element else { return nil }
        var p: CFTypeRef?, s: CFTypeRef?, point = CGPoint.zero, size = CGSize.zero
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &s) == .success,
              let p, let s, CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
              AXValueGetValue(unsafeBitCast(p, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeBitCast(s, to: AXValue.self), .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
    func apply(_ frame: CGRect) throws -> CGRect {
        guard let target else { throw ConfigError.invalid("No target window selected.") }
        let element = target.element
        var point = frame.origin, size = frame.size
        guard let p = AXValueCreate(.cgPoint, &point), let s = AXValueCreate(.cgSize, &size) else { throw ConfigError.invalid("Invalid window frame.") }
        // A successful AX write can still leave a window at its old origin.
        // Move before growing it, then verify both attributes independently.
        func move() throws {
            let result = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, p)
            try checkAccess(result, to: target.app)
            guard result == .success else {
                throw ConfigError.invalid("The application refused to move this window (AX \(result.rawValue)).")
            }
        }
        func resize() throws {
            let result = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, s)
            try checkAccess(result, to: target.app)
            guard result == .success else {
                throw ConfigError.invalid("The application refused to resize this window (AX \(result.rawValue)).")
            }
        }
        func readFrame() throws -> CGRect {
            guard let actual = self.frame() else { throw ConfigError.invalid("Could not verify the resized window.") }
            return actual
        }
        func moved(_ actual: CGRect) -> Bool {
            abs(actual.minX - frame.minX) < 1 && abs(actual.minY - frame.minY) < 1
        }

        let initial = try readFrame()
        if initial.width > frame.width || initial.height > frame.height {
            try resize()
        }
        try move()
        try resize()
        var actual = try readFrame()
        if !moved(actual) {
            // Some apps finish a resize on their next event-loop turn.
            Thread.sleep(forTimeInterval: 0.04)
            try move()
            actual = try readFrame()
            if moved(actual) && actual.size != frame.size {
                try resize()
                actual = try readFrame()
            }
        }
        return actual
    }
    static var primaryTop: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }
    static func visibleFrame(_ screen: NSScreen) -> CGRect {
        CGRect(x: screen.visibleFrame.minX, y: primaryTop-screen.visibleFrame.maxY, width: screen.visibleFrame.width, height: screen.visibleFrame.height)
    }
    static func cocoaFrame(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: primaryTop-frame.maxY, width: frame.width, height: frame.height)
    }
    func screen() -> NSScreen? {
        guard let frame = frame() else { return NSScreen.main }
        return NSScreen.screens.max { a, b in
            let x = frame.intersection(Self.visibleFrame(a)), y = frame.intersection(Self.visibleFrame(b))
            return max(0,x.width)*max(0,x.height) < max(0,y.width)*max(0,y.height)
        }
    }
}
