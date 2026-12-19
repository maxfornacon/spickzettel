import Foundation

// A small reader for ZMK devicetree files (.keymap, .dtsi, .overlay) and #define.
// It understands what a cheat sheet needs: layers, their bindings, custom behaviors
// such as home-row-mod hold-taps, and physical layouts (where each key sits).

struct DTNode {
    var name: String
    var label: String?
    var props: [String: String] = [:]
    var children: [DTNode] = []

    var compatible: String? { props["compatible"].map(ZMK.unquote) }
}

struct ZMKBehavior {
    let label: String
    let compatible: String
    let bindings: [[String]]
    let displayName: String?
}

struct ZMKLayer {
    let index: Int
    let nodeName: String
    let displayName: String?
    let bindings: [[String]]?
    /// Where each binding sits in the keymap text (line, character column): most keymaps are
    /// aligned like the keyboard, which gives a usable shape when no physical layout exists.
    var textPositions: [(row: Int, col: Double)] = []
}

/// A #define; `params` is set for function-like macros such as `HRM(a, b)`.
struct Macro {
    var params: [String]?
    var body: String
}

struct ZMKDocument {
    var layers: [ZMKLayer]
    var behaviors: [String: ZMKBehavior]

    var bindingCount: Int { layers.compactMap { $0.bindings?.count }.max() ?? 0 }
}

/// A `zmk,physical-layout` node found in a devicetree file.
struct DTSLayout {
    let label: String?
    let displayName: String?
    let keys: [PhysicalKey]
}

struct DTSScan {
    var layouts: [DTSLayout] = []
    /// Labels picked via `chosen { zmk,physical-layout = &label; }`
    var chosen: [String] = []
    /// `#include` targets; `angle` is true for `<…>`
    var includes: [(path: String, angle: Bool)] = []
}

enum ZMKError: LocalizedError {
    case noKeymap, noLayers

    var errorDescription: String? {
        switch self {
        case .noKeymap: L("No keymap block (compatible = \"zmk,keymap\") found.")
        case .noLayers: L("The keymap has no layers with bindings.")
        }
    }
}

enum ZMK {
    static func unquote(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("\""), t.hasSuffix("\""), t.count >= 2 { t = String(t.dropFirst().dropLast()) }
        return t
    }

    struct Preprocessed {
        var body: String
        var includes: [(path: String, angle: Bool)] = []
        var defines: [String: Macro]
    }

