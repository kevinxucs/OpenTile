import AppKit
import OpenTileCore

final class TilePanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    var onFlags: ((NSEvent) -> Void)?
    let grid = GridView()
    let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let icon = NSImageView()
    private let appName = NSTextField(labelWithString: "")
    private let permissionButton = NSButton()

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen, controller: AppController) {
        let visible = screen.visibleFrame
        let width = min(336, visible.width - 20)
        let height = min(292, visible.height - 20)
        let frame = CGRect(x: visible.midX - width / 2, y: visible.midY - height / 2,
                           width: width, height: height)
        super.init(contentRect: frame, styleMask: [.borderless],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        acceptsMouseMovedEvents = true
        let content = NSView(frame: CGRect(origin: .zero, size: frame.size))
        content.appearance = NSAppearance(named: .darkAqua)
        content.wantsLayer = true
        let opacity: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : 0.76
        content.layer?.backgroundColor = NSColor(srgbRed: 0.105, green: 0.145, blue: 0.205, alpha: opacity).cgColor
        content.layer?.cornerRadius = 17
        content.layer?.borderWidth = 1
        content.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        contentView = content

        func control(_ symbol: String, label: String, x: CGFloat, action: Selector) {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)!
            let button = NSButton(image: image, target: controller, action: action)
            button.isBordered = false
            button.contentTintColor = .secondaryLabelColor
            button.setAccessibilityLabel(label)
            button.toolTip = label
            button.frame = CGRect(x: x, y: height - 43, width: 32, height: 32)
            content.addSubview(button)
        }
        control("xmark", label: "Dismiss", x: 8, action: #selector(AppController.dismiss))
        control("gearshape", label: "Settings", x: width - 40, action: #selector(AppController.showSettings))
        icon.frame = CGRect(x: 49, y: height - 42, width: 30, height: 30)
        icon.imageScaling = .scaleProportionallyUpOrDown
        content.addSubview(icon)
        appName.frame = CGRect(x: 89, y: height - 40, width: width - 133, height: 25)
        appName.font = .systemFont(ofSize: 18, weight: .semibold)
        appName.lineBreakMode = .byTruncatingTail
        content.addSubview(appName)
        grid.isPanelGrid = true
        content.addSubview(grid)
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.maximumNumberOfLines = 3
        content.addSubview(statusLabel)
        permissionButton.title = "Enable window control…"
        permissionButton.target = controller
        permissionButton.action = #selector(AppController.requestWindowControl)
        permissionButton.bezelStyle = .rounded
        content.addSubview(permissionButton)
    }

    func update(target: NSRunningApplication?, issue: String?, trusted: Bool) {
        let name = target?.localizedName ?? "OpenTile"
        title = "OpenTile — \(name)"
        appName.stringValue = name
        icon.image = target?.icon ?? NSApp.applicationIconImage
        statusLabel.stringValue = issue ?? ""
        statusLabel.isHidden = issue == nil
        permissionButton.isHidden = issue == nil || trusted
        let width = frame.width - 36
        let bottom: CGFloat = permissionButton.isHidden ? 14 : 44
        permissionButton.frame = CGRect(x: 16, y: 10, width: 190, height: 26)
        statusLabel.frame = CGRect(x: 18, y: bottom, width: width, height: 44)
        let inset = issue == nil ? bottom : bottom + 48
        grid.frame = CGRect(x: 18, y: inset, width: width, height: frame.height - 56 - inset)
        invalidateShadow()
    }

    override func sendEvent(_ event: NSEvent) {
        // Handle panel shortcuts before a button or the app menu consumes the key.
        if event.type == .keyDown, onKey?(event) == true { return }
        if event.type == .flagsChanged { onFlags?(event) }
        super.sendEvent(event)
    }
}
