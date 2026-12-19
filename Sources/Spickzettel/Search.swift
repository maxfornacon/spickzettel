import Foundation

enum Aliases {
    /// First entry = English display name (translated via Localizable.strings),
    /// the rest are search words in English and German.
    static let symbols: [String: [String]] = [
        "(": ["Opening parenthesis", "klammer auf", "klammer", "runde klammer", "paren", "parenthesis", "bracket", "open"],
        ")": ["Closing parenthesis", "klammer zu", "klammer", "runde klammer", "paren", "parenthesis", "bracket", "close"],
        "[": ["Opening square bracket", "eckige klammer", "klammer", "bracket", "square bracket", "array"],
        "]": ["Closing square bracket", "eckige klammer", "klammer", "bracket", "square bracket", "array"],
        "{": ["Opening curly brace", "geschweifte klammer", "klammer", "brace", "curly", "bracket", "block"],
        "}": ["Closing curly brace", "geschweifte klammer", "klammer", "brace", "curly", "bracket", "block"],
        "<": ["Less than", "kleiner", "kleiner als", "spitze klammer", "klammer", "less than", "angle bracket", "tag"],
        ">": ["Greater than", "größer", "größer als", "spitze klammer", "klammer", "greater than", "angle bracket", "tag"],
        "+": ["Plus", "plus", "addition", "add"],
        "-": ["Minus / hyphen", "minus", "bindestrich", "strich", "dash", "hyphen"],
        "_": ["Underscore", "unterstrich", "underscore", "strich", "dash"],
        "=": ["Equals sign", "gleich", "gleichheitszeichen", "ist gleich", "equals", "equal", "zuweisung"],
        "*": ["Asterisk", "stern", "sternchen", "mal", "asterisk", "star", "times", "multiplikation"],
        "/": ["Slash", "schrägstrich", "slash", "geteilt", "durch", "strich", "pfad", "path"],
        "\\": ["Backslash", "backslash", "rückwärtsschrägstrich", "umgekehrter schrägstrich", "strich"],
        "|": ["Pipe", "pipe", "senkrechter strich", "strich", "oder", "vertical bar", "bar"],
        "&": ["Ampersand", "und", "und-zeichen", "ampersand", "kaufmannsund", "and"],
        "!": ["Exclamation mark", "ausrufezeichen", "exclamation", "bang", "nicht", "not"],
        "?": ["Question mark", "fragezeichen", "question mark", "question"],
        "#": ["Hash", "raute", "hash", "hashtag", "pound", "doppelkreuz", "nummer", "kommentar", "comment"],
        "$": ["Dollar sign", "dollar", "dollarzeichen", "variable"],
        "%": ["Percent sign", "prozent", "percent", "modulo"],
        "^": ["Caret", "zirkumflex", "caret", "dach", "hoch", "hütchen", "xor", "circumflex"],
        "~": ["Tilde", "tilde", "welle", "home"],
        "`": ["Backtick", "backtick", "gravis", "accent grave", "grave", "backquote", "code"],
        "´": ["Acute accent", "akut", "accent aigu", "acute"],
        "'": ["Apostrophe", "apostroph", "hochkomma", "einfaches anführungszeichen", "single quote", "quote"],
        "\"": ["Double quote", "anführungszeichen", "gänsefüßchen", "double quote", "quote", "zitat", "string"],
        "@": ["At sign", "at", "klammeraffe", "mail", "decorator"],
        "€": ["Euro sign", "euro", "währung", "currency"],
        "£": ["Pound sign", "pfund", "pound", "currency"],
        ";": ["Semicolon", "semikolon", "strichpunkt", "semicolon"],
        ":": ["Colon", "doppelpunkt", "colon"],
        ",": ["Comma", "komma", "comma"],
        ".": ["Period", "punkt", "dot", "period", "full stop"],
        "§": ["Section sign", "paragraph", "paragraf", "section"],
        "°": ["Degree sign", "grad", "degree"],
        "ß": ["Sharp s (Eszett)", "eszett", "scharfes s", "sz", "sharp s"],
        "ä": ["Umlaut ä", "ae", "umlaut"],
        "ö": ["Umlaut ö", "oe", "umlaut"],
        "ü": ["Umlaut ü", "ue", "umlaut"],
        "„": ["Low double quote", "anführungszeichen unten", "anführungszeichen", "quote"],
        "“": ["High double quote", "anführungszeichen oben", "anführungszeichen", "quote"],
        "–": ["En dash", "halbgeviertstrich", "gedankenstrich", "en dash", "strich", "dash"],
        "—": ["Em dash", "geviertstrich", "em dash", "strich", "dash"],
        "…": ["Ellipsis", "auslassungspunkte", "ellipsis", "punkte", "dots"],
    ]

