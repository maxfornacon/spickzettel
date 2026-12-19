import Foundation

/// One key of a physical layout, in key units (1 = a 1u key) and degrees (positive = clockwise).
/// `rx`/`ry` is the rotation origin, as in ZMK's `&key_physical_attrs w h x y rot rx ry`.
struct PhysicalKey: Codable, Hashable {
    var x: Double
    var y: Double
    var w: Double = 1
    var h: Double = 1
    var rot: Double = 0
    var rx: Double = 0
    var ry: Double = 0
}

struct PhysicalLayout: Codable, Equatable {
    enum Origin: String, Codable {
        case zmk, repo, module, keymap, bundled, text, estimate
    }

    var name: String
    var origin: Origin
    /// Indexed by key position (same order as the keymap bindings); nil = no key there.
    var keys: [PhysicalKey?]

    var summary: String {
        switch origin {
        case .zmk: L("%@ (from ZMK)", name)
        case .repo: L("%@ (from your repository)", name)
        case .module: L("%@ (from module)", name)
        case .keymap, .bundled: name
        case .text: L("shape taken from the keymap text")
        case .estimate: L("estimated from %d keys", keys.count)
        }
    }
}

enum Side { case left, right }
enum Finger: Int { case pinky, ring, middle, index }
enum FingerNote { case outer, inner }

/// A key as the cheat sheet draws and describes it.
struct Slot {
    let pos: Int
    let side: Side
    /// Main keys: logical row, 0 = top. nil for thumb keys.
    let row: Int?
    let finger: Finger?
    let fingerNote: FingerNote?
    /// Thumb keys: 0 = innermost.
    let thumb: Int?
    let thumbCount: Int
    /// Center, size and rotation in key units / degrees.
    let cx: Double
    let cy: Double
    let w: Double
    let h: Double
    let rot: Double
}

struct Geometry {
    let slots: [Slot]
    let width: Double
    let height: Double
    /// Number of main (non-thumb) rows.
    let rows: Int
    let layout: PhysicalLayout
    var homeRow = 1
    var digitRows: Set<Int> = []
    private let byPos: [Int: Slot]

    init(slots: [Slot], width: Double, height: Double, rows: Int, layout: PhysicalLayout) {
        self.slots = slots.sorted { $0.pos < $1.pos }
        self.width = width
        self.height = height
        self.rows = rows
        self.layout = layout
        byPos = Dictionary(uniqueKeysWithValues: slots.map { ($0.pos, $0) })
    }

    func slot(_ pos: Int) -> Slot? { byPos[pos] }

