import Foundation

enum Mod: Int, CaseIterable, Comparable {
    case ctrl, alt, shift, gui

    static func < (a: Mod, b: Mod) -> Bool { a.rawValue < b.rawValue }

    var glyph: String { ["⌃", "⌥", "⇧", "⌘"][rawValue] }
    var name: String { ["Ctrl", "Option", "Shift", "Cmd"][rawValue] }
    var keywords: [String] {
        switch self {
        case .ctrl: ["ctrl", "control", "strg", "steuerung"]
        case .alt: ["option", "alt", "wahltaste", "opt"]
        case .shift: ["shift", "umschalt", "großschreibung"]
        case .gui: ["cmd", "command", "befehl", "befehlstaste", "gui"]
        }
    }

    static func glyphs(_ s: Set<Mod>) -> String { s.sorted().map(\.glyph).joined() }
}

enum KeyKind { case none, trans, char, named, modifier, shortcut, layer, system }

struct Key {
    var kind: KeyKind
    var label: String
    var char: String? = nil
    var dead = false
    var shiftChar: String? = nil
    var shiftDead = false
    var holdMod: Mod? = nil
    var holdLayer: Int? = nil
    var caption: String? = nil
    var names: [String] = []
    var detail: String = ""
    /// F13–F20 in the keymap: macOS key code the app listens for to open this layer.
    var helpKey: UInt16? = nil

    static let none = Key(kind: .none, label: "")
    static let trans = Key(kind: .trans, label: "")
}

struct Layer: Identifiable {
    let id: Int          // ZMK layer index
    let name: String
    let keys: [Key]      // indexed by key position
}

// MARK: - Keymap

struct Keymap {
    let layers: [Layer]
    let geometry: Geometry
    /// Name of the macOS keyboard layout the characters were translated with.
    let layoutName: String
    var hiddenLayers = 0

    var base: Layer { layers[0] }

    func layer(_ id: Int) -> Layer? { layers.first { $0.id == id } }
    func layerName(_ id: Int) -> String { layer(id)?.name ?? L("Layer %d", id) }

    /// Help keys found in the keymap: which F-key opens which layer.
    var helpKeys: [(keyCode: UInt16, layerID: Int)] {
        var out: [(UInt16, Int)] = []
        for l in layers {
            for (pos, k) in l.keys.enumerated() where geometry.slot(pos) != nil {
                if let vk = k.helpKey, !out.contains(where: { $0.0 == vk }) { out.append((vk, l.id)) }
            }
        }
        return out
    }

    func key(_ layerID: Int, _ pos: Int) -> Key? {
        guard let l = layer(layerID), pos < l.keys.count else { return nil }
        return l.keys[pos]
    }

    /// The key you hold to reach a layer (searched on the base layer first).
    func activator(for layerID: Int) -> Int? {
        for l in [base] + layers.dropFirst() where l.id != layerID {
            if let pos = l.keys.indices.first(where: { l.keys[$0].holdLayer == layerID && geometry.slot($0) != nil }) {
                return pos
            }
        }
        return nil
    }

    /// Keys on `layerID` that give you Shift, preferably on the other hand than `pos`.
    func shiftKeys(layerID: Int, oppositeTo pos: Int) -> [Int] {
        guard let l = layer(layerID) else { return [] }
        let all = l.keys.indices.filter {
            let k = l.keys[$0]
            return geometry.slot($0) != nil && (k.holdMod == .shift || (k.kind == .modifier && k.label == Mod.shift.glyph))
        }
        guard let side = geometry.slot(pos)?.side else { return all }
        let opposite = all.filter { geometry.slot($0)?.side != side }
        return opposite.isEmpty ? all : opposite
    }

    // MARK: Descriptions

    func fingerName(_ s: Slot, qualified: Bool = true) -> String {
        guard let f = s.finger else { return L("key") }
        let name = [L("pinky"), L("ring finger"), L("middle finger"), L("index finger")][f.rawValue]
        guard qualified, let note = s.fingerNote else { return name }
        return note == .outer ? L("%@ (outer)", name) : L("%@ (inner)", name)
    }

    func rowName(_ r: Int) -> String {
        switch r - geometry.homeRow {
        case 0: return L("home row")
        case -1: return L("top row")
        case 1: return L("bottom row")
        case ..<(-1): return geometry.digitRows.contains(r) ? L("number row") : L("upper row")
        default: return L("lowest row")
        }
    }

