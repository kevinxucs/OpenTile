import AppKit
import ApplicationServices
import XCTest
import OpenTileCore
@testable import OpenTileApp

private final class UnavailableWindowDriver: WindowDriver {
    override func capture() throws { throw ConfigError.invalid("No accessible test window.") }
}

private final class RecordingWindowDriver: WindowDriver {
    var captures = 0
    var placedFrame: CGRect?
    var duringVerification: (() -> Void)?

    override func capture() throws {
        captures += 1
        let app = NSRunningApplication.current
        target = ManagedWindow(element: AXUIElementCreateApplication(app.processIdentifier), app: app)
    }

    override func screen() -> NSScreen? { NSScreen.screens.first }
    override func frame() -> CGRect? { placedFrame }

    override func apply(_ frame: CGRect, onSubmitted: () -> Void) async throws -> CGRect {
        placedFrame = frame
        onSubmitted()
        duringVerification?()
        try Task.checkCancellation()
        return frame
    }
}

@MainActor
final class PanelTests: XCTestCase {
    private func controller(driver: WindowDriver = UnavailableWindowDriver()) throws -> AppController {
        let application = NSApplication.shared
        configureBackgroundApplication(application)
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Panel checks require a macOS display session.") }
        let controller = AppController(driver: driver)
        controller.config.animations = false
        controller.config.rows = 9; controller.config.columns = 9; controller.config.resetGrid = true
        return controller
    }

    func testActivationShowsGridWhenWindowAccessFails() throws {
        let app = try controller(); defer { app.dismiss() }
        app.toggle()
        XCTAssertNil(app.settingsWindow)
        XCTAssertEqual(app.panels.count,NSScreen.screens.count)
        XCTAssertEqual(app.grids.count,app.panels.count)
        XCTAssertTrue(app.panels.allSatisfy(\.isVisible))
        XCTAssertTrue(app.grids.allSatisfy { $0.rows == 9 && $0.columns == 9 })
        XCTAssertTrue(app.panelStatusLabels.allSatisfy { !$0.isHidden && $0.stringValue == "No accessible test window." })
        XCTAssertEqual(NSApp.activationPolicy(),.accessory)
    }

    func testSecondActivationDismissesGrid() throws {
        let app = try controller(); defer { app.dismiss() }
        app.toggle(); app.toggle()
        XCTAssertTrue(app.panels.isEmpty); XCTAssertTrue(app.grids.isEmpty)
        XCTAssertTrue(app.panelStatusLabels.isEmpty); XCTAssertNil(app.settingsWindow)
    }

    func testEscapeDismissesThePanel() throws {
        let app = try controller(); defer { app.dismiss() }
        app.toggle()
        let escape = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:app.panels[0].windowNumber,context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53))
        app.panels[0].sendEvent(escape)
        XCTAssertTrue(app.panels.isEmpty)
        XCTAssertNil(app.settingsWindow)
    }

    func testPanelRoutesLocalShortcutToOriginalWindow() async throws {
        let driver = RecordingWindowDriver()
        let app = try controller(driver: driver)
        defer { app.dismiss() }
        let selection = GridSelection(rows: 9, columns: 9, startRow: 1, endRow: 16,
                                      startColumn: 1, endColumn: 16, subdivided: true)
        app.config.shortcuts = [Shortcut(name: "Centered", binding: KeyBinding(keyCode: 9), selection: selection)]
        app.toggle()
        let panel = try XCTUnwrap(app.panels.first)
        XCTAssertTrue(panel.firstResponder === panel.grid)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "v",
            charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9))
        panel.sendEvent(event)
        await Task.yield()
        let screen = try XCTUnwrap(NSScreen.screens.first)
        XCTAssertEqual(driver.placedFrame, Geometry.frame(for: selection, in: WindowDriver.visibleFrame(screen)))
        XCTAssertEqual(driver.captures, 1)
        XCTAssertTrue(app.panels.isEmpty)
    }

    func testPanelShortcutsRespectExplicitModifiersAndDismissal() async throws {
        let driver = RecordingWindowDriver()
        let app = try controller(driver: driver)
        defer { app.dismiss() }
        let plain = Shortcut(name: "V", binding: KeyBinding(keyCode: 9), selection: GridSelection())
        let shifted = Shortcut(name: "Shift V", binding: KeyBinding(keyCode: 9, modifiers: 512),
                               selection: GridSelection(endRow: 2))
        app.config.shortcuts = [plain, shifted]
        app.toggle()
        XCTAssertFalse(app.handleLocalBinding(KeyBinding(keyCode: 9, modifiers: 256)))
        XCTAssertTrue(app.handleLocalBinding(shifted.binding))
        await Task.yield()
        XCTAssertEqual(app.lastShortcut, shifted.id)
        XCTAssertFalse(app.handleLocalBinding(plain.binding))
        app.toggle()
        XCTAssertTrue(app.handleLocalBinding(KeyBinding(keyCode: 9, modifiers: 2048)))
        await Task.yield()
        XCTAssertEqual(app.lastShortcut, plain.id)
        XCTAssertTrue(app.panels.isEmpty)
    }

    func testDismissalPrecedesVerificationAndPreservesKeepOpenAndShift() async throws {
        let driver = RecordingWindowDriver()
        let app = try controller(driver: driver)
        defer { app.dismiss() }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        for keepOpen in [false, true] {
            for shift in [false, true] {
                app.config.keepOpen = keepOpen
                app.toggle()
                let panel = try XCTUnwrap(app.panels.first)
                let submitted = expectation(description: "Frame submitted")
                driver.duringVerification = { [weak app] in
                    XCTAssertEqual(panel.isVisible, keepOpen != shift)
                    XCTAssertEqual(app?.previews.count, 0)
                    submitted.fulfill()
                }
                app.showPreview(GridSelection(), on: screen)
                app.place(GridSelection(), on: screen, shift: shift)
                await fulfillment(of: [submitted], timeout: 2)
                XCTAssertEqual(app.lastAppliedFrame, driver.placedFrame)
                app.dismiss()
            }
        }
    }

    func testPlacementFailureStaysInGrid() throws {
        let app = try controller(); defer { app.dismiss() }
        app.toggle()
        app.place(GridSelection(), on: try XCTUnwrap(NSScreen.screens.first), shift: false)
        XCTAssertFalse(app.panels.isEmpty); XCTAssertNil(app.settingsWindow)
        XCTAssertTrue(app.panelStatusLabels.allSatisfy { $0.stringValue == "No accessible test window." })
    }

    func testReopeningApplicationShowsGrid() throws {
        let app = try controller(); defer { app.dismiss() }
        XCTAssertFalse(app.applicationShouldHandleReopen(NSApp,hasVisibleWindows:false))
        XCTAssertFalse(app.panels.isEmpty); XCTAssertNil(app.settingsWindow)
    }

    func testGlobalShortcutFailureShowsGrid() throws {
        let app = try controller(); defer { app.dismiss() }
        app.run(Shortcut(name:"Test",binding:KeyBinding(keyCode:14),selection:GridSelection()),global:true)
        XCTAssertFalse(app.panels.isEmpty); XCTAssertNil(app.settingsWindow)
    }

    func testExplicitSettingsRemainsOutsideDock() throws {
        let app = try controller()
        defer { app.dismiss(); app.settingsWindow?.orderOut(nil); app.settingsWindow?.contentView = nil; app.settingsWindow = nil }
        app.toggle(); app.showSettings()
        XCTAssertTrue(app.panels.isEmpty)
        XCTAssertNotNil(app.settingsWindow)
        XCTAssertEqual(NSApp.activationPolicy(),.accessory)
    }
}