    static func name(for ch: String) -> String {
        if let n = symbols[ch]?.first { return L(n) }
        if ch.count == 1, let c = ch.unicodeScalars.first {
            if CharacterSet.letters.contains(c) { return L("Letter %@", ch.uppercased()) }
            if CharacterSet.decimalDigits.contains(c) { return L("Digit %@", ch) }
        }
        return L("Character “%@”", ch)
    }

    static func keywords(for ch: String) -> [String] { Array((symbols[ch] ?? []).dropFirst()) }

    /// Shortcut -> [English display name, search words…]
    static let combos: [String: [String]] = [
        "⌘Z": ["Undo", "undo", "rückgängig"],
        "⇧⌘Z": ["Redo", "redo", "wiederholen", "wiederherstellen"],
        "⌘X": ["Cut", "cut", "ausschneiden"],
        "⌘C": ["Copy", "copy", "kopieren"],
        "⌘V": ["Paste", "paste", "einfügen"],
        "⌘A": ["Select all", "select all", "alles auswählen"],
        "⌘S": ["Save", "save", "sichern", "speichern"],
        "⌘F": ["Find", "find", "search", "suchen"],
        "⌘W": ["Close", "close", "schließen"],
        "⌘Q": ["Quit", "quit", "beenden"],
        "⌘T": ["New tab", "new tab", "neuer tab"],
        "⌘N": ["New", "new", "neu"],
        "⌘P": ["Print", "print", "drucken"],
        "⌥←": ["Word left", "word left", "wort zurück", "wort links"],
        "⌥→": ["Word right", "word right", "wort vor", "wort rechts"],
        "⌘←": ["Start of line", "line start", "zeilenanfang"],
        "⌘→": ["End of line", "line end", "zeilenende"],
        "⌘↑": ["Start of document", "top", "dokumentanfang"],
        "⌘↓": ["End of document", "bottom", "dokumentende"],
        "⌥⌫": ["Delete word", "delete word", "wort löschen"],
        "⌘⌫": ["Delete line", "delete line", "zeile löschen"],
        "⌃←": ["Space to the left", "desktop left", "space links", "desktop links"],
        "⌃→": ["Space to the right", "desktop right", "space rechts", "desktop rechts"],
        "⌃↑": ["Mission Control", "mission control"],
        "⌘␣": ["Spotlight", "spotlight", "search", "suche"],
        "⌘⇥": ["Switch apps", "app switcher", "programm wechseln"],
    ]

    /// [localized display name, search words…] or [] for unknown shortcuts.
    static func combo(_ c: String) -> [String] {
        guard let words = combos[c], let first = words.first else { return [] }
        return [L(first)] + words.dropFirst()
    }
}

struct Location: Hashable {
    let layer: Int
    let pos: Int
    var shift = false
    var hold = false
    var dead = false
}

struct SearchItem: Identifiable {
    let id: String
    let symbol: String       // what the row shows big
    let raw: String          // exact text for exact matching
    let name: String
    let keywords: [String]   // already folded
    let kindRank: Int        // 0 = characters first
    let order: Int
    var locations: [Location]
    var isCopyable: Bool { kindRank == 0 }
}

struct SearchResult: Identifiable {
    let item: SearchItem
    let score: Int
    var id: String { item.id }
}