    func thumbName(_ s: Slot) -> String {
        let thumb = s.side == .left ? L("left thumb") : L("right thumb")
        guard let t = s.thumb else { return thumb }
        let which: String? = switch s.thumbCount {
        case 0, 1: nil
        case 2: t == 0 ? L("inner") : L("outer")
        case 3: [L("inner"), L("middle"), L("outer")][t]
        default: t == 0 ? L("innermost") : t == s.thumbCount - 1 ? L("outermost") : L("%@ from inside", Formatting.ordinal(t + 1))
        }
        return which.map { "\(thumb), \($0)" } ?? thumb
    }

    /// "right hand · index finger · home row"
    func whereText(_ pos: Int) -> String {
        guard let s = geometry.slot(pos) else { return "" }
        if s.row == nil { return thumbName(s) }
        let hand = s.side == .left ? L("left hand") : L("right hand")
        return "\(hand) · \(fingerName(s)) · \(rowName(s.row ?? 0))"
    }

    /// "left pinky", "right thumb, middle"
    func shortWhere(_ pos: Int) -> String {
        guard let s = geometry.slot(pos) else { return "" }
        if s.row == nil { return thumbName(s) }
        return s.side == .left ? L("left %@", fingerName(s, qualified: false)) : L("right %@", fingerName(s, qualified: false))
    }

    func baseLabel(_ pos: Int) -> String {
        guard pos < base.keys.count else { return "" }
        let k = base.keys[pos]
        return k.kind == .none || k.kind == .trans ? "" : k.label
    }

    func activatorHint(_ layerID: Int) -> String? {
        guard layerID != base.id, let a = activator(for: layerID) else { return nil }
        return L("%@ = hold %@", layerName(layerID), shortWhere(a))
    }

    /// "Hold Sym (right thumb, middle) + J"
    func steps(for loc: Location) -> String {
        var parts: [String] = []
        if loc.layer != base.id {
            let name = layerName(loc.layer)
            if let a = activator(for: loc.layer) {
                parts.append(L("Hold %@ (%@)", name, shortWhere(a)))
            } else {
                parts.append(L("Layer %@", name))
            }
        }
        if loc.shift {
            let holders = shiftKeys(layerID: loc.layer, oppositeTo: loc.pos)
            if let h = holders.first, let k = key(loc.layer, h), k.holdMod == .shift {
                parts.append(L("⇧ (hold %@)", k.label))
            } else {
                parts.append("⇧")
            }
        }
        let label = baseLabel(loc.pos).isEmpty ? L("key") : baseLabel(loc.pos)
        if loc.hold {
            parts.append(L("Hold %@", label))
        } else if parts.isEmpty {
            parts.append(L("directly on %@", base.name))
        } else {
            parts.append(label)
        }
        let s = parts.joined(separator: " + ")
        return loc.dead ? L("%@, then ␣", s) : s
    }

    /// Short form for alternatives: "Base: ⇧ + 8"
    func shortSteps(for loc: Location) -> String {
        let bl = baseLabel(loc.pos)
        var s = (loc.shift ? "⇧ + " : "") + (bl.isEmpty ? shortWhere(loc.pos) : bl)
        if loc.hold { s = L("Hold %@", s) }
        return layerName(loc.layer) + ": " + s
    }
}

// MARK: - Building a Keymap from a ZMK document

struct KeymapBuilder {
    let doc: ZMKDocument
    let tr: KeyTranslator
    private var names: [Int: String] = [:]

    init(doc: ZMKDocument, translator: KeyTranslator) {
        self.doc = doc
        tr = translator
        for l in doc.layers {
            names[l.index] = l.displayName ?? Self.prettify(l.nodeName)
        }
    }

