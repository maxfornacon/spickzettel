import AppKit
import Carbon
import ServiceManagement
import SwiftUI

/// Borderless floating panel that can take keyboard focus without
/// activating the app (like Spotlight), so you stay in your current app.
final class CheatPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?

    init(content: NSView) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600),
                   styleMask: [.nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)

        let fx = NSVisualEffectView()
        fx.material = .hudWindow
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 18
        fx.layer?.cornerCurve = .continuous
        fx.layer?.masksToBounds = true
        content.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            content.topAnchor.constraint(equalTo: fx.topAnchor),
            content.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
        ])
        contentView = fx
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler?(event) == true { return }
        super.sendEvent(event)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static let defaultKeyCode = UInt32(kVK_ANSI_K)
    static let defaultModifiers = UInt32(cmdKey | optionKey)

    let model = AppModel()
    private var statusItem: NSStatusItem!
    private var panel: CheatPanel!
    private var hosting: NSHostingView<CheatSheetView>!
    private var hotKey: HotKey?
    private var layerHotKeys: [HotKey] = []
    private var helpKeySignature = ""
    private var recorder: HotkeyRecorder?
    private var setup: SetupWindow?
    private var lastHide = Date.distantPast

    private var keyCode: UInt32 {
        get { UserDefaults.standard.object(forKey: "hotkeyCode") as? UInt32 ?? Self.defaultKeyCode }
        set { UserDefaults.standard.set(newValue, forKey: "hotkeyCode") }
    }

    private var modifiers: UInt32 {
        get { UserDefaults.standard.object(forKey: "hotkeyMods") as? UInt32 ?? Self.defaultModifiers }
        set { UserDefaults.standard.set(newValue, forKey: "hotkeyMods") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Spickzettel")
            button.image?.isTemplate = true
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        hosting = NSHostingView(rootView: CheatSheetView(model: model))
        panel = CheatPanel(content: hosting)
        panel.delegate = self
        panel.keyHandler = { [weak self] e in self?.handleKey(e) ?? false }

        registerHotKey()
        model.onKeymapChange = { [weak self] km in self?.registerHelpKeys(km) }
        model.start()

        if !model.isConfigured {
            // First start: ask where the keymap is (the example is shown until then).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.showSetup() }
        }
    }

    // MARK: Opening from outside (Raycast, Terminal, Finder)

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "spickzettel" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let q = items.first { $0.name == "q" }?.value
            switch url.host ?? "" {
            case "toggle":
                if panel.isVisible { hidePanel() } else { showPanel(query: q) }
            case "layer":
                showPanel(layer: q ?? url.pathComponents.dropFirst().first)
            case "reload":
                model.reload(force: true, refreshLayout: true)
            case "setup":
                showSetup(repo: items.first { $0.name == "repo" }?.value)
            default:
                showPanel(query: q)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }

    // MARK: Panel

    func showPanel(anchor: NSStatusBarButton? = nil, query: String? = nil, layer: String? = nil, layerID: Int? = nil) {
        NSApp.unhideWithoutActivation()
        model.hotkeyText = HotKey.describe(keyCode: keyCode, modifiers: modifiers)
        model.prepareForShow(query: query, layer: layer, layerID: layerID)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        panel.setContentSize(size)

        if let anchor, let w = anchor.window {
            let r = w.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            let screen = w.screen ?? NSScreen.main
            let vf = screen?.visibleFrame ?? .zero
            var x = r.midX - size.width / 2
            x = min(max(x, vf.minX + 8), vf.maxX - size.width - 8)
            panel.setFrameOrigin(NSPoint(x: x, y: r.minY - size.height - 6))
        } else {
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
            let vf = screen?.visibleFrame ?? .zero
            let y = max(vf.minY + 8, vf.maxY - size.height - vf.height * 0.1)
            panel.setFrameOrigin(NSPoint(x: vf.midX - size.width / 2, y: y))
        }
        panel.makeKeyAndOrderFront(nil)
        model.focusTick += 1
    }

    func hidePanel() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        lastHide = Date()
        // If we were activated (URL / Raycast), give focus back to the previous app.
        if NSApp.isActive, recorder == nil, setup == nil, !NSApp.windows.contains(where: { $0.isVisible && $0 !== panel && $0.level == .normal }) {
            NSApp.hide(nil)
        }
    }

    func togglePanel() {
        if panel.isVisible { hidePanel() } else { showPanel() }
    }

    /// Help key on the keyboard (e.g. Sym + F18): show exactly that layer, press again to close.
    private func toggle(layerID: Int) {
        if panel.isVisible {
            if model.layerID == layerID {
                hidePanel()
            } else {
                model.query = ""
                model.layerID = layerID
            }
        } else {
            showPanel(layerID: layerID)
        }
    }

    private func registerHelpKeys(_ km: Keymap) {
        let keys = km.helpKeys
        let signature = keys.map { "\($0.keyCode):\($0.layerID)" }.joined(separator: ",")
        guard signature != helpKeySignature else { return }
        helpKeySignature = signature
        layerHotKeys.forEach { $0.unregister() }
        layerHotKeys = keys.compactMap { hk in
            if UInt32(hk.keyCode) == keyCode, modifiers == 0 { return nil }
            return HotKey(keyCode: UInt32(hk.keyCode), modifiers: 0) { [weak self] in self?.toggle(layerID: hk.layerID) }
        }
        model.helpKeysText = keys.map {
            L("hold %@ + Help (%@)", km.layerName($0.layerID), HotKey.functionKeys[$0.keyCode] ?? "F?")
        }.joined(separator: ", ")
    }

    func windowDidResignKey(_ notification: Notification) {
        if (notification.object as? NSWindow) === panel { hidePanel() }
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch e.keyCode {
        case 53: // esc
            if model.query.isEmpty { hidePanel() } else { model.query = "" }
            return true
        case 125: model.moveSelection(1); return true
        case 126: model.moveSelection(-1); return true
        case 48: model.cycleLayer(mods.contains(.shift) ? -1 : 1); return true
        case 36, 76:
            if model.copySelected() { hidePanel() }
            return true
        case 123, 124:
            if model.query.isEmpty {
                model.cycleLayer(e.keyCode == 123 ? -1 : 1)
                return true
            }
            return false
        default:
            break
        }
        if mods.contains(.command) {
            let numbers: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8]
            if let n = numbers[e.keyCode] { model.selectLayer(at: n); return true }
            // No main menu in a menu bar app, so route the usual edit shortcuts ourselves.
            let action: Selector? = switch e.charactersIgnoringModifiers?.lowercased() ?? "" {
            case "a": #selector(NSText.selectAll(_:))
            case "c": #selector(NSText.copy(_:))
            case "v": #selector(NSText.paste(_:))
            case "x": #selector(NSText.cut(_:))
            case "z": Selector(("undo:"))
            default: nil
            }
            if let action {
                NSApp.sendAction(action, to: nil, from: panel)
                return true
            }
            if ["w", "q"].contains(e.charactersIgnoringModifiers?.lowercased() ?? "") {
                hidePanel()
                return true
            }
        }
        return false
    }

    // MARK: Status item & menu

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
            return
        }
        if panel.isVisible {
            hidePanel()
        } else if Date().timeIntervalSince(lastHide) > 0.3 {
            showPanel(anchor: sender)
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        let hotkey = HotKey.describe(keyCode: keyCode, modifiers: modifiers)
        menu.addItem(NSMenuItem(title: L("Open Spickzettel  (%@)", hotkey), action: #selector(menuOpen), keyEquivalent: ""))
        if !model.helpKeysText.isEmpty {
            let help = NSMenuItem(title: L("On your keyboard: %@", model.helpKeysText), action: nil, keyEquivalent: "")
            help.isEnabled = false
            menu.addItem(help)
        }
        menu.addItem(.separator())

        let source = NSMenuItem(title: L("Keymap: %@", model.effectiveSource.title), action: nil, keyEquivalent: "")
        source.isEnabled = false
        menu.addItem(source)
        if !model.layoutSummary.isEmpty {
            let layout = NSMenuItem(title: L("Layout: %@", model.layoutSummary), action: nil, keyEquivalent: "")
            layout.isEnabled = false
            menu.addItem(layout)
        }
        menu.addItem(NSMenuItem(title: L("Change Keymap Source …"), action: #selector(menuSetup), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: L("Reload Keymap"), action: #selector(menuReload), keyEquivalent: ""))
        let all = NSMenuItem(title: L("Show Mode Layers Too (e.g. Windows)"), action: #selector(menuAllLayers), keyEquivalent: "")
        all.state = model.showAllLayers ? .on : .off
        menu.addItem(all)
        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: L("Change Hotkey …"), action: #selector(menuHotkey), keyEquivalent: ""))
        let login = NSMenuItem(title: L("Launch at Login"), action: #selector(menuLogin), keyEquivalent: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L("Quit Spickzettel"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuOpen() { showPanel(anchor: statusItem.button) }
    @objc private func menuReload() { model.reload(force: true, refreshLayout: true) }
    @objc private func menuAllLayers() { model.showAllLayers.toggle() }
    @objc private func menuSetup() { showSetup() }

    /// `repo` pre-fills the GitHub field and looks it up (spickzettel://setup?repo=owner/name).
    func showSetup(repo: String? = nil) {
        if panel.isVisible { hidePanel() }
        if let setup {
            setup.prefill(repo)
            setup.show()
            return
        }
        setup = SetupWindow(current: model.isConfigured ? model.effectiveSource : nil, repo: repo) { [weak self] result in
            guard let self else { return }
            self.setup = nil
            if let result {
                self.model.setSource(result)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.showPanel(anchor: self.statusItem.button) }
            } else if !self.model.isConfigured {
                self.model.setSource(.example)
            }
        }
        setup?.show()
    }

    @objc private func menuHotkey() {
        hotKey?.unregister()
        hotKey = nil
        let current = HotKey.describe(keyCode: keyCode, modifiers: modifiers)
        let def = HotKey.describe(keyCode: Self.defaultKeyCode, modifiers: Self.defaultModifiers)
        recorder = HotkeyRecorder(current: current, defaultText: def) { [weak self] result in
            guard let self else { return }
            if let result {
                self.keyCode = result.keyCode
                self.modifiers = result.modifiers
            }
            self.recorder = nil
            self.registerHotKey()
        }
        recorder?.show()
    }

    @objc private func menuLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = L("Couldn't change the login item")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    private func registerHotKey() {
        hotKey?.unregister()
        hotKey = HotKey(keyCode: keyCode, modifiers: modifiers) { [weak self] in self?.togglePanel() }
        model.hotkeyText = HotKey.describe(keyCode: keyCode, modifiers: modifiers)
        if hotKey == nil {
            model.errorText = L("The hotkey %@ is already in use – change it in the menu.", model.hotkeyText)
        }
    }
}