    /// Works out hands, rows, fingers and thumb keys from key positions alone, so any
    /// split or unibody keyboard gets sensible descriptions ("right hand · pinky · home row").
    static func build(_ layout: PhysicalLayout, hidden: Set<Int> = []) -> Geometry {
        struct K {
            let pos: Int
            var cx: Double
            var cy: Double
            let w: Double
            let h: Double
            let rot: Double
            var corners: [(x: Double, y: Double)]
        }

        var ks: [K] = []
        for (pos, key) in layout.keys.enumerated() {
            guard let k = key, !hidden.contains(pos) else { continue }
            let a = k.rot * .pi / 180
            func turn(_ px: Double, _ py: Double) -> (x: Double, y: Double) {
                guard k.rot != 0 else { return (px, py) }
                let dx = px - k.rx, dy = py - k.ry
                return (k.rx + dx * cos(a) - dy * sin(a), k.ry + dx * sin(a) + dy * cos(a))
            }
            let c = turn(k.x + k.w / 2, k.y + k.h / 2)
            let corners = [turn(k.x, k.y), turn(k.x + k.w, k.y), turn(k.x, k.y + k.h), turn(k.x + k.w, k.y + k.h)]
            ks.append(K(pos: pos, cx: c.x, cy: c.y, w: k.w, h: k.h, rot: k.rot, corners: corners))
        }
        guard !ks.isEmpty else {
            return Geometry(slots: [], width: 10, height: 4, rows: 0, layout: layout)
        }

        // 1. Halves: the widest horizontal gap in the middle part of the board.
        let xs = ks.map(\.cx).sorted()
        let minX = xs.first!, maxX = xs.last!, range = maxX - minX
        var split = (minX + maxX) / 2
        var widest = 0.0
        for i in 0..<(xs.count - 1) {
            let mid = (xs[i] + xs[i + 1]) / 2
            guard mid > minX + range * 0.3, mid < maxX - range * 0.3 else { continue }
            if xs[i + 1] - xs[i] > widest {
                widest = xs[i + 1] - xs[i]
                split = mid
            }
        }
        let isSplit = widest >= 1.5
        if !isSplit { split = (minX + maxX) / 2 }
        var sideOf: [Int: Side] = [:]
        for k in ks { sideOf[k.pos] = k.cx < split ? .left : .right }

        // 2. Rows: keys are listed row by row, so a jump back to the left starts a new row.
        var rowOf: [Int: Int] = [:]
        var row = 0
        var prevX: Double?
        for k in ks {
            if let p = prevX, k.cx < p - 0.6 { row += 1 }
            rowOf[k.pos] = row
            prevX = k.cx
        }
        let lastRow = row

        // 3. Thumb keys: tilted keys in the lower half, or a short last row below the rest.
        var thumbs = Set<Int>()
        let tilted = ks.filter { abs($0.rot) >= 3 }
        let minY = ks.map(\.cy).min()!, maxY = ks.map(\.cy).max()!
        if isSplit, tilted.count * 2 < ks.count {
            for k in tilted where k.cy > minY + (maxY - minY) * 0.5 { thumbs.insert(k.pos) }
        }
        if isSplit, lastRow > 0 {
            let last = ks.filter { rowOf[$0.pos] == lastRow }
            let before = ks.filter { rowOf[$0.pos] == lastRow - 1 && !thumbs.contains($0.pos) }
            let left = last.filter { sideOf[$0.pos] == .left }.count
            let mean = { (a: [K]) in a.map(\.cy).reduce(0, +) / Double(max(1, a.count)) }
            if left <= 5, last.count - left <= 5, !before.isEmpty, mean(last) > mean(before) + 0.6 {
                last.forEach { thumbs.insert($0.pos) }
            }
        }
        if !isSplit, lastRow > 0 {
            // Unibody (e.g. Reviung41): a short, centered last row is the thumb row.
            let last = ks.filter { rowOf[$0.pos] == lastRow }
            let before = ks.filter { rowOf[$0.pos] == lastRow - 1 }
            let mean = { (a: [K]) in a.map(\.cy).reduce(0, +) / Double(max(1, a.count)) }
            if last.count <= 6, let lMin = last.map(\.cx).min(), let lMax = last.map(\.cx).max(),
               let bMin = before.map(\.cx).min(), let bMax = before.map(\.cx).max(),
               lMin > bMin + 1.5, lMax < bMax - 1.5, mean(last) > mean(before) + 0.6 {
                last.forEach { thumbs.insert($0.pos) }
            }
        }

        // 4. Columns of the main keys, counted from the outside (pinky side).
        var colOf: [Int: (index: Int, count: Int)] = [:]
        for s in [Side.left, .right] {
            let mains = ks.filter { sideOf[$0.pos] == s && !thumbs.contains($0.pos) }
            var clusters: [[Double]] = []
            for x in mains.map(\.cx).sorted() {
                if let last = clusters.last?.last, x - last < 0.55 {
                    clusters[clusters.count - 1].append(x)
                } else {
                    clusters.append([x])
                }
            }
            let cols = clusters.map { $0.reduce(0, +) / Double($0.count) }
            for k in mains {
                let i = cols.indices.min { abs(cols[$0] - k.cx) < abs(cols[$1] - k.cx) } ?? 0
                colOf[k.pos] = (s == .left ? i : cols.count - 1 - i, cols.count)
            }
        }

        // 5. Thumb keys ordered from the inside out.
        var thumbOf: [Int: (index: Int, count: Int)] = [:]
        for s in [Side.left, .right] {
            let t = ks.filter { thumbs.contains($0.pos) && sideOf[$0.pos] == s }
                .sorted { abs($0.cx - split) < abs($1.cx - split) }
            for (i, k) in t.enumerated() { thumbOf[k.pos] = (i, t.count) }
        }

        let mainRows = Set(ks.filter { !thumbs.contains($0.pos) }.compactMap { rowOf[$0.pos] }).sorted()
        let rowIndex = Dictionary(uniqueKeysWithValues: mainRows.enumerated().map { ($1, $0) })

        // 6. Pull the halves together when there is a wide gap (e.g. unused middle keys).
        if isSplit {
            let leftEdge = ks.filter { sideOf[$0.pos] == .left }.flatMap { $0.corners.map(\.x) }.max() ?? split
            let rightEdge = ks.filter { sideOf[$0.pos] == .right }.flatMap { $0.corners.map(\.x) }.min() ?? split
            let excess = rightEdge - leftEdge - 1.5
            if excess > 0 {
                for i in ks.indices where sideOf[ks[i].pos] == .right {
                    ks[i].cx -= excess
                    ks[i].corners = ks[i].corners.map { ($0.x - excess, $0.y) }
                }
            }
        }

        // 7. Move everything to the origin.
        let allX = ks.flatMap { $0.corners.map(\.x) }, allY = ks.flatMap { $0.corners.map(\.y) }
        let ox = allX.min()!, oy = allY.min()!
        let slots = ks.map { k -> Slot in
            let side = sideOf[k.pos]!
            var finger: Finger?
            var note: FingerNote?
            if let c = colOf[k.pos] { (finger, note) = Self.finger(column: c.index, of: c.count) }
            return Slot(pos: k.pos, side: side, row: thumbs.contains(k.pos) ? nil : rowOf[k.pos].flatMap { rowIndex[$0] },
                        finger: finger, fingerNote: note,
                        thumb: thumbOf[k.pos]?.index, thumbCount: thumbOf[k.pos]?.count ?? 0,
                        cx: k.cx - ox, cy: k.cy - oy, w: k.w, h: k.h, rot: k.rot)
        }
        return Geometry(slots: slots, width: allX.max()! - ox, height: allY.max()! - oy,
                        rows: mainRows.count, layout: layout)
    }