final class SearchIndex {
    private(set) var items: [SearchItem] = []

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    init(keymap km: Keymap) {
        var byID: [String: SearchItem] = [:]
        var order: [String] = []
        func add(_ id: String, symbol: String, raw: String, name: String, keywords: [String], rank: Int, _ loc: Location) {
            if byID[id] == nil {
                byID[id] = SearchItem(id: id, symbol: symbol, raw: raw, name: name,
                                      keywords: Array(Set(([name] + keywords).map(Self.fold))),
                                      kindRank: rank, order: order.count, locations: [])
                order.append(id)
            }
            if !(byID[id]!.locations.contains(loc)) { byID[id]!.locations.append(loc) }
        }

        for layer in km.layers {
            for (pos, key) in layer.keys.enumerated() where km.geometry.slot(pos) != nil {
                switch key.kind {
                case .char:
                    if let c = key.char {
                        add("c:" + c, symbol: KeymapBuilder.display(c), raw: c, name: Aliases.name(for: c),
                            keywords: Aliases.keywords(for: c), rank: 0,
                            Location(layer: layer.id, pos: pos, dead: key.dead))
                    }
                    if let s = key.shiftChar {
                        add("c:" + s, symbol: s, raw: s, name: Aliases.name(for: s), keywords: Aliases.keywords(for: s),
                            rank: 0, Location(layer: layer.id, pos: pos, shift: true, dead: key.shiftDead))
                    }
                case .named, .shortcut, .system:
                    add("n:" + key.label + (key.caption ?? ""), symbol: key.label, raw: key.label,
                        name: key.kind == .shortcut ? (key.caption ?? key.label) : (key.names.first ?? key.label),
                        keywords: key.names, rank: 1, Location(layer: layer.id, pos: pos))
                case .modifier:
                    add("m:" + key.label, symbol: key.label, raw: key.label, name: key.detail,
                        keywords: key.names, rank: 2, Location(layer: layer.id, pos: pos))
                case .layer:
                    if key.holdLayer == nil {
                        add("l:" + key.label, symbol: key.label, raw: key.label, name: key.detail,
                            keywords: key.names, rank: 2, Location(layer: layer.id, pos: pos))
                    }
                case .none, .trans:
                    break
                }
                if let m = key.holdMod {
                    add("m:" + m.glyph, symbol: m.glyph, raw: m.glyph, name: L("%@ (hold)", m.name),
                        keywords: m.keywords + [m.name], rank: 2, Location(layer: layer.id, pos: pos, hold: true))
                }
                if let li = key.holdLayer {
                    let n = km.layerName(li)
                    add("l:\(li)", symbol: n, raw: n, name: L("%@ layer (hold)", n), keywords: ["layer", "ebene", n],
                        rank: 2, Location(layer: layer.id, pos: pos, hold: true))
                }
            }
        }

        let baseID = km.base.id
        // easiest first: direct on Base < direct on another layer < Shift on Base < Shift elsewhere
        func rank(_ l: Location) -> Int { (l.shift ? 2 : 0) + (l.layer != baseID ? 1 : 0) }
        items = order.compactMap { byID[$0] }.map {
            var it = $0
            it.locations.sort { rank($0) < rank($1) }
            return it
        }
    }

    func search(_ query: String) -> [SearchResult] {
        let raw = query.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return [] }
        let q = Self.fold(raw)
        var out: [SearchResult] = []
        for it in items {
            var s = 0
            if it.raw == raw {
                s = 1000
            } else if Self.fold(it.raw) == q {
                s = 900
            }
            for kw in it.keywords {
                if kw == q {
                    s = max(s, 800)
                } else if kw.hasPrefix(q) {
                    s = max(s, 600 - min(kw.count, 100))
                } else if q.count >= 2,
                          kw.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "(" }).contains(where: { $0.hasPrefix(q) }) {
                    s = max(s, 400)
                } else if q.count >= 3, kw.contains(q) {
                    s = max(s, 200)
                }
            }
            if s > 0 { out.append(SearchResult(item: it, score: s)) }
        }
        out.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.item.kindRank != $1.item.kindRank { return $0.item.kindRank < $1.item.kindRank }
            return $0.item.order < $1.item.order
        }
        return Array(out.prefix(40))
    }
}
