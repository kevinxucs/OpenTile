import AppKit
import SwiftUI
import ServiceManagement
import OpenTileCore

final class AppController: NSObject, NSApplicationDelegate, ObservableObject {
    @Published var config = Configuration()
    @Published var message = ""
    @Published var permission = WindowDriver.trusted
    let driver: WindowDriver
    let hotkeys = Hotkeys()
    var status: NSStatusItem?
    var panels: [TilePanel] = []
    var grids: [GridView] { panels.map(\.grid) }
    var panelStatusLabels: [NSTextField] { panels.map(\.statusLabel) }
    var previews: [NSPanel] = []
    var settingsWindow: NSWindow?
    var fixture: Fixture?
    var observer: NSObjectProtocol?
    var screenObserver: NSObjectProtocol?
    private var permissionRetry: Timer?
    private var placement: Task<Void, Never>?
    private var lastCaptureError: String?
    var lastShortcut: UUID?
    var lastWindow: AXUIElement?
    var lastAppliedFrame: CGRect?
    var hotkeyFailed = false
    var currentSubdivision = false
    @Published var validatingFixture = false
    var observedWindow: ManagedWindow?
    var observedFrame: CGRect?
    init(driver: WindowDriver = WindowDriver()) {
        self.driver = driver
        super.init()
    }
    var configURL: URL {
        if let root = ProcessInfo.processInfo.environment["OPENTILE_CONFIG_DIR"] { return URL(fileURLWithPath:root).appendingPathComponent("config.json") }
        return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("OpenTile/config.json")
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        configureBackgroundApplication(NSApp)
        installMenus(self)
        if Bundle.main.bundleIdentifier == "org.opentile.fixture" || CommandLine.arguments.contains("--fixture") {
            fixture = Fixture(); fixture?.show(); return
        }
        if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier { driver.lastExternal = app }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main) { [weak self] notification in
            guard let self, let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            if app.bundleIdentifier == "com.apple.systempreferences", self.permissionRetry != nil { return }
            self.driver.lastExternal = app
            if !self.panels.isEmpty {
                if self.config.keepOpen || self.permissionRetry != nil {
                    self.placement?.cancel()
                    self.refreshTarget()
                    if self.permission {
                        self.permissionRetry?.invalidate()
                        self.permissionRetry = nil
                    }
                } else {
                    self.dismiss(restoreFocus: false)
                }
            }
        }
        screenObserver = NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main) { [weak self] _ in self?.dismiss() }
        load(); currentRows = config.rows; currentColumns = config.columns
        if !config.resetGrid {
            let rows = UserDefaults.standard.integer(forKey:"sessionRows"), columns = UserDefaults.standard.integer(forKey:"sessionColumns")
            if (1...10).contains(rows) { currentRows = rows }; if (1...10).contains(columns) { currentColumns = columns }
            currentSubdivision = UserDefaults.standard.bool(forKey:"sessionSubdivision")
        }
        refreshStatus(); registerHotkeys()
        if CommandLine.arguments.contains("--settings") { showSettings() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let fixture { fixture.show() } else { toggle() }; return false
    }
    func applicationWillTerminate(_ notification: Notification) {
        hotkeys.clear()
    }
    func load() {
        guard FileManager.default.fileExists(atPath:configURL.path) else { return }
        do { config = try JSONDecoder().decode(Configuration.self,from:Data(contentsOf:configURL)).validated() }
        catch { message = "Configuration was not loaded: \(error.localizedDescription). The original file is preserved." }
    }
    @discardableResult func save(_ proposed: Configuration) -> Bool {
        do {
            let valid = try proposed.validated()
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
            try FileManager.default.createDirectory(at:configURL.deletingLastPathComponent(),withIntermediateDirectories:true)
            if FileManager.default.fileExists(atPath:configURL.path) {
                let old = try Data(contentsOf:configURL)
                try old.write(to:configURL.deletingLastPathComponent().appendingPathComponent("config.backup.json"),options:.atomic)
            }
            try encoder.encode(valid).write(to:configURL,options:.atomic)
            config = valid; dismiss(); refreshStatus(); registerHotkeys()
            if message.isEmpty { message = "Settings saved." }; refreshStatus(); return true
        } catch { message = error.localizedDescription; return false }
    }
    func refreshStatus() {
        if config.showMenuIcon || !config.activationEnabled || hotkeyFailed {
            if status == nil { status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength) }
            status?.button?.image = NSImage(systemSymbolName:"rectangle.split.3x3",accessibilityDescription:"OpenTile")
            let menu = NSMenu()
            menu.addItem(withTitle:"Show OpenTile",action:#selector(toggle),keyEquivalent:"").target = self
            menu.addItem(withTitle:"Settings…",action:#selector(showSettings),keyEquivalent:",").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle:"Quit OpenTile",action:#selector(quit),keyEquivalent:"q").target = self
            status?.menu = menu
        } else if let status { NSStatusBar.system.removeStatusItem(status); self.status = nil }
    }
    func registerHotkeys() {
        hotkeys.clear(); hotkeyFailed = false; var failures: [String] = []
        if config.activationEnabled && !hotkeys.register(config.activation,action:{ [weak self] in self?.toggle() }) { failures.append(keyLabel(config.activation)) }
        for shortcut in config.shortcuts where shortcut.enabled && shortcut.global {
            if !hotkeys.register(shortcut.binding,action:{ [weak self] in self?.run(shortcut,global:true) }) { failures.append(keyLabel(shortcut.binding)) }
        }
        if !failures.isEmpty { hotkeyFailed = true; message = "Global shortcuts unavailable: \(failures.joined(separator:", ")). Quit the conflicting app (including Divvy), then click Save to retry."; refreshStatus() }
    }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func showSettings() {
        configureBackgroundApplication(NSApp)
        dismiss(restoreFocus: false)
        permission = !driver.needsPermission
        if settingsWindow == nil {
            let w = NSWindow(contentRect:CGRect(x:0,y:0,width:436,height:416),styleMask:[.titled,.closable,.fullSizeContentView],backing:.buffered,defer:false)
            w.title = "OpenTile Settings"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView:SettingsView(app:self)); w.center(); settingsWindow = w
        }
        settingsWindow?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
    }
    func returnToGrid() {
        toggle()
    }
    @objc func toggle() {
        if !panels.isEmpty { dismiss(); return }
        presentTilePanels()
    }
    func presentTilePanels(captureTarget: Bool = true) {
        configureBackgroundApplication(NSApp)
        if captureTarget {
            placement?.cancel()
            refreshTarget()
        }
        if config.resetGrid { currentRows = config.rows; currentColumns = config.columns; currentSubdivision = false }
        settingsWindow?.orderOut(nil)
        for screen in NSScreen.screens {
            let panel = TilePanel(screen: screen, controller: self)
            let grid = panel.grid
            grid.rows = currentRows
            grid.columns = currentColumns
            grid.subdivided = currentSubdivision
            grid.onPreview = { [weak self] selection in
                self?.showPreview(selection, on: screen)
            }
            grid.onSelect = { [weak self] selection, shift in
                self?.lastShortcut = nil
                self?.place(selection, on: screen, shift: shift)
            }
            panel.onKey = { [weak self] event in self?.handle(event) ?? false }
            panel.onFlags = { [weak self] event in
                let option = event.modifierFlags.contains(.option)
                if option && !(self?.optionDown ?? false) { self?.grids.forEach { $0.cancel(); $0.subdivided.toggle() }; self?.currentSubdivision = self?.grids.first?.subdivided ?? false }
                self?.optionDown = option
            }
            panels.append(panel)
            panel.alphaValue = config.animations ? 0 : 1; panel.orderFrontRegardless()
            if config.animations { NSAnimationContext.runAnimationGroup { context in context.duration = 0.12; panel.animator().alphaValue = 1 } }
        }
        updatePanelStatus(lastCaptureError)
        registerPanelShortcuts()
        // Capture the external window before activating our accessory app.
        // A nonactivating panel can be visible without owning keyboard focus.
        if let panel = panels.first {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(panel.grid)
        }
        optionDown = false
    }
    // A floating grid can be visible while the previous app still owns the
    // keyboard. Reserve only configured keys, and only for the grid lifetime.
    private func registerPanelShortcuts() {
        hotkeys.clearPanel()
        let enabled = config.shortcuts.filter { $0.enabled && !$0.global }
        for shortcut in enabled {
            let key = shortcut.binding
            _ = hotkeys.register(key, panelOnly: true) { [weak self] in self?.handleLocalBinding(key) }
        }
        var reserved = Set(config.shortcuts.filter(\.enabled).map(\.binding))
        if config.activationEnabled { reserved.insert(config.activation) }
        for shortcut in enabled where shortcut.binding.modifiers == 0 {
            var modifiers: Set<UInt32> = [512]
            if config.activationEnabled && config.activation.modifiers == 2048 {
                modifiers.formUnion([2048, 2048 | 512])
            }
            for flags in modifiers {
                let alias = KeyBinding(keyCode: shortcut.binding.keyCode, modifiers: flags)
                guard !reserved.contains(alias) else { continue }
                _ = hotkeys.register(alias, panelOnly: true) { [weak self] in self?.handleLocalBinding(alias) }
            }
        }
    }

    func refreshTarget() {
        if message == lastCaptureError { message = "" }
        lastCaptureError = nil
        do { try driver.capture() }
        catch {
            lastCaptureError = error.localizedDescription
            message = error.localizedDescription
        }
        updatePanelStatus(lastCaptureError)
    }

    func updatePanelStatus(_ issue: String?) {
        permission = (driver.target != nil && issue == nil) || !driver.needsPermission
        for panel in panels {
            panel.update(target: driver.target?.app, issue: issue, trusted: permission)
        }
    }
    @objc func requestWindowControl() {
        permissionRetry?.invalidate()
        permissionRetry = nil
        let requestedApp = driver.requestPermission()
        if let requestedApp { retryAccess(to: requestedApp) }
        let workspace = NSWorkspace.shared
        let privacy = "x-apple.systempreferences:com.apple.preference.security"
        let permissionPage = URL(string: privacy + "?Privacy_Accessibility")!
        if !workspace.open(permissionPage), !workspace.open(URL(string: privacy)!) {
            permissionRetry?.invalidate()
            permissionRetry = nil
            message = "Open System Settings manually and go to \(WindowDriver.permissionPath)."
            updatePanelStatus(message)
            return
        }
    }

    private func retryAccess(to requestedApp: NSRunningApplication) {
        var attempts = 0
        permissionRetry = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            attempts += 1
            let front = NSWorkspace.shared.frontmostApplication
            guard front == requestedApp || front?.processIdentifier == ProcessInfo.processInfo.processIdentifier else {
                if attempts >= 30 {
                    timer.invalidate()
                    self.permissionRetry = nil
                }
                return
            }
            self.refreshTarget()
            if self.permission || attempts >= 30 {
                timer.invalidate()
                self.permissionRetry = nil
            }
        }
    }
    func reportPlacementError(_ error: Error) {
        message = error.localizedDescription
        lastCaptureError = message
        if panels.isEmpty { presentTilePanels(captureTarget:false) }
        updatePanelStatus(message)
    }
    var currentRows = 6, currentColumns = 6
    var optionDown = false
    @objc func dismiss() { dismiss(restoreFocus: true) }

    private func dismiss(restoreFocus: Bool) {
        placement?.cancel()
        placement = nil
        hidePanels(restoreFocus: restoreFocus)
    }

    private func hidePanels(restoreFocus: Bool) {
        hotkeys.clearPanel()
        permissionRetry?.invalidate()
        permissionRetry = nil
        if !panels.isEmpty {
            UserDefaults.standard.set(currentRows,forKey:"sessionRows"); UserDefaults.standard.set(currentColumns,forKey:"sessionColumns"); UserDefaults.standard.set(currentSubdivision,forKey:"sessionSubdivision")
        }
        let shouldRestore = restoreFocus && !panels.isEmpty && NSApp.isActive
        panels.forEach { $0.orderOut(nil) }
        panels = []
        if shouldRestore, let app = driver.target?.app ?? driver.lastExternal,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            app.activate()
        }
        previews.forEach { $0.orderOut(nil) }; previews = [] }
    func showPreview(_ selection: GridSelection?, on screen: NSScreen) {
        previews.forEach { $0.orderOut(nil) }; previews = []
        guard config.preview, let selection, let frame = Geometry.frame(for:selection,in:WindowDriver.visibleFrame(screen),margins:config.margins) else { return }
        let panel = NSPanel(contentRect:WindowDriver.cocoaFrame(frame),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.backgroundColor = .controlAccentColor.withAlphaComponent(0.22); panel.isOpaque = false
        panel.ignoresMouseEvents = true; panel.level = NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue-1)
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]; panel.orderFrontRegardless(); previews = [panel]
    }
    @discardableResult func handle(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            if grids.contains(where: { $0.anchor != nil }) { grids.forEach { $0.cancel() } } else { dismiss() }; return true
        }
        if event.modifierFlags.contains(.command), [24,27,69,78].contains(Int(event.keyCode)) {
            let change = [24,69].contains(Int(event.keyCode)) ? 1 : -1
            if event.modifierFlags.contains(.shift) { currentColumns = max(1,min(10,currentColumns+change)) }
            else { currentRows = max(1,min(10,currentRows+change)) }
            grids.forEach { $0.cancel(); $0.rows = currentRows; $0.columns = currentColumns }; return true
        }
        return handleLocalBinding(binding(for: event))
    }

    @discardableResult
    func handleLocalBinding(_ key: KeyBinding) -> Bool {
        guard !panels.isEmpty else { return false }
        let local = config.shortcuts.filter { $0.enabled && !$0.global }
        if let shortcut = local.first(where: { $0.binding == key }) {
            run(shortcut, global: false)
            return true
        }
        // Respect explicitly assigned combinations before accepting Shift
        // or a modifier still held from the activation shortcut.
        let activation: UInt32 = config.activationEnabled && config.activation.modifiers == 2048 ? 2048 : 0
        let extras = activation | 512
        guard key.modifiers & ~extras == 0,
              !config.activationEnabled || config.activation != key,
              !config.shortcuts.contains(where: { $0.enabled && $0.binding == key }),
              let shortcut = local.first(where: {
                  $0.binding.keyCode == key.keyCode && $0.binding.modifiers == 0
              }) else { return false }
        run(shortcut, global: false)
        return true
    }
    func run(_ shortcut: Shortcut,global:Bool,shift:Bool = false) {
        do {
            placement?.cancel()
            if global || driver.target == nil { try driver.capture() }
            guard var screen = driver.screen() else { throw ConfigError.invalid("No display available.") }
            let sameWindow = lastWindow.map { old in driver.target.map { CFEqual(old,$0.element) } ?? false } ?? false
            let sameFrame = driver.frame().flatMap { current in lastAppliedFrame.map { abs(current.minX-$0.minX)<1 && abs(current.minY-$0.minY)<1 && abs(current.width-$0.width)<1 && abs(current.height-$0.height)<1 } } ?? false
            if config.cycleScreens && (global || config.keepOpen), lastShortcut == shortcut.id, sameWindow, sameFrame,
               let i = NSScreen.screens.firstIndex(of:screen), NSScreen.screens.count > 1 { screen = NSScreen.screens[(i+1)%NSScreen.screens.count] }
            place(shortcut.selection, on: screen, shift: shift, shortcutID: shortcut.id)
        } catch { reportPlacementError(error) }
    }
    func place(_ selection: GridSelection, on screen: NSScreen, shift: Bool, shortcutID: UUID? = nil) {
        placement?.cancel()
        do {
            if driver.target == nil { try driver.capture() }
            guard let frame = Geometry.frame(for: selection, in: WindowDriver.visibleFrame(screen),
                                             margins: config.margins) else {
                throw ConfigError.invalid("Margins leave no room for this selection.")
            }
            placement = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled else { return }
                do {
                    let actual = try await driver.apply(frame) {
                        if self.config.keepOpen == shift {
                            self.hidePanels(restoreFocus: true)
                        } else {
                            self.grids.forEach { $0.cancel() }
                        }
                    }
                    guard !Task.isCancelled else { return }
                    placement = nil
                    lastShortcut = shortcutID
                    lastWindow = driver.target?.element
                    lastAppliedFrame = actual
                    let matches = actual == frame || terminalAdjustedSize(actual, requested: frame)
                    message = matches ? "" : "The application constrained this window’s size or position."
                    if !panels.isEmpty {
                        updatePanelStatus(matches ? nil : message)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    placement = nil
                    if panels.isEmpty {
                        message = error.localizedDescription
                    } else {
                        reportPlacementError(error)
                    }
                }
            }
        } catch { reportPlacementError(error) }
    }
    private func terminalAdjustedSize(_ actual: CGRect, requested: CGRect) -> Bool {
        guard driver.target?.app.bundleIdentifier == "com.googlecode.iterm2" else { return false }
        return abs(actual.minX - requested.minX) <= 1 && abs(actual.minY - requested.minY) <= 1
            && abs(actual.width - requested.width) <= 16 && abs(actual.height - requested.height) <= 32
    }

    func importDivvy() {
        do {
            let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/com.mizage.Divvy.plist")
            let imported = try DivvyImport.configuration(preferences:Data(contentsOf:path))
            message = "Imported \(imported.shortcuts.count) Divvy shortcuts. Divvy preferences were not modified."
            _ = save(imported); currentRows = imported.rows; currentColumns = imported.columns
        } catch { message = "Import failed: \(error.localizedDescription)" }
    }
    func exportConfiguration() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "OpenTile.json"; panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]; try encoder.encode(config).write(to:url,options:.atomic); message = "Configuration exported." }
        catch { message = error.localizedDescription }
    }
    func importConfiguration() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json,.propertyList]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf:url)
            let imported: Configuration
            if url.pathExtension == "json" { imported = try JSONDecoder().decode(Configuration.self,from:data).validated() }
            else { imported = try DivvyImport.configuration(preferences:data) }
            message = "Imported configuration."; _ = save(imported)
        } catch { message = error.localizedDescription }
    }
}