    /// Column (0 = outermost) of `n` columns on one hand → finger.
    /// 6 columns: pinky (outer), pinky, ring, middle, index, index (inner).
    static func finger(column i: Int, of n: Int) -> (Finger, FingerNote?) {
        if n <= 4 {
            let fingers: [Finger] = [.pinky, .ring, .middle, .index]
            return (fingers[min(3, i + 4 - n)], nil)
        }
        let indexCols = 2 + max(0, n - 6)
        let pinkyCols = max(1, n - 2 - indexCols)
        if i < pinkyCols { return (.pinky, i < pinkyCols - 1 ? .outer : nil) }
        if i == pinkyCols { return (.ring, nil) }
        if i == pinkyCols + 1 { return (.middle, nil) }
        return (.index, i - pinkyCols - 2 > 0 ? .inner : nil)
    }
}

// MARK: - Estimated layouts

extension PhysicalLayout {
    /// Shape from the way the bindings are aligned in the keymap text (one line per row).
    static func fromText(_ positions: [(row: Int, col: Double)], count: Int) -> PhysicalLayout? {
        guard positions.count == count, count > 0, Set(positions.map(\.row)).count >= 2 else { return nil }
        var deltas: [Double] = []
        for i in 1..<positions.count where positions[i].row == positions[i - 1].row {
            let d = positions[i].col - positions[i - 1].col
            guard d > 0 else { return nil }
            deltas.append(d)
        }
        guard !deltas.isEmpty else { return nil }
        let unit = deltas.sorted()[deltas.count / 2]
        let minCol = positions.map(\.col).min()!
        var keys: [PhysicalKey?] = []
        for (i, p) in positions.enumerated() {
            var x = ((p.col - minCol) / unit * 2).rounded() / 2
            // Text columns are only roughly aligned: never let keys of one row overlap.
            if i > 0, positions[i - 1].row == p.row, let prev = keys[i - 1] {
                guard x - prev.x > 0.4 else { return nil }  // not laid out like a keyboard
                x = max(x, prev.x + 1)
            }
            keys.append(PhysicalKey(x: x, y: Double(p.row)))
        }
        guard keys.compactMap({ $0?.x }).max()! < 30 else { return nil }
        return PhysicalLayout(name: L("keymap text"), origin: .text, keys: keys)
    }

