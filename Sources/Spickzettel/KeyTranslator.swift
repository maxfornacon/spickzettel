import Carbon
import Foundation

/// Turns macOS virtual key codes + Shift/Option into the characters the
/// *currently selected* keyboard layout produces (e.g. "Deutsch").
/// This is what makes `&kp LS(N8)` show up as "(" on a German Mac.
final class KeyTranslator {
    let layoutID: String
    let layoutName: String
    private let data: Data?

    struct Output {
        let text: String
        let dead: Bool
    }

    /// `sourceID` picks a specific layout (e.g. "com.apple.keylayout.US"); default is the current one.
    init(sourceID: String? = nil) {
        let src = sourceID.flatMap(Self.source(id:)) ?? Self.currentSource()
        layoutID = src.flatMap { Self.string($0, kTISPropertyInputSourceID) } ?? ""
        layoutName = src.flatMap { Self.string($0, kTISPropertyLocalizedName) } ?? "?"
        if let src, let p = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) {
            data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        } else {
            data = nil
        }
    }

    static func currentLayoutID() -> String {
        currentSource().flatMap { string($0, kTISPropertyInputSourceID) } ?? ""
    }

    private static func source(id: String) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] else { return nil }
        return list.first
    }

    private static func currentSource() -> TISInputSource? {
        if let s = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
           TISGetInputSourceProperty(s, kTISPropertyUnicodeKeyLayoutData) != nil {
            return s
        }
        return TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
    }

    private static func string(_ src: TISInputSource, _ key: CFString) -> String? {
        guard let p = TISGetInputSourceProperty(src, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
    }

    /// `command: true` asks the layout what ⌘ + key means (some layouts, e.g. "Dvorak – QWERTY ⌘",
    /// switch to another mapping while ⌘ is held).
    func translate(_ vk: UInt16, shift: Bool = false, option: Bool = false, command: Bool = false) -> Output? {
        guard let data else { return nil }
        var mods: UInt32 = 0
        if shift { mods |= UInt32(shiftKey >> 8) }
        if option { mods |= UInt32(optionKey >> 8) }
        if command { mods |= UInt32(cmdKey >> 8) }
        return data.withUnsafeBytes { raw -> Output? in
            guard let base = raw.baseAddress else { return nil }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            let kbd = UInt32(LMGetKbdType())
            var dead: UInt32 = 0
            var len = 0
            var chars = [UniChar](repeating: 0, count: 8)
            // 1st pass: does this key start a dead-key sequence (^ ` ´ ~ on German)?
            var st = UCKeyTranslate(layout, vk, UInt16(kUCKeyActionDown), mods, kbd, 0, &dead, 8, &len, &chars)
            let isDead = st == noErr && dead != 0 && len == 0
            // 2nd pass: the character printed on the key (also works for dead keys)
            dead = 0
            len = 0
            st = UCKeyTranslate(layout, vk, UInt16(kUCKeyActionDisplay), mods, kbd,
                                OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 8, &len, &chars)
            guard st == noErr, len > 0 else { return nil }
            let text = String(utf16CodeUnits: chars, count: len)
            guard !text.unicodeScalars.allSatisfy({ CharacterSet.controlCharacters.contains($0) }) else { return nil }
            return Output(text: text, dead: isDead)
        }
    }
}
