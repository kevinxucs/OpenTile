import AppKit
import OpenTileCore

extension AppController {
    /// Live acceptance run against the dedicated empty fixture only. Uses the production AX driver.
    func validateFixture() {
        guard !validatingFixture else { return }
        validatingFixture = true
        Task { @MainActor in
            defer { validatingFixture = false }
            await validateFixtureFrames()
        }
    }

    @MainActor
    private func validateFixtureFrames() async {
        guard let fixtureApp = NSRunningApplication.runningApplications(withBundleIdentifier:"org.opentile.fixture").first else {
            message = "Open build/OpenTileFixture.app before running live validation."; return
        }
        let driver = WindowDriver()
        let application = AXUIElementCreateApplication(fixtureApp.processIdentifier)
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value)
        do { try driver.checkAccess(result, to: fixtureApp) }
        catch {
            permission = false
            message = error.localizedDescription
            return
        }
        guard result == .success,
              let windows = value as? [AXUIElement], let window = windows.first(where: { element in
                  var title: CFTypeRef?; AXUIElementCopyAttributeValue(element,kAXTitleAttribute as CFString,&title)
                  return title as? String == "OpenTile Validation Window"
              }) else { message = "Could not read the fixture window. Check access in \(WindowDriver.permissionPath)."; return }
        driver.target = ManagedWindow(element:window,app:fixtureApp)
        guard let originalFrame = driver.frame(), let screen = driver.screen() else { message = "Could not read fixture frame."; return }

        var results: [[String:Any]] = []
        let shortcuts = config.shortcuts
        for (index, shortcut) in shortcuts.enumerated() {
            message = "Checking placement \(index + 1) of \(shortcuts.count)…"
            do {
                guard let expected = Geometry.frame(for:shortcut.selection,in:WindowDriver.visibleFrame(screen),margins:config.margins) else { throw ConfigError.invalid("Invalid geometry") }
                _ = try await driver.apply(expected)
                try await Task.sleep(nanoseconds: 250_000_000)
                guard let actual = driver.frame() else { throw ConfigError.invalid("Could not read the settled frame.") }
                let passed = abs(expected.minX-actual.minX)<1 && abs(expected.minY-actual.minY)<1 && abs(expected.width-actual.width)<1 && abs(expected.height-actual.height)<1
                results.append(["keyCode":shortcut.binding.keyCode,"passed":passed,"expected":[expected.minX,expected.minY,expected.width,expected.height],"actual":[actual.minX,actual.minY,actual.width,actual.height]])
            } catch { results.append(["keyCode":shortcut.binding.keyCode,"passed":false,"error":error.localizedDescription]) }
        }
        var restored = false
        do {
            let frame = try await driver.apply(originalFrame)
            restored = frame == originalFrame
        } catch {
            restored = false
        }
        let passed = results.filter { $0["passed"] as? Bool == true }.count
        let report: [String:Any] = ["date":ISO8601DateFormatter().string(from:Date()),"kind":"production AX driver acceptance; Divvy parity requires baseline comparison", "restored":restored,"passed":passed,"total":results.count,"results":results]
        do {
            let output = configURL.deletingLastPathComponent().appendingPathComponent("validation.json")
            try FileManager.default.createDirectory(at:output.deletingLastPathComponent(),withIntermediateDirectories:true)
            try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:output,options:.atomic)
            let restoration = restored ? "Original frame restored." : "Could not restore the original frame."
            message = "Live validation: \(passed)/\(results.count) placements passed. \(restoration)"
        } catch { message = "Validation completed \(passed)/\(results.count), but report failed: \(error.localizedDescription)" }
    }
}

extension AppController {
    func inspectActiveWindow() {
        do {
            try driver.capture()
            guard let frame = driver.frame(), let screen = driver.screen() else { throw ConfigError.invalid("Could not inspect the focused window.") }
            if observedWindow == nil { observedWindow = driver.target; observedFrame = frame }
            let visible = WindowDriver.visibleFrame(screen)
            message = "Window: x=\(frame.minX), y=\(frame.minY), width=\(frame.width), height=\(frame.height). Usable screen: \(visible)."
            let report: [String:Any] = ["time":Date().timeIntervalSince1970,"frame":[frame.minX,frame.minY,frame.width,frame.height],"screen":[visible.minX,visible.minY,visible.width,visible.height]]
            let output = configURL.deletingLastPathComponent().appendingPathComponent("inspection.json")
            try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys]).write(to:output,options:.atomic)
        } catch { message = error.localizedDescription }
    }
    func restoreObservedWindow() {
        guard let observedWindow, let observedFrame else { message = "Inspect a window before restoring it."; return }
        let driver = WindowDriver()
        driver.target = observedWindow
        Task { @MainActor in
            do {
                let restored = try await driver.apply(observedFrame)
                guard restored == observedFrame else { throw ConfigError.invalid("The window did not return to its original frame.") }
                message = "Restored the inspected window’s original frame."
                self.observedWindow = nil
                self.observedFrame = nil
            } catch { message = error.localizedDescription }
        }
    }
}
