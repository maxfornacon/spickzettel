import AppKit
import Carbon

/// Global hotkey via Carbon's RegisterEventHotKey: works without
/// Accessibility / Input Monitoring permissions.
@MainActor
final class HotKey {
    private var ref: EventHotKeyRef?
    private let id: UInt32

    private static var actions: [UInt32: () -> Void] = [:]
    private static var handlerInstalled = false
    private static var nextID: UInt32 = 1

    init?(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        Self.installHandler()
        id = Self.nextID
        Self.nextID += 1
        let hkID = EventHotKeyID(signature: OSType(0x5350_4B5A), id: id) // 'SPKZ'
        let status = RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, ref != nil else { return nil }
        Self.actions[id] = action
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        Self.actions[id] = nil
    }

    fileprivate static func fire(_ id: UInt32) { actions[id]?() }

    private static func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { MainActor.assumeIsolated { HotKey.fire(id) } }
            return noErr
        }, 1, &spec, nil, nil)
    }

    // MARK: Helpers

    static func carbonFlags(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17",
        79: "F18", 80: "F19", 90: "F20",
    ]

    static func describe(keyCode: UInt32, modifiers: UInt32) -> String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        let vk = UInt16(keyCode)
        if let f = functionKeys[vk] { return s + f }
        switch vk {
        case 49: return s + "Space"
        case 36: return s + "↩"
        case 48: return s + "⇥"
        case 53: return s + "esc"
        default: break
        }
        return s + (KeyTranslator().translate(vk)?.text.uppercased() ?? "#\(keyCode)")
    }
}

/// Small window that records a new hotkey.
@MainActor
final class HotkeyRecorder: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let hint = NSTextField(wrappingLabelWithString: "")
    private var monitor: Any?
    private var finished = false
    private let onDone: ((keyCode: UInt32, modifiers: UInt32)?) -> Void

    init(current: String, defaultText: String, onDone: @escaping ((keyCode: UInt32, modifiers: UInt32)?) -> Void) {
        self.onDone = onDone
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 150),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = L("Hotkey for Spickzettel")
        window.isReleasedWhenClosed = false
        window.delegate = self

        let title = NSTextField(labelWithString: L("Press the new key combination now …"))
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        hint.stringValue = L("Current: %@. Combine with ⌘, ⌥ or ⌃ – or use F13–F20 alone. esc cancels.", current)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        let reset = NSButton(title: L("Reset to %@", defaultText), target: self, action: #selector(resetDefault))
        let cancel = NSButton(title: L("Cancel"), target: self, action: #selector(cancel))
        let buttons = NSStackView(views: [reset, cancel])
        let stack = NSStackView(views: [title, hint, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            hint.widthAnchor.constraint(equalToConstant: 340),
        ])
        window.contentView = content
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            self?.handle(e)
            return nil
        }
    }

    private func handle(_ e: NSEvent) {
        if e.keyCode == 53 { finish(nil); return }
        let flags = e.modifierFlags.intersection([.command, .option, .control, .shift])
        let isFKey = HotKey.functionKeys[e.keyCode] != nil
        if flags.intersection([.command, .option, .control]).isEmpty && !isFKey {
            hint.stringValue = L("Please combine with ⌘, ⌥ or ⌃ (or use F13–F20 alone).")
            hint.textColor = .systemOrange
            return
        }
        finish((UInt32(e.keyCode), HotKey.carbonFlags(flags)))
    }

    @objc private func resetDefault() { finish((AppDelegate.defaultKeyCode, AppDelegate.defaultModifiers)) }
    @objc private func cancel() { finish(nil) }

    func windowWillClose(_ notification: Notification) {
        if !finished { finish(nil) }
    }

    private func finish(_ result: (keyCode: UInt32, modifiers: UInt32)?) {
        guard !finished else { return }
        finished = true
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window.close()
        onDone(result)
    }
}