    /// Used when no physical layout can be found: a column-staggered split keyboard
    /// guessed from the number of bindings (Corne, Lily58, Sofle-like, Sweep, …).
    static func estimate(bindingCount n: Int) -> PhysicalLayout {
        var mains: [(pos: Int, side: Side, row: Int, col: Int)] = []
        var thumbs: [(pos: Int, side: Side, t: Int)] = []   // t: 0 = inner
        var extra: [(pos: Int, side: Side, row: Int)] = []  // inner keys between the halves
        func row12(_ r: Int, _ start: Int) {
            for c in 0..<6 {
                mains.append((start + c, .left, r, c))
                mains.append((start + 6 + c, .right, r, 5 - c))
            }
        }
        func row10(_ r: Int, _ start: Int) {
            for c in 0..<5 {
                mains.append((start + c, .left, r, c + 1))
                mains.append((start + 5 + c, .right, r, 5 - c))
            }
        }
        func thumbRow(_ start: Int, _ perSide: Int) {
            for i in 0..<perSide {
                thumbs.append((start + i, .left, perSide - 1 - i))
                thumbs.append((start + perSide + i, .right, i))
            }
        }
        switch n {
        case 58: // Lily58
            for r in 0..<3 { row12(r, r * 12) }
            for c in 0..<6 {
                mains.append((36 + c, .left, 3, c))
                mains.append((44 + c, .right, 3, 5 - c))
            }
            extra = [(42, .left, 3), (43, .right, 3)]
            thumbRow(50, 4)
        case 54: // 4 × 12 + 6 thumbs
            for r in 0..<4 { row12(r, r * 12) }
            thumbRow(48, 3)
        case 42: // Corne 6 columns
            for r in 0..<3 { row12(r, r * 12) }
            thumbRow(36, 3)
        case 36: // Corne 5 columns
            for r in 0..<3 { row10(r, r * 10) }
            thumbRow(30, 3)
        case 34: // Sweep / Ferris
            for r in 0..<3 { row10(r, r * 10) }
            thumbRow(30, 2)
        default:
            let rows = n / 12
            for r in 0..<rows { row12(r, r * 12) }
            let rest = n - rows * 12
            thumbRow(rows * 12, rest / 2)
            if rest % 2 == 1 { thumbs.append((n - 1, .right, rest / 2)) }
        }

        let stagger: [Double] = [0.48, 0.42, 0.10, 0.0, 0.22, 0.32]
        let right = extra.isEmpty ? 15.0 : 16.0
        let rows = (mains.map(\.row).max() ?? -1) + 1
        var keys = [PhysicalKey?](repeating: nil, count: n)
        func put(_ pos: Int, _ k: PhysicalKey) { if pos < n { keys[pos] = k } }
        for m in mains {
            let x = m.side == .left ? Double(m.col) : right - 1 - Double(m.col)
            put(m.pos, PhysicalKey(x: x, y: Double(m.row) + stagger[m.col]))
        }
        for e in extra {
            put(e.pos, PhysicalKey(x: e.side == .left ? 6.1 : right - 7.1, y: Double(e.row) - 0.4))
        }
        let tx: [Double] = [5.6, 4.48, 3.38, 2.3]
        let ty: [Double] = [0.62, 0.42, 0.35, 0.3]
        let tr: [Double] = [18, 7, 0, 0]
        for t in thumbs {
            let k = min(t.t, 3)
            let lx = tx[k] - Double(max(0, t.t - 3)) * 1.1
            let x = t.side == .left ? lx : right - 1 - lx
            let y = Double(rows) + ty[k]
            let rot = t.side == .left ? tr[k] : -tr[k]
            put(t.pos, PhysicalKey(x: x, y: y, rot: rot, rx: x + 0.5, ry: y + 0.5))
        }
        return PhysicalLayout(name: L("estimated"), origin: .estimate, keys: keys)
    }
}