    /// Comments removed, line continuations joined, #define/#include collected and
    /// #if/#ifdef/#ifndef/#elif/#else/#endif applied. Lines keep their numbers.
    static func preprocess(_ source: String, defines predefined: [String: Macro] = [:]) -> Preprocessed {
        let joined = source
            .replacingOccurrences(of: "\\\r\n", with: " ")
            .replacingOccurrences(of: "\\\n", with: " ")
        var out = Preprocessed(body: "", defines: predefined)
        var lines: [String] = []
        // Each frame: is this branch active, has a branch of this #if already been taken?
        var stack: [(active: Bool, taken: Bool)] = []
        var active: Bool { stack.allSatisfy(\.active) }
        for line in stripComments(joined).components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("#") else {
                lines.append(active ? line : "")
                continue
            }
            lines.append("")
            let d = t.dropFirst().trimmingCharacters(in: .whitespaces)
            let word = String(d.prefix { $0.isLetter })
            let rest = d.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
            switch word {
            case "ifdef", "ifndef", "if":
                let parentActive = active
                var cond = word == "if" ? condition(rest, out.defines) : out.defines[rest] != nil
                if word == "ifndef" { cond.toggle() }
                stack.append((parentActive && cond, cond))
            case "elif":
                guard let f = stack.popLast() else { continue }
                let parentActive = active
                let cond = !f.taken && condition(rest, out.defines)
                stack.append((parentActive && cond, f.taken || cond))
            case "else":
                guard let f = stack.popLast() else { continue }
                stack.append((active && !f.taken, true))
            case "endif":
                _ = stack.popLast()
            case "define" where active:
                if let m = rest.wholeMatch(of: /([A-Za-z_]\w*)(?:\(([^)]*)\))?(?:\s+(.*))?/) {
                    let params = m.2.map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
                    out.defines[String(m.1)] = Macro(params: params, body: m.3.map { String($0).trimmingCharacters(in: .whitespaces) } ?? "")
                }
            case "undef" where active:
                out.defines[rest] = nil
            case "include" where active:
                if let m = rest.wholeMatch(of: /"([^"]+)".*/) { out.includes.append((String(m.1), false)) }
                if let m = rest.wholeMatch(of: /<([^>]+)>.*/) { out.includes.append((String(m.1), true)) }
            default:
                break
            }
        }
        out.body = lines.joined(separator: "\n")
        return out
    }

    /// `#if` condition: defined(X), numbers, macros with numeric values, !, &&, ||, comparisons.
    static func condition(_ expr: String, _ defs: [String: Macro]) -> Bool {
        var e = expr.replacing(/defined\s*\(\s*(\w+)\s*\)|defined\s+(\w+)/) { m in
            defs[String(m.1 ?? m.2 ?? "")] != nil ? "1" : "0"
        }
        e = e.replacing(/[A-Za-z_]\w*/) { m in
            let v = defs[String(m.0)]?.body ?? "0"
            return Expr.eval(v) != nil ? v : "0"
        }
        return e.components(separatedBy: "||").contains { alt in
            alt.components(separatedBy: "&&").allSatisfy { term in
                var t = term.trimmingCharacters(in: .whitespaces)
                var negate = false
                while t.hasPrefix("!"), !t.hasPrefix("!=") { negate.toggle(); t = String(t.dropFirst()).trimmingCharacters(in: .whitespaces) }
                var value: Bool
                if let m = t.wholeMatch(of: /(.+?)(==|!=|>=|<=|>|<)(.+)/), let a = Expr.eval(String(m.1)), let b = Expr.eval(String(m.3)) {
                    switch m.2 {
                    case "==": value = a == b
                    case "!=": value = a != b
                    case ">=": value = a >= b
                    case "<=": value = a <= b
                    case ">": value = a > b
                    default: value = a < b
                    }
                } else {
                    value = (Expr.eval(t) ?? 0) != 0
                }
                return negate ? !value : value
            }
        }
    }

    /// `#include "…"` targets of a keymap (e.g. a locale header like keys_de.h next to it).
    static func localIncludes(_ source: String) -> [String] {
        preprocess(source).includes.filter { !$0.angle }.map(\.path)
    }

    /// Parses a keymap. `headers` are the texts of included files; only their #defines are used.
    static func parse(_ source: String, headers: [String] = []) throws -> ZMKDocument {
        var defs: [String: Macro] = [:]
        for h in headers { defs = preprocess(h, defines: defs).defines }
        let pre = preprocess(source, defines: defs)
        defs = pre.defines

        var parser = DTParser(pre.body)
        let root = parser.parseDocument()

        var behaviors: [String: ZMKBehavior] = [:]
        var keymapNode: DTNode?
        func walk(_ n: DTNode) {
            if let comp = n.compatible {
                if comp == "zmk,keymap" {
                    if keymapNode == nil { keymapNode = n }
                } else if comp.hasPrefix("zmk,behavior-"), let label = n.label {
                    behaviors[label] = ZMKBehavior(
                        label: label,
                        compatible: comp,
                        bindings: group(expand(tokens(n.props["bindings"] ?? ""), defs)),
                        displayName: n.props["display-name"].map(unquote)
                    )
                }
            }
            n.children.forEach(walk)
        }
        walk(root)

        guard let km = keymapNode else { throw ZMKError.noKeymap }
        var layers: [ZMKLayer] = []
        for (i, child) in km.children.enumerated() {
            let bindings = child.props["bindings"].map { group(expand(tokens($0), defs)) }
            var layer = ZMKLayer(
                index: i,
                nodeName: child.name,
                displayName: (child.props["display-name"] ?? child.props["label"]).map(unquote),
                bindings: (bindings?.isEmpty ?? true) ? nil : bindings
            )
            if let raw = child.props["bindings"] { layer.textPositions = textPositions(raw, defs) }
            layers.append(layer)
        }
        guard layers.contains(where: { $0.bindings != nil }) else { throw ZMKError.noLayers }
        return ZMKDocument(layers: layers, behaviors: behaviors)
    }

    /// Finds physical layouts, `chosen` entries and includes in a .dtsi/.overlay/.keymap file.
    static func scanLayouts(_ source: String) -> DTSScan {
        let pre = preprocess(source)
        let defs = pre.defines
        var scan = DTSScan(includes: pre.includes)
        guard pre.body.contains("zmk,physical-layout") || pre.body.contains("key_physical_attrs") else { return scan }
        var parser = DTParser(pre.body)
        let root = parser.parseDocument()
        func walk(_ n: DTNode) {
            if n.name == "chosen", let v = n.props["zmk,physical-layout"] {
                scan.chosen.append(v.trimmingCharacters(in: CharacterSet(charactersIn: "&<> \t\n")))
            }
            if n.compatible == "zmk,physical-layout", let raw = n.props["keys"] {
                let keys = group(expand(tokens(raw), defs)).compactMap { g -> PhysicalKey? in
                    let v = g.dropFirst().compactMap(Expr.eval)
                    guard v.count >= 4 else { return nil }
                    func at(_ i: Int) -> Double { i < v.count ? v[i] / 100 : 0 }
                    return PhysicalKey(x: at(2), y: at(3), w: at(0), h: at(1), rot: at(4), rx: at(5), ry: at(6))
                }
                if !keys.isEmpty {
                    scan.layouts.append(DTSLayout(label: n.label, displayName: n.props["display-name"].map(unquote), keys: keys))
                }
            }
            n.children.forEach(walk)
        }
        walk(root)
        return scan
    }

    /// Removes // and /* */ comments, leaving strings alone.
    static func stripComments(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        let c = Array(s)
        var i = 0
        var inString = false
        while i < c.count {
            let ch = c[i]
            if inString {
                out.append(ch)
                if ch == "\"" { inString = false }
                i += 1
                continue
            }
            if ch == "\"" { inString = true; out.append(ch); i += 1; continue }
            if ch == "/", i + 1 < c.count, c[i + 1] == "/" {
                while i < c.count, c[i] != "\n" { i += 1 }
                continue
            }
            if ch == "/", i + 1 < c.count, c[i + 1] == "*" {
                i += 2
                while i + 1 < c.count, !(c[i] == "*" && c[i + 1] == "/") {
                    if c[i] == "\n" { out.append("\n") }
                    i += 1
                }
                i += 2
                continue
            }
            out.append(ch)
            i += 1
        }
        return out
    }

    /// Splits `<&kp A &kp LS(N8)>, <&kp>` into tokens; spaces inside (...) are dropped.
    static func tokens(_ raw: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var depth = 0
        func flush() {
            if !cur.isEmpty { out.append(cur); cur = "" }
        }
        for ch in raw {
            switch ch {
            case "(":
                depth += 1
                cur.append(ch)
            case ")":
                depth = max(0, depth - 1)
                cur.append(ch)
            case "<", ">", ",":
                if depth == 0 { flush() } else { cur.append(ch) }
            default:
                if ch.isWhitespace {
                    if depth == 0 { flush() }
                } else {
                    cur.append(ch)
                }
            }
        }
        flush()
        return out
    }

    static func expand(_ toks: [String], _ defs: [String: Macro], depth: Int = 0) -> [String] {
        guard depth < 8, !defs.isEmpty else { return toks }
        var changed = false
        var out: [String] = []
        for t in toks {
            let bare = stripParens(t)  // locale headers wrap everything: (DE_LEFT_BRACKET)
            if let m = defs[bare], m.params == nil {
                out += tokens(m.body)
                changed = true
            } else if bare.contains("("), let call = bare.wholeMatch(of: /([A-Za-z_]\w*)\((.*)\)/) {
                let name = String(call.1), inner = stripParens(String(call.2))
                if let m = defs[name], let params = m.params {
                    // HRM(A,S) with #define HRM(a, b) &ht LCTRL a &ht LALT b
                    out += tokens(substitute(m.body, params, splitArguments(inner)))
                    changed = true
                } else if let v = defs[inner], v.params == nil {
                    // LS(DE_A) where DE_A is a #define
                    out.append("\(name)(\(tokens(v.body).joined(separator: " ")))")
                    changed = true
                } else {
                    out.append(t)
                }
            } else {
                out.append(t)
            }
        }
        return changed ? expand(out, defs, depth: depth + 1) : out
    }

    /// "(X)" -> "X", but "(A) (B)" stays as it is.
    static func stripParens(_ s: String) -> String {
        var t = s
        while t.hasPrefix("("), t.hasSuffix(")") {
            var depth = 0
            for (i, ch) in t.enumerated() {
                if ch == "(" { depth += 1 }
                if ch == ")" { depth -= 1 }
                if depth == 0, i < t.count - 1 { return t }  // the first "(" closes early
            }
            t = String(t.dropFirst().dropLast())
        }
        return t
    }

    static func splitArguments(_ s: String) -> [String] {
        var args: [String] = []
        var cur = ""
        var depth = 0
        for ch in s {
            if ch == "(" { depth += 1 }
            if ch == ")" { depth -= 1 }
            if ch == ",", depth == 0 {
                args.append(cur.trimmingCharacters(in: .whitespaces))
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        args.append(cur.trimmingCharacters(in: .whitespaces))
        return args
    }

    /// Replaces whole-word parameters in a macro body.
    static func substitute(_ body: String, _ params: [String], _ args: [String]) -> String {
        var map: [String: String] = [:]
        for (i, p) in params.enumerated() where i < args.count { map[p] = args[i] }
        var out = ""
        var word = ""
        func flush() {
            out += map[word] ?? word
            word = ""
        }
        for ch in body {
            if ch.isLetter || ch.isNumber || ch == "_" { word.append(ch) } else { flush(); out.append(ch) }
        }
        flush()
        return out
    }

    /// Line and column of every binding in a `bindings = <…>` text.
    static func textPositions(_ raw: String, _ defs: [String: Macro]) -> [(row: Int, col: Double)] {
        var out: [(row: Int, col: Double)] = []
        var row = 0
        for line in raw.components(separatedBy: "\n") {
            var found = false
            var tok = "", start = 0, depth = 0
            func flush(_ end: Int) {
                defer { tok = "" }
                guard !tok.isEmpty else { return }
                let n = expand([tok], defs).filter { $0.hasPrefix("&") }.count
                for i in 0..<n {
                    let col = n == 1 ? Double(start) : Double(start) + Double(end - start) * Double(i) / Double(n)
                    out.append((row, col))
                    found = true
                }
            }
            for (i, ch) in line.enumerated() {
                if ch == "(" { depth += 1 }
                if ch == ")" { depth = max(0, depth - 1) }
                let separator = depth == 0 && (ch.isWhitespace || ch == "<" || ch == ">" || ch == ",")
                if separator {
                    flush(i)
                } else {
                    if tok.isEmpty { start = i }
                    if !ch.isWhitespace { tok.append(ch) }
                }
            }
            flush(line.count)
            if found { row += 1 }
        }
        return out
    }

    /// Groups tokens into bindings: every binding starts with "&".
    static func group(_ toks: [String]) -> [[String]] {
        var groups: [[String]] = []
        for t in toks {
            if t.hasPrefix("&") {
                groups.append([t])
            } else if !groups.isEmpty {
                groups[groups.count - 1].append(t)
            }
        }
        return groups
    }
}

/// Integer arithmetic as used in devicetree cells, e.g. `(-3000)` or `(100 * 3)`.
enum Expr {
    static func eval(_ s: String) -> Double? {
        var p = Parser(chars: Array(s.filter { !$0.isWhitespace }))
        guard let v = p.sum(), p.i == p.chars.count else { return nil }
        return v
    }

    private struct Parser {
        let chars: [Character]
        var i = 0

        mutating func sum() -> Double? {
            guard var v = product() else { return nil }
            while i < chars.count, chars[i] == "+" || chars[i] == "-" {
                let op = chars[i]
                i += 1
                guard let r = product() else { return nil }
                v = op == "+" ? v + r : v - r
            }
            return v
        }

        mutating func product() -> Double? {
            guard var v = unary() else { return nil }
            while i < chars.count, chars[i] == "*" || chars[i] == "/" {
                let op = chars[i]
                i += 1
                guard let r = unary(), op == "*" || r != 0 else { return nil }
                v = op == "*" ? v * r : (v / r).rounded(.towardZero)
            }
            return v
        }

        mutating func unary() -> Double? {
            guard i < chars.count else { return nil }
            if chars[i] == "-" { i += 1; return unary().map { -$0 } }
            if chars[i] == "+" { i += 1; return unary() }
            if chars[i] == "(" {
                i += 1
                let v = sum()
                guard i < chars.count, chars[i] == ")" else { return nil }
                i += 1
                return v
            }
            let start = i
            while i < chars.count, chars[i].isNumber || chars[i] == "x" || chars[i].isHexDigit { i += 1 }
            let t = String(chars[start..<i])
            if t.hasPrefix("0x") { return Int(t.dropFirst(2), radix: 16).map(Double.init) }
            return Int(t).map(Double.init)
        }
    }
}

struct DTParser {
    private let c: [Character]
    private var i = 0

    init(_ s: String) { c = Array(s) }

    mutating func parseDocument() -> DTNode {
        var root = DTNode(name: "<doc>")
        parseBody(into: &root)
        return root
    }

    private mutating func skipWhitespace() {
        while i < c.count, c[i].isWhitespace || c[i] == ";" { i += 1 }
    }

    private mutating func parseBody(into node: inout DTNode) {
        while true {
            skipWhitespace()
            guard i < c.count else { return }
            if c[i] == "}" {
                i += 1
                return
            }
            var head = ""
            var inString = false
            var stop: Character?
            while i < c.count {
                let ch = c[i]
                if ch == "\"" { inString.toggle() }
                if !inString, ch == "{" || ch == ";" || ch == "=" {
                    stop = ch
                    i += 1
                    break
                }
                if !inString, ch == "}" { break }
                head.append(ch)
                i += 1
            }
            let h = head.trimmingCharacters(in: .whitespacesAndNewlines)
            switch stop {
            case "{":
                var child = Self.makeNode(h)
                parseBody(into: &child)
                node.children.append(child)
            case "=":
                var value = ""
                var q = false
                while i < c.count {
                    let ch = c[i]
                    if ch == "\"" { q.toggle() }
                    if !q, ch == ";" { i += 1; break }
                    value.append(ch)
                    i += 1
                }
                node.props[h] = value.trimmingCharacters(in: .whitespacesAndNewlines)
            case ";":
                if !h.isEmpty { node.props[h] = "" }
            default:
                if i >= c.count { return }
            }
        }
    }

    private static func makeNode(_ h: String) -> DTNode {
        if !h.hasPrefix("&"), let r = h.range(of: ":") {
            let label = h[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            let name = h[r.upperBound...].trimmingCharacters(in: .whitespaces)
            if !label.isEmpty, !label.contains(" "), !name.isEmpty {
                return DTNode(name: name, label: label)
            }
        }
        return DTNode(name: h)
    }
}
