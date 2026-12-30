import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers
import OpenTileCore

struct SettingsView: View {
    @ObservedObject var app: AppController
    @State private var draft: Configuration
    @State private var editor: Shortcut?
    @State private var importURL = ""
    @State private var login = SMAppService.mainApp.status == .enabled
    init(app: AppController) { self.app = app; _draft = State(initialValue:app.config) }
    private enum Page: String, CaseIterable {
        case general = "General", appearance = "Appearance", shortcuts = "Shortcuts"
        case migration = "Import & Export", diagnostics = "Diagnostics"
    }
    @State private var page = Page.general
    @State private var selected: UUID?
    @State private var showHelp = false
    @State private var showAbout = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Spacer(minLength: 50)
                Picker("Settings", selection: $page) {
                    ForEach(Page.allCases.prefix(3), id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 270)
                Spacer()
                Button {
                    app.returnToGrid()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.borderless)
                .help("Return to grid")
                .accessibilityLabel("Return to grid")
            }
            Group {
                switch page {
                case .general: general
                case .appearance: appearance
                case .shortcuts: shortcuts
                case .migration: migration
                case .diagnostics: diagnostics
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            if !app.message.isEmpty {
                Text(app.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
            }
            HStack {
                Menu("More") {
                    Button("Import & Export") { page = .migration }
                    Button("Diagnostics") { page = .diagnostics }
                    Divider()
                    Button("About OpenTile") { showAbout = true }
                    Button("Help") { showHelp = true }
                    Divider()
                    Button("Quit OpenTile") { app.quit() }
                }
                .fixedSize()
                Spacer()
                if !app.permission {
                    Button("Enable window control…") { app.requestWindowControl() }
                }
                Button("Save") {
                    app.message = ""
                    if app.save(draft) { draft = app.config }
                }
                .keyboardShortcut("s", modifiers: .command)
                .tint(.blue)
            }
        }
        .padding(16)
        .frame(width: 436, height: 416)
        .onChange(of: app.config) { value in
            draft = value
            selected = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
            if event.object as? NSWindow === app.settingsWindow { app.permission = !app.driver.needsPermission }
        }
        .alert("OpenTile", isPresented: $showAbout) {
            Button("OK") {}
        } message: {
            Text("Version 0.1.0 · MIT license")
        }
        .alert("Grid controls", isPresented: $showHelp) {
            Button("OK") {}
        } message: {
            Text("Drag across cells to place a window. Hold Shift to reverse dismissal. Press Option to subdivide. Use ⌘± for rows and ⇧⌘± for columns. Escape closes the grid.")
        }
        .sheet(item: $editor) { shortcut in
            ShortcutEditor(shortcut: shortcut) { edited in
                if let index = draft.shortcuts.firstIndex(where: { $0.id == edited.id }) {
                    draft.shortcuts[index] = edited
                } else {
                    draft.shortcuts.append(edited)
                }
                selected = edited.id
                editor = nil
            } cancel: { editor = nil }
        }
    }

    var general: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Start OpenTile at login", isOn: $login).onChange(of: login) { enabled in
                do {
                    if enabled { try SMAppService.mainApp.register() }
                    else { try SMAppService.mainApp.unregister() }
                } catch {
                    app.message = error.localizedDescription
                    login = SMAppService.mainApp.status == .enabled
                }
            }
            Toggle("Show OpenTile in the menu bar", isOn: $draft.showMenuIcon)
            Toggle("Keep panel open until dismissed", isOn: $draft.keepOpen)
            Toggle("Cycle screens when repeating a shortcut", isOn: $draft.cycleScreens)
            Spacer(minLength: 4)
            Divider()
            Toggle("Use global shortcut to display panel", isOn: $draft.activationEnabled)
            KeyRecorder(value: $draft.activation)
                .frame(width: 200, height: 30)
                .frame(maxWidth: .infinity)
                .disabled(!draft.activationEnabled)
        }
        .toggleStyle(.checkbox)
        .padding(20)
    }

    var appearance: some View {
        VStack(spacing: 12) {
            HStack {
                Toggle("Enable animations", isOn: $draft.animations)
                Spacer()
                Toggle("Show resize preview", isOn: $draft.preview)
            }
            GroupBox {
                VStack(spacing: 7) {
                    HStack {
                        Text("Margins").fontWeight(.semibold)
                        Spacer()
                        Toggle("Enable margins", isOn: $draft.margins.enabled)
                    }
                    Grid(alignment: .trailing, horizontalSpacing: 9, verticalSpacing: 6) {
                        GridRow {
                            Text("Window")
                            margin("Width", value: $draft.margins.horizontal)
                            margin("Height", value: $draft.margins.vertical)
                        }
                        GridRow {
                            Text("Edges")
                            margin("Left", value: $draft.margins.left)
                            margin("Right", value: $draft.margins.right)
                        }
                        GridRow {
                            Color.clear.frame(width: 1, height: 1)
                            margin("Top", value: $draft.margins.top)
                            margin("Bottom", value: $draft.margins.bottom)
                        }
                    }
                    .disabled(!draft.margins.enabled)
                }
            }
            GroupBox {
                VStack(spacing: 8) {
                    HStack {
                        Text("Grid").fontWeight(.semibold)
                        Spacer()
                        Toggle("Reset on activation", isOn: $draft.resetGrid)
                    }
                    HStack {
                        Stepper("Rows  \(draft.rows)", value: $draft.rows, in: 1...10)
                        Spacer()
                        Stepper("Columns  \(draft.columns)", value: $draft.columns, in: 1...10)
                    }
                }
            }
        }
        .toggleStyle(.checkbox)
        .padding(12)
    }

    func margin(_ name: String, value: Binding<Double>) -> some View {
        HStack(spacing: 4) {
            Text(name)
            TextField(name, value: value, format: .number).frame(width: 42)
            Stepper(name, value: value, in: 0...300, step: 1).labelsHidden()
        }
    }

    private func deleteSelected() {
        draft.shortcuts.removeAll { $0.id == selected }
        selected = nil
    }

    var shortcuts: some View {
        VStack(spacing: 8) {
            List(selection: $selected) {
                ForEach(draft.shortcuts) { shortcut in
                    HStack(spacing: 10) {
                        ShortcutPreview(selection: shortcut.selection)
                            .frame(width: 40, height: 28)
                        Text(shortcut.name.isEmpty ? "Untitled" : shortcut.name)
                            .lineLimit(1)
                        Spacer()
                        if shortcut.global { Image(systemName: "globe").help("Global shortcut") }
                        Text(keyLabel(shortcut.binding)).monospaced()
                        Button("Edit") { editor = shortcut }
                    }
                    .opacity(shortcut.enabled ? 1 : 0.55)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { editor = shortcut }
                    .onTapGesture { selected = shortcut.id }
                    .tag(shortcut.id)
                }
            }
            .listStyle(.plain)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            HStack {
                Button("New") {
                    let grid = GridSelection(rows: draft.rows, columns: draft.columns,
                                             endRow: draft.rows - 1, endColumn: draft.columns - 1)
                    editor = Shortcut(name: "", binding: KeyBinding(keyCode: 0), selection: grid)
                }
                .keyboardShortcut("n", modifiers: .command)
                Spacer()
                Button("Delete", action: deleteSelected)
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(selected == nil)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    var diagnostics: some View {
        Form {
            Text("Diagnostics").font(.headline)
            Text("Open OpenTileFixture.app from the build folder. This empty test window records its frame locally. The acceptance check applies each saved placement through OpenTile’s real window driver, verifies it, and restores the original frame.").font(.callout).foregroundStyle(.secondary)
            Button("Validate placements on test fixture") { app.validateFixture() }
                .disabled(app.validatingFixture)
            Text("Compare another window")
            Text("Inspect saves the focused window’s current frame. After a Divvy placement, inspect again to measure the result. Restore returns the first inspected window to its original frame. Reports contain coordinates only.").font(.callout).foregroundStyle(.secondary)
            HStack { Button("Inspect active window") { app.inspectActiveWindow() }; Button("Restore inspected window") { app.restoreObservedWindow() } }
        }.formStyle(.grouped)
    }

    var migration: some View {
        Form {
            Text("Import & Export").font(.headline)
            Text("Import replaces saved settings. Export first to keep a backup.")
            Button("Import local Divvy preferences") { app.importDivvy() }
            HStack { Button("Import file…") { app.importConfiguration() }; Button("Export OpenTile JSON…") { app.exportConfiguration() } }
            TextField("Paste divvy://import/… URL",text:$importURL)
            Button("Import Divvy shortcut URL") {
                do { var c = app.config; c.shortcuts = try DivvyImport.importURL(importURL); app.message = "Imported \(c.shortcuts.count) shortcuts."; _ = app.save(c) }
                catch { app.message = error.localizedDescription }
            }
            Text("Configuration: \(app.configURL.path)").font(.caption).textSelection(.enabled)

        }.formStyle(.grouped)
    }
}

private struct ShortcutPreview: View {
    let selection: GridSelection

    var body: some View {
        GeometryReader { proxy in
            let cellWidth = proxy.size.width / CGFloat(selection.effectiveColumns)
            let cellHeight = proxy.size.height / CGFloat(selection.effectiveRows)
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.secondary.opacity(0.22))
                .overlay(alignment: .topLeading) {
                    Rectangle()
                        .fill(Color.blue)
                        .frame(width: cellWidth * CGFloat(selection.endColumn - selection.startColumn + 1),
                               height: cellHeight * CGFloat(selection.endRow - selection.startRow + 1))
                        .offset(x: cellWidth * CGFloat(selection.startColumn),
                                y: cellHeight * CGFloat(selection.startRow))
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }
}

struct ShortcutEditor: View {
    @State var shortcut: Shortcut
    let accept: (Shortcut)->Void
    let cancel: ()->Void
    var body: some View {
        VStack(spacing: 12) {
            HStack { TextField("Name",text:$shortcut.name); KeyRecorder(value:$shortcut.binding).frame(width:200,height:30) }
            HStack {
                Stepper("Rows: \(shortcut.selection.rows)",value:$shortcut.selection.rows,in:1...10)
                Stepper("Columns: \(shortcut.selection.columns)",value:$shortcut.selection.columns,in:1...10)
                Toggle("Subdivide",isOn:$shortcut.selection.subdivided)
            }
            EditorGrid(selection:$shortcut.selection).frame(height: 200)
            Text("Drag across the cells to choose a placement.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack { Toggle("Enabled",isOn:$shortcut.enabled); Toggle("Global shortcut",isOn:$shortcut.global) }
            if shortcut.global && shortcut.binding.modifiers == 0 { Text("Global shortcuts require a modifier.").foregroundStyle(.red) }
            if !shortcut.selection.isValid { Text("Select cells within the new grid dimensions.").foregroundStyle(.red) }
            HStack { Button("Cancel",action:cancel).keyboardShortcut(.cancelAction); Spacer(); Button("Accept") { accept(shortcut) }.disabled(!shortcut.selection.isValid || (shortcut.global && shortcut.binding.modifiers == 0)) }
        }.toggleStyle(.checkbox).padding(20).frame(width: 420)
    }
}

struct EditorGrid: NSViewRepresentable {
    @Binding var selection: GridSelection
    func makeNSView(context: Context) -> GridView {
        let view = GridView()
        view.isPanelGrid = true
        return view
    }
    func updateNSView(_ view: GridView, context: Context) {
        view.rows = selection.rows
        view.columns = selection.columns
        view.subdivided = selection.subdivided
        view.selection = selection
        view.onSelect = { value, _ in selection = value }
    }
}

struct KeyRecorder: NSViewRepresentable {
    @Binding var value: KeyBinding
    func makeNSView(context:Context)->RecorderButton { let button = RecorderButton(); button.target = button; button.action = #selector(RecorderButton.record); return button }
    func updateNSView(_ button:RecorderButton,context:Context) { if !button.recording { button.title = keyLabel(value) }; button.originalTitle = keyLabel(value); button.changed = { value = $0 } }
}
final class RecorderButton: NSButton {
    var recording = false
    var originalTitle = ""
    var changed: ((KeyBinding)->Void)?
    override var acceptsFirstResponder: Bool { true }
    @objc func record() { recording = true; title = "Press shortcut… (Esc cancels)"; window?.makeFirstResponder(self) }
    override func keyDown(with event:NSEvent) {
        guard recording else { super.keyDown(with:event); return }
        recording = false
        if event.keyCode != 53 { let key = binding(for:event); changed?(key); title = keyLabel(key) }
        else { title = originalTitle }
        window?.makeFirstResponder(nil)
    }
    override func resignFirstResponder() -> Bool {
        if recording { recording = false; title = originalTitle }
        return super.resignFirstResponder()
    }
    override func performKeyEquivalent(with event:NSEvent)->Bool { if recording { keyDown(with:event); return true }; return super.performKeyEquivalent(with:event) }
}