    static func prettify(_ node: String) -> String {
        var s = node
        for suffix in ["_layer", "-layer", "_Layer"] where s.hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count))
        }
        s = s.replacingOccurrences(of: "_", with: " ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    /// `includeAll: false` keeps only Base plus the layers you reach from it by *holding* keys.
    /// Mode layers that are switched to with &to (e.g. a Windows mode) are left out.
    /// `layout` is the physical layout; without one (or if it doesn't fit) the shape is estimated.
    func build(includeAll: Bool = false, layout: PhysicalLayout? = nil) -> Keymap {
        let defined = doc.layers.filter { $0.bindings != nil }
        var layers: [Layer] = []
        for (vi, l) in defined.enumerated() {
            let keys = (l.bindings ?? []).map { resolve($0, isBase: vi == 0) }
            layers.append(Layer(id: l.index, name: names[l.index] ?? L("Layer %d", l.index), keys: keys))
        }
        let n = layers.map(\.keys.count).max() ?? 0

        // Positions without a function on any layer are left out (e.g. the four Lily58
        // keys a Silakka54 doesn't have).
        var hidden = Set<Int>()
        for pos in 0..<n where layers.allSatisfy({ pos >= $0.keys.count || [.none, .trans].contains($0.keys[pos].kind) }) {
            hidden.insert(pos)
        }

        var hiddenLayers = 0
        if !includeAll, let base = layers.first {
            var reach: Set<Int> = [base.id]
            var queue = [base.id]
            while let id = queue.popLast() {
                guard let l = layers.first(where: { $0.id == id }) else { continue }
                for k in l.keys {
                    if let h = k.holdLayer, !reach.contains(h) {
                        reach.insert(h)
                        queue.append(h)
                    }
                }
            }
            hiddenLayers = layers.count - layers.filter { reach.contains($0.id) }.count
            layers = layers.filter { reach.contains($0.id) }
        }

        let textPositions = defined.first { $0.bindings?.count == n }?.textPositions ?? []
        let physical = layout.flatMap { $0.keys.count == n ? $0 : nil }
            ?? PhysicalLayout.fromText(textPositions, count: n)
            ?? .estimate(bindingCount: n)
        var geometry = Geometry.build(physical, hidden: hidden)
        if let base = layers.first { Self.findHomeRow(&geometry, base: base) }
        return Keymap(layers: layers, geometry: geometry, layoutName: tr.layoutName, hiddenLayers: hiddenLayers)
    }

    /// The home row is the row with most home-row letters (QWERTY, Colemak, Dvorak …).
    private static func findHomeRow(_ g: inout Geometry, base: Layer) {
        let home = Set("asdfghjkl;arstdhneioaoeuidhtns")
        var best = (row: -1, count: 0)
        for r in 0..<g.rows {
            let chars = g.slots.filter { $0.row == r && $0.pos < base.keys.count }.compactMap { base.keys[$0.pos].char }
            let count = chars.filter { $0.count == 1 && home.contains(Character($0.lowercased())) }.count
            if count > best.count { best = (r, count) }
            if chars.filter({ $0.count == 1 && $0.first!.isNumber }).count >= 3 { g.digitRows.insert(r) }
        }
        g.homeRow = best.count >= 3 ? best.row : (g.rows >= 4 ? 2 : min(1, max(0, g.rows - 1)))
    }

    private func layerIndex(_ p: String?) -> Int? { p.flatMap { Int($0) } }
    private func name(_ i: Int) -> String { names[i] ?? L("Layer %d", i) }

    private func system(_ label: String, _ caption: String? = nil, _ detail: String, _ kw: [String]) -> Key {
        Key(kind: .system, label: label, caption: caption, names: [detail] + kw, detail: detail)
    }

    func resolve(_ b: [String], isBase: Bool) -> Key {
        guard let beh = b.first else { return .none }
        let p = Array(b.dropFirst())
        switch beh {
        case "&kp":
            return p.first.map { keyFor($0, isBase: isBase) } ?? .none
        case "&none":
            return .none
        case "&trans":
            return .trans
        case "&mo":
            guard let li = layerIndex(p.first) else { return .none }
            return Key(kind: .layer, label: name(li), holdLayer: li,
                       names: ["layer \(name(li))", name(li), "ebene"], detail: L("%@ layer (hold)", name(li)))
        case "&lt":
            var k = p.count > 1 ? keyFor(p[1], isBase: isBase) : .none
            k.holdLayer = layerIndex(p.first)
            if let li = k.holdLayer { k.detail += L(" · hold: %@ layer", name(li)) }
            return k
        case "&mt":
            var k = p.count > 1 ? keyFor(p[1], isBase: isBase) : .none
            k.holdMod = p.first.flatMap { Self.modKeys[$0.uppercased()] }
            if let m = k.holdMod { k.detail += L(" · hold: %@", m.name) }
            return k
        case "&tog", "&to", "&sl":
            guard let li = layerIndex(p.first) else { return .none }
            let (prefix, what) = beh == "&tog" ? ("⇄", L("toggle")) : beh == "&to" ? ("→", L("switch to")) : ("1×", L("for one key"))
            return Key(kind: .layer, label: prefix + name(li), names: ["layer \(name(li))", name(li)],
                       detail: L("%@ layer: %@", name(li), what))
        case "&sk":
            var k = p.first.map { keyFor($0, isBase: isBase) } ?? .none
            k.label = "1×" + k.label
            k.detail = L("Sticky %@", k.detail)
            return k
        case "&bt":
            switch p.first ?? "" {
            case "BT_SEL":
                let n = (Int(p.count > 1 ? p[1] : "0") ?? 0) + 1
                return system("BT\(n)", nil, L("Bluetooth profile %d", n), ["bluetooth", "bt", "profil", "profile", "verbinden", "connect"])
            case "BT_CLR":
                return system("BT✕", L("profile"), L("Clear current Bluetooth profile"), ["bluetooth", "bt", "löschen", "clear"])
            case "BT_CLR_ALL":
                return system("BT✕", L("all"), L("Clear all Bluetooth profiles"), ["bluetooth", "bt", "löschen", "clear all"])
            case "BT_NXT":
                return system("BT→", nil, L("Next Bluetooth profile"), ["bluetooth", "bt"])
            case "BT_PRV":
                return system("BT←", nil, L("Previous Bluetooth profile"), ["bluetooth", "bt"])
            case "BT_DISC":
                return system("BT⏏", nil, L("Disconnect Bluetooth profile"), ["bluetooth", "bt", "disconnect", "trennen"])
            default:
                return system("BT", nil, "Bluetooth", ["bluetooth"])
            }
        case "&out":
            switch p.first ?? "" {
            case "OUT_USB": return system("USB", nil, L("Output via USB"), ["usb", "kabel", "cable", "ausgabe", "output"])
            case "OUT_BLE": return system("BLE", nil, L("Output via Bluetooth"), ["ble", "bluetooth", "ausgabe", "output", "funk", "wireless"])
            default: return system("USB⇄BLE", nil, L("Toggle USB/Bluetooth output"), ["usb", "ble", "ausgabe", "output"])
            }
        case "&bootloader":
            return system("Boot", nil, L("Bootloader (flash firmware)"), ["bootloader", "flashen", "flash", "firmware", "boot"])
        case "&sys_reset":
            return system("Reset", nil, L("Restart keyboard"), ["reset", "neustart", "restart"])
        case "&caps_word":
            return Key(kind: .named, label: "Caps", caption: "Word",
                       names: ["Caps Word", "caps word", "großbuchstaben", "capitals", "feststell", "caps"],
                       detail: L("Caps Word: types the next word in CAPITALS"))
        case "&key_repeat":
            return Key(kind: .named, label: "Rpt", names: [L("Repeat"), "repeat", "wiederholen"], detail: L("Repeat last key"))
        case "&studio_unlock":
            return system("Studio", nil, L("Unlock ZMK Studio"), ["studio", "zmk"])
        case "&gresc":
            return Key(kind: .named, label: "esc", names: ["Escape", "esc"], detail: L("Escape / grave accent"))
        case "&kt":
            var k = p.first.map { keyFor($0, isBase: isBase) } ?? .none
            k.label = "⇄" + k.label
            return k
        default:
            return resolveCustom(beh, p, isBase: isBase)
        }
    }

    private func resolveCustom(_ beh: String, _ p: [String], isBase: Bool) -> Key {
        let label = String(beh.dropFirst())
        guard let bh = doc.behaviors[label] else {
            return Key(kind: .system, label: label, names: [label], detail: L("Behavior %@", beh))
        }
        switch bh.compatible {
        case "zmk,behavior-hold-tap":
            guard bh.bindings.count >= 2 else { break }
            let holdB = bh.bindings[0].first ?? ""
            let tapB = bh.bindings[1].first ?? ""
            var k: Key
            if p.count > 1 {
                k = tapB == "&kp" ? keyFor(p[1], isBase: isBase) : resolve([tapB, p[1]], isBase: isBase)
            } else {
                k = .none
            }
            if holdB == "&kp", let m = p.first.flatMap({ Self.modKeys[$0.uppercased()] }) {
                k.holdMod = m
                k.detail += L(" · hold: %@", m.name)
            } else if holdB == "&mo", let li = layerIndex(p.first) {
                k.holdLayer = li
                k.detail += L(" · hold: %@ layer", name(li))
            }
            return k
        case "zmk,behavior-mod-morph":
            guard bh.bindings.count >= 2 else { break }
            var k = resolve(bh.bindings[0], isBase: isBase)
            let alt = resolve(bh.bindings[1], isBase: isBase)
            if let c = alt.char { k.shiftChar = c; k.shiftDead = alt.dead }
            return k
        case "zmk,behavior-tap-dance":
            if let first = bh.bindings.first { return resolve(first, isBase: isBase) }
        default:
            break
        }
        let title = bh.displayName ?? label
        // "BT 2 + Windows" -> label "BT 2", caption "Windows"
        let parts = title.components(separatedBy: " + ")
        let caption = parts.count > 1 ? parts.dropFirst().joined(separator: " + ") : (bh.compatible.contains("macro") ? L("Macro") : nil)
        return Key(kind: .system, label: parts[0], caption: caption, names: [title, label], detail: title)
    }

    // MARK: Key codes

    func keyFor(_ raw: String, isBase: Bool) -> Key {
        var mods = Set<Mod>()
        var code = raw
        // (RA(N8)) from locale headers -> RA(N8)
        while code.hasPrefix("("), code.hasSuffix(")") { code = String(code.dropFirst().dropLast()) }
        while let m = code.wholeMatch(of: /[LR]([SACG])\((.+)\)/) {
            switch m.1 {
            case "S": mods.insert(.shift)
            case "A": mods.insert(.alt)
            case "C": mods.insert(.ctrl)
            default: mods.insert(.gui)
            }
            code = String(m.2)
            while code.hasPrefix("("), code.hasSuffix(")") { code = String(code.dropFirst().dropLast()) }
        }
        code = code.uppercased()
        // Locale headers (zmk-locale-generator) use raw HID usages
        if let m = code.wholeMatch(of: /ZMK_HID_USAGE\(HID_USAGE_KEY,HID_USAGE_KEY_KEYBOARD_(\w+)\)/) {
            code = Self.hidUsageNames[String(m.1)] ?? (m.1.count == 1 ? String(m.1)
                : m.1.first!.isNumber ? "N" + String(m.1.first!) : String(m.1))
        }

        if let m = Self.modKeys[code] {
            if mods.isEmpty {
                return Key(kind: .modifier, label: m.glyph, names: [m.name] + m.keywords, detail: m.name)
            }
            mods.insert(m)
            let g = Mod.glyphs(mods)
            return Key(kind: .modifier, label: g, names: [g], detail: mods.sorted().map(\.name).joined(separator: "+"))
        }
        if let base = Self.shiftedAliases[code] {
            mods.insert(.shift)
            code = base
        }
        if mods.isEmpty, let vk = Self.helpKeyCodes[code] {
            var k = Key(kind: .system, label: L("Help"), caption: code,
                        names: [L("Open Spickzettel"), "spickzettel", "hilfe", "help", "cheat sheet", code.lowercased()],
                        detail: L("%@: opens this cheat sheet on this layer", code))
            k.helpKey = vk
            return k
        }
        if let named = Self.named(code) {
            if mods.isEmpty {
                return Key(kind: .named, label: named.label, names: [named.name] + named.keywords, detail: named.name)
            }
            return shortcut(Mod.glyphs(mods) + named.label)
        }
        if let vk = Self.vk[code] {
            if mods.isDisjoint(with: [.gui, .ctrl]) {
                guard let out = tr.translate(vk, shift: mods.contains(.shift), option: mods.contains(.alt)) else {
                    return Key(kind: .system, label: code, names: [code.lowercased()], detail: raw)
                }
                var k = Key(kind: .char, label: Self.display(out.text), char: out.text, dead: out.dead)
                k.names = [Aliases.name(for: out.text)] + Aliases.keywords(for: out.text)
                k.detail = L("“%@” – %@", out.text, Aliases.name(for: out.text))
                if out.dead { k.detail += L(" (dead key: press Space afterwards)") }
                if isBase, mods.isEmpty, let sh = tr.translate(vk, shift: true), sh.text != out.text.uppercased() {
                    k.shiftChar = sh.text
                    k.shiftDead = sh.dead
                    k.detail += L(" · with ⇧: “%@”", sh.text)
                }
                return k
            }
            let letter = (tr.translate(vk, command: mods.contains(.gui)) ?? tr.translate(vk))?.text.uppercased() ?? code
            return shortcut(Mod.glyphs(mods) + letter)
        }
        return Key(kind: .system, label: code, names: [code.lowercased()], detail: raw)
    }

    private func shortcut(_ combo: String) -> Key {
        let words = Aliases.combo(combo)
        return Key(kind: .shortcut, label: combo, caption: words.first,
                   names: words + [combo], detail: words.first.map { "\(combo) – \($0)" } ?? combo)
    }

    static func display(_ s: String) -> String {
        let up = s.uppercased()
        if s.count == 1, up.count == 1, s.lowercased() == s, up != s { return up }
        return s
    }

    // MARK: Tables

    /// F13–F20 are unused by macOS, so the app takes them as "open the cheat sheet on this layer".
    static let helpKeyCodes: [String: UInt16] = [
        "F13": 105, "F14": 107, "F15": 113, "F16": 106, "F17": 64, "F18": 79, "F19": 80, "F20": 90,
    ]

    /// HID usage names (from ZMK's hid_usage_pages.h) -> ZMK key names
    static let hidUsageNames: [String: String] = [
        "MINUS_AND_UNDERSCORE": "MINUS", "EQUAL_AND_PLUS": "EQUAL", "LEFT_BRACKET_AND_LEFT_BRACE": "LBKT",
        "RIGHT_BRACKET_AND_RIGHT_BRACE": "RBKT", "BACKSLASH_AND_PIPE": "BSLH", "NON_US_HASH_AND_TILDE": "NON_US_HASH",
        "SEMICOLON_AND_COLON": "SEMI", "APOSTROPHE_AND_QUOTE": "SQT", "GRAVE_ACCENT_AND_TILDE": "GRAVE",
        "COMMA_AND_LESS_THAN": "COMMA", "PERIOD_AND_GREATER_THAN": "DOT", "SLASH_AND_QUESTION_MARK": "SLASH",
        "NON_US_BACKSLASH_AND_PIPE": "NON_US_BSLH", "SPACEBAR": "SPACE", "RETURN_ENTER": "RET", "ESCAPE": "ESC",
        "DELETE_BACKSPACE": "BSPC", "TAB": "TAB", "CAPS_LOCK": "CAPS", "DELETE_FORWARD": "DEL",
        "RIGHTARROW": "RIGHT", "LEFTARROW": "LEFT", "DOWNARROW": "DOWN", "UPARROW": "UP",
        "HOME": "HOME", "END": "END", "PAGEUP": "PG_UP", "PAGEDOWN": "PG_DN", "INSERT": "INS",
    ]

    static let modKeys: [String: Mod] = [
        "LCTRL": .ctrl, "LEFT_CONTROL": .ctrl, "RCTRL": .ctrl, "RIGHT_CONTROL": .ctrl,
        "LSHFT": .shift, "LSHIFT": .shift, "LEFT_SHIFT": .shift, "RSHFT": .shift, "RSHIFT": .shift, "RIGHT_SHIFT": .shift,
        "LALT": .alt, "LEFT_ALT": .alt, "RALT": .alt, "RIGHT_ALT": .alt,
        "LGUI": .gui, "LEFT_GUI": .gui, "LCMD": .gui, "LEFT_COMMAND": .gui, "LWIN": .gui, "LEFT_WIN": .gui, "LMETA": .gui,
        "LEFT_META": .gui, "RGUI": .gui, "RIGHT_GUI": .gui, "RCMD": .gui, "RIGHT_COMMAND": .gui, "RWIN": .gui,
        "RIGHT_WIN": .gui, "RMETA": .gui, "RIGHT_META": .gui,
    ]

    static let shiftedAliases: [String: String] = [
        "EXCL": "N1", "EXCLAMATION": "N1", "AT": "N2", "AT_SIGN": "N2", "HASH": "N3", "POUND": "N3",
        "DLLR": "N4", "DOLLAR": "N4", "PRCNT": "N5", "PERCENT": "N5", "CARET": "N6", "AMPS": "N7",
        "AMPERSAND": "N7", "STAR": "N8", "ASTRK": "N8", "ASTERISK": "N8", "LPAR": "N9",
        "LEFT_PARENTHESIS": "N9", "RPAR": "N0", "RIGHT_PARENTHESIS": "N0", "UNDER": "MINUS",
        "UNDERSCORE": "MINUS", "PLUS": "EQUAL", "LBRC": "LBKT", "LEFT_BRACE": "LBKT", "RBRC": "RBKT",
        "RIGHT_BRACE": "RBKT", "PIPE": "BSLH", "TILDE": "GRAVE", "DQT": "SQT", "DOUBLE_QUOTES": "SQT",
        "COLON": "SEMI", "LT": "COMMA", "LESS_THAN": "COMMA", "GT": "DOT", "GREATER_THAN": "DOT",
        "QMARK": "SLASH", "QUESTION": "SLASH", "PIPE2": "NON_US_BSLH", "TILDE2": "NON_US_HASH",
    ]

    /// ZMK key name -> macOS virtual key code (same physical key as the HID usage)
    static let vk: [String: UInt16] = {
        var d: [String: UInt16] = [:]
        let letters: [(String, UInt16)] = [
            ("A", 0x00), ("S", 0x01), ("D", 0x02), ("F", 0x03), ("H", 0x04), ("G", 0x05), ("Z", 0x06),
            ("X", 0x07), ("C", 0x08), ("V", 0x09), ("B", 0x0B), ("Q", 0x0C), ("W", 0x0D), ("E", 0x0E),
            ("R", 0x0F), ("Y", 0x10), ("T", 0x11), ("O", 0x1F), ("U", 0x20), ("I", 0x22), ("P", 0x23),
            ("L", 0x25), ("J", 0x26), ("K", 0x28), ("N", 0x2D), ("M", 0x2E),
        ]
        for (k, v) in letters { d[k] = v }
        let digits: [UInt16] = [0x1D, 0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19]
        for (n, v) in digits.enumerated() {
            d["N\(n)"] = v
            d["NUMBER_\(n)"] = v
        }
        func put(_ ks: [String], _ v: UInt16) { ks.forEach { d[$0] = v } }
        put(["MINUS"], 0x1B)
        put(["EQUAL"], 0x18)
        put(["LBKT", "LEFT_BRACKET"], 0x21)
        put(["RBKT", "RIGHT_BRACKET"], 0x1E)
        put(["BSLH", "BACKSLASH", "NON_US_HASH", "NUHS"], 0x2A)
        put(["SEMI", "SEMICOLON"], 0x29)
        put(["SQT", "APOS", "APOSTROPHE", "SINGLE_QUOTE"], 0x27)
        put(["GRAVE"], 0x32)
        put(["COMMA"], 0x2B)
        put(["DOT", "PERIOD"], 0x2F)
        put(["SLASH", "FSLH"], 0x2C)
        put(["NON_US_BSLH", "NON_US_BACKSLASH", "NUBS"], 0x0A)
        let kp: [UInt16] = [0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5B, 0x5C]
        for (n, v) in kp.enumerated() {
            d["KP_N\(n)"] = v
            d["KP_NUMBER_\(n)"] = v
        }
        put(["KP_PLUS"], 0x45)
        put(["KP_MINUS", "KP_SUBTRACT"], 0x4E)
        put(["KP_MULTIPLY", "KP_ASTERISK"], 0x43)
        put(["KP_DIVIDE", "KP_SLASH"], 0x4B)
        put(["KP_DOT"], 0x41)
        put(["KP_EQUAL"], 0x51)
        put(["KP_COMMA"], 0x5F)
        return d
    }()

    struct Named {
        let label: String
        let name: String
        let keywords: [String]
    }

    static func named(_ code: String) -> Named? {
        if let n = namedKeys[code] { return n }
        if let m = code.wholeMatch(of: /F(\d{1,2})/) {
            return Named(label: "F\(m.1)", name: "F\(m.1)", keywords: ["f\(m.1)", "function key", "funktionstaste"])
        }
        return nil
    }

    /// Search words are listed in English and German, whatever the app language is.
    static let namedKeys: [String: Named] = {
        var d: [String: Named] = [:]
        func put(_ keys: [String], _ label: String, _ name: String, _ kw: [String] = []) {
            for k in keys { d[k] = Named(label: label, name: name, keywords: kw) }
        }
        put(["RET", "ENTER", "RETURN", "RETURN2", "KP_ENTER"], "⏎", L("Return"), ["enter", "return", "eingabe", "zeilenumbruch", "neue zeile", "new line"])
        put(["ESC", "ESCAPE"], "esc", "Escape", ["esc", "abbrechen", "cancel"])
        put(["BSPC", "BACKSPACE"], "⌫", "Backspace", ["löschen", "rückschritt", "backspace", "delete"])
        put(["DEL", "DELETE"], "⌦", L("Forward Delete"), ["entfernen", "delete", "vorwärts löschen", "entf", "forward delete"])
        put(["TAB"], "⇥", "Tab", ["tabulator", "einrücken", "tab", "indent"])
        put(["SPACE", "SPC"], "␣", L("Space"), ["space", "leerzeichen", "leertaste", "leer"])
        put(["LEFT", "LEFT_ARROW"], "←", L("Left Arrow"), ["links", "left", "pfeil", "arrow"])
        put(["RIGHT", "RIGHT_ARROW"], "→", L("Right Arrow"), ["rechts", "right", "pfeil", "arrow"])
        put(["UP", "UP_ARROW"], "↑", L("Up Arrow"), ["hoch", "oben", "up", "pfeil", "arrow"])
        put(["DOWN", "DOWN_ARROW"], "↓", L("Down Arrow"), ["runter", "unten", "down", "pfeil", "arrow"])
        put(["HOME"], L("Home"), L("Home (start of line)"), ["home", "pos1", "anfang", "zeilenanfang", "line start"])
        put(["END"], L("End"), L("End (end of line)"), ["end", "ende", "zeilenende", "line end"])
        put(["PG_UP", "PAGE_UP"], L("PgUp"), L("Page Up"), ["page up", "seite hoch", "bild hoch", "bild auf", "scroll"])
        put(["PG_DN", "PAGE_DOWN"], L("PgDn"), L("Page Down"), ["page down", "seite runter", "bild runter", "bild ab", "scroll"])
        put(["CAPS", "CAPSLOCK", "CLCK", "CAPS_LOCK"], "⇪", "Caps Lock", ["caps lock", "feststelltaste", "feststell"])
        put(["INS", "INSERT"], L("Ins"), L("Insert"), ["insert", "einfügen-taste", "einfg"])
        put(["PSCRN", "PRINTSCREEN", "PRINT_SCREEN"], L("PrtSc"), L("Print Screen"), ["print screen", "screenshot", "druck"])
        put(["SLCK", "SCROLLLOCK", "SCROLL_LOCK"], L("ScrLk"), "Scroll Lock", ["scroll lock", "rollen"])
        put(["PAUSE_BREAK"], L("Pause"), "Pause/Break", ["pause", "break"])
        put(["K_APP", "K_APPLICATION", "K_CMENU", "K_CONTEXT_MENU"], "☰", L("Menu key"), ["menu", "menü", "kontextmenü", "context menu"])
        put(["KP_NUM", "KP_NUMLOCK", "KP_NUM_LOCK"], L("NumLk"), "Num Lock", ["num lock", "numlock"])
        put(["C_VOL_UP", "C_VOLUME_UP", "K_VOL_UP", "K_VOLUME_UP"], "Vol+", L("Volume up"), ["lautstärke", "volume", "lauter", "louder"])
        put(["C_VOL_DN", "C_VOLUME_DOWN", "K_VOL_DN", "K_VOLUME_DOWN"], "Vol−", L("Volume down"), ["lautstärke", "volume", "leiser", "quieter"])
        put(["C_MUTE", "K_MUTE"], "Mute", L("Mute"), ["mute", "stumm", "ton aus"])
        put(["C_PP", "C_PLAY_PAUSE"], "⏯", L("Play/Pause"), ["play", "pause", "musik", "music", "abspielen"])
        put(["C_NEXT", "C_NEXT_TRACK"], "⏭", L("Next track"), ["next", "weiter", "musik", "music", "nächster"])
        put(["C_PREV", "C_PREVIOUS"], "⏮", L("Previous track"), ["previous", "zurück", "musik", "music", "vorheriger"])
        put(["C_STOP"], "⏹", L("Stop"), ["stop", "musik", "music"])
        put(["C_EJECT"], "⏏", L("Eject"), ["eject", "auswerfen"])
        put(["C_BRI_UP", "C_BRIGHTNESS_INC"], "☀+", L("Brighter"), ["helligkeit", "brightness", "heller"])
        put(["C_BRI_DN", "C_BRIGHTNESS_DEC"], "☀−", L("Darker"), ["helligkeit", "brightness", "dunkler"])
        return d
    }()
}
