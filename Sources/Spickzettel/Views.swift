import SwiftUI

enum KeyRole { case normal, target, activator, shift }

struct CheatSheetView: View {
    @Bindable var model: AppModel
    @FocusState private var searchFocused: Bool

    /// Set by `--render`: ImageRenderer can't draw AppKit-backed controls (text field, scroll view).
    nonisolated(unsafe) static var staticRendering = false
    static let bottomHeight: CGFloat = 196

    /// Key size: 42 pt, smaller for wide keyboards so the panel stays below ~780 pt.
    static func unit(for g: Geometry?) -> CGFloat {
        guard let g, g.width > 0 else { return 42 }
        return min(44, max(28, 700 / g.width))
    }

    var body: some View {
        let u = Self.unit(for: model.keymap?.geometry)
        VStack(alignment: .leading, spacing: 12) {
            searchBar
            if let km = model.keymap {
                layerBar(km)
                KeyboardView(keymap: km, layerID: model.layerID, highlight: model.highlight, u: u)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                Divider().opacity(0.5)
                Group {
                    if model.query.isEmpty {
                        TipsView(hotkey: model.hotkeyText, helpKeys: model.helpKeysText,
                                 layerCount: km.layers.count, configured: model.isConfigured)
                    } else {
                        ResultsView(model: model, keymap: km)
                    }
                }
                .frame(height: Self.bottomHeight, alignment: .top)
            } else {
                Text(model.errorText ?? L("Loading keymap …"))
                    .foregroundStyle(.secondary)
                    .frame(width: 560, height: 420)
            }
            footer
        }
        .padding(18)
        .frame(width: width(u))
        .background(Color.black.opacity(0.45))
        .onAppear { searchFocused = true }
        .onChange(of: model.focusTick) { searchFocused = true }
    }

    private func width(_ u: CGFloat) -> CGFloat {
        let kb = (model.keymap?.geometry.width ?? 13.6) * u
        return max(kb, 560) + 36
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.secondary)
            if Self.staticRendering {
                Text(model.query.isEmpty ? L("Character or name: bracket, plus, pipe, backslash …") : model.query)
                    .font(.system(size: 19))
                    .foregroundStyle(model.query.isEmpty ? .secondary : .primary)
                Spacer()
            } else {
                TextField(L("Character or name: bracket, plus, pipe, backslash …"), text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 19))
                    .focused($searchFocused)
            }
            if !model.query.isEmpty {
                Button {
                    model.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func layerBar(_ km: Keymap) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(km.layers.enumerated()), id: \.element.id) { i, l in
                Button {
                    model.layerID = l.id
                } label: {
                    HStack(spacing: 5) {
                        Text(l.name).font(.system(size: 12.5, weight: .semibold))
                        if km.layers.count <= 4 {
                            Text("⌘\(i + 1)").font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
                        }
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(model.layerID == l.id ? Color.accentColor.opacity(0.45) : .white.opacity(0.07),
                                in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 8)
            if let hint = km.activatorHint(model.layerID) {
                Label(hint, systemImage: "hand.point.down")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if let e = model.errorText, model.keymap != nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text(e)
            } else {
                Image(systemName: "arrow.triangle.2.circlepath")
                Text(model.status)
                if !model.layoutSummary.isEmpty {
                    Text("·")
                    Text(model.layoutSummary)
                }
            }
            Spacer()
            Text(L("⇥ layer · ↑↓ results · ⏎ copy · esc"))
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.white.opacity(0.45))
        .lineLimit(1)
    }
}

// MARK: - Keyboard

struct KeyboardView: View {
    let keymap: Keymap
    let layerID: Int
    let highlight: Highlight
    let u: CGFloat

    var body: some View {
        let g = keymap.geometry
        let layer = keymap.layer(layerID) ?? keymap.base
        let focused = !highlight.targets.isEmpty
        ZStack(alignment: .topLeading) {
            ForEach(g.slots, id: \.pos) { slot in
                let role = role(slot.pos)
                KeyCapView(key: display(layer, slot.pos), role: role, holdText: holdText(layer, slot.pos),
                           width: slot.w * u - 5, height: slot.h * u - 5,
                           counterRotation: abs(slot.rot) > 15 ? -slot.rot : 0)
                    .opacity(focused && role == .normal ? 0.4 : 1)
                    .rotationEffect(.degrees(slot.rot))
                    .position(x: slot.cx * u, y: slot.cy * u)
            }
        }
        .frame(width: g.width * u, height: g.height * u, alignment: .topLeading)
        .animation(.easeOut(duration: 0.12), value: layerID)
    }

    private func role(_ pos: Int) -> KeyRole {
        if highlight.targets.contains(pos) { return .target }
        if highlight.activator == pos { return .activator }
        if highlight.shiftKeys.contains(pos) { return .shift }
        return .normal
    }

    private func display(_ layer: Layer, _ pos: Int) -> Key {
        if pos == highlight.activator, layer.id != keymap.base.id {
            var k = Key(kind: .layer, label: layer.name)
            k.caption = L("hold")
            return k
        }
        return pos < layer.keys.count ? layer.keys[pos] : .none
    }

    private func holdText(_ layer: Layer, _ pos: Int) -> String? {
        guard pos < layer.keys.count, pos != highlight.activator || layer.id == keymap.base.id else { return nil }
        let k = layer.keys[pos]
        if let m = k.holdMod { return m.glyph }
        if let l = k.holdLayer, k.kind != .layer { return keymap.layerName(l) }
        return nil
    }
}

struct KeyCapView: View {
    let key: Key
    let role: KeyRole
    let holdText: String?
    let width: CGFloat
    let height: CGFloat
    /// Strongly tilted thumb keys keep their labels upright.
    var counterRotation: Double = 0

    private var size: CGFloat { min(width, height) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
        ZStack {
            shape.fill(fill)
            shape.strokeBorder(stroke, lineWidth: role == .normal ? 0.6 : 1.5)
            labels
                .padding(counterRotation == 0 ? 0 : size * 0.1)
                .rotationEffect(.degrees(counterRotation))
        }
        .frame(width: width, height: height)
        .shadow(color: role == .target ? Color.accentColor.opacity(0.9) : .clear, radius: role == .target ? 9 : 0)
        .help(key.detail)
    }

    private var labels: some View {
        ZStack {
            Text(key.label)
                .font(.system(size: mainSize, weight: key.kind == .char ? .semibold : .medium, design: .rounded))
                .foregroundStyle(textColor)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .padding(.horizontal, 3)
                .offset(y: caption != nil ? -size * 0.09 : 0)
            if let s = key.shiftChar {
                Text(s)
                    .font(.system(size: size * 0.25, weight: .medium, design: .rounded))
                    .foregroundStyle(textColor.opacity(0.6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, size * 0.12)
                    .padding(.top, size * 0.06)
            }
            if let h = holdText {
                Text(h)
                    .font(.system(size: size * 0.22, weight: .bold, design: .rounded))
                    .foregroundStyle(role == .normal ? Color.orange.opacity(0.85) : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, size * 0.1)
                    .padding(.bottom, size * 0.06)
            }
            if let c = caption {
                Text(c)
                    .font(.system(size: size * 0.2, weight: .medium))
                    .foregroundStyle(textColor.opacity(0.7))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, size * 0.06)
            }
        }
    }

    private var caption: String? {
        if let c = key.caption { return c }
        if key.dead { return "+ ␣" }
        return nil
    }

    private var mainSize: CGFloat {
        switch key.label.count {
        case 0, 1: size * 0.44
        case 2: size * 0.34
        case 3, 4: size * 0.28
        default: size * 0.24
        }
    }

    private var fill: Color {
        switch role {
        case .target: return Color.accentColor
        case .activator: return Color.orange.opacity(0.85)
        case .shift: return Color.purple.opacity(0.75)
        case .normal: break
        }
        switch key.kind {
        case .char: return .white.opacity(0.15)
        case .layer: return Color.orange.opacity(0.22)
        case .none: return .white.opacity(0.025)
        case .trans: return .white.opacity(0.04)
        default: return .white.opacity(0.085)
        }
    }

    private var stroke: Color {
        switch role {
        case .target: .white.opacity(0.9)
        case .activator: .orange
        case .shift: .purple
        case .normal: .white.opacity(0.08)
        }
    }

    private var textColor: Color {
        if role != .normal { return .white }
        switch key.kind {
        case .char: return .white
        case .layer: return .orange
        default: return .white.opacity(0.72)
        }
    }
}

// MARK: - Bottom area

struct ResultsView: View {
    @Bindable var model: AppModel
    let keymap: Keymap

    var body: some View {
        if model.results.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Nothing found for “%@”", model.query))
                    .font(.system(size: 14, weight: .semibold))
                Text(L("Try a name like “bracket”, “dash”, “quote” – or type the character itself."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, 6)
        } else if CheatSheetView.staticRendering {
            VStack(spacing: 2) { rows }
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) { rows }
                }
                .scrollIndicators(.never)
                .onChange(of: model.selected) {
                    if model.results.indices.contains(model.selected) {
                        proxy.scrollTo(model.results[model.selected].id)
                    }
                }
            }
        }
    }

    private var rows: some View {
        ForEach(Array(model.results.enumerated()), id: \.element.id) { i, r in
            ResultRow(item: r.item, keymap: keymap, selected: i == model.selected)
                .contentShape(Rectangle())
                .onTapGesture { model.select(i) }
        }
    }
}

struct ResultRow: View {
    let item: SearchItem
    let keymap: Keymap
    let selected: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(item.symbol)
                .font(.system(size: item.symbol.count > 2 ? 14 : 24, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(width: 52, height: 44)
                .background(.white.opacity(selected ? 0.16 : 0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                if let primary = item.locations.first {
                    HStack(spacing: 6) {
                        Text(item.name).font(.system(size: 13, weight: .semibold))
                        Text(keymap.layerName(primary.layer))
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(primary.layer == keymap.base.id ? Color.white.opacity(0.12) : Color.orange.opacity(0.35),
                                        in: Capsule())
                    }
                    Text(keymap.steps(for: primary))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                    Text(subline(primary))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(selected ? Color.accentColor.opacity(0.28) : .clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func subline(_ primary: Location) -> String {
        var s = keymap.whereText(primary.pos)
        let others = item.locations.dropFirst().prefix(2).map { keymap.shortSteps(for: $0) }
        if !others.isEmpty { s += "   ·   " + L("also: %@", others.joined(separator: ", ")) }
        return s
    }
}

struct TipsView: View {
    let hotkey: String
    let helpKeys: String
    let layerCount: Int
    let configured: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                legend(Color.accentColor, L("key you're looking for"))
                legend(.orange, L("hold layer key"))
                legend(.purple, L("hold ⇧"))
                HStack(spacing: 5) {
                    Text("⌃").font(.system(size: 11, weight: .bold)).foregroundStyle(.orange)
                    Text(L("= modifier when held"))
                }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(.white.opacity(0.75))

            if !configured {
                tip("gearshape", L("This is an example keymap. Right-click the menu bar icon → “Change Keymap Source …” to load yours."))
            }
            tip("magnifyingglass", L("Just type what you're looking for: “bracket”, “plus”, “pipe”, “backslash”, “tilde” – or the character itself, e.g. ("))
            tip("keyboard", L("⇥ or ⌘1–%d switches layers, ↑↓ moves through results, ⏎ copies the character.", min(9, max(1, layerCount))))
            tip("character.cursor.ibeam", L("Keys marked “+ ␣” are dead keys (` ^ ´ ~): press Space afterwards."))
            if !helpKeys.isEmpty {
                tip("hand.point.up.left", L("Right from your keyboard: %@ shows exactly that layer.", helpKeys))
            } else if configured {
                tip("hand.point.up.left", L("Tip: put F13–F20 on a layer in your keymap – that key then opens this cheat sheet right on that layer."))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 11, height: 11)
            Text(t)
        }
    }

    private func tip(_ icon: String, _ t: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).frame(width: 16).foregroundStyle(.white.opacity(0.5))
            Text(t).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
        .foregroundStyle(.white.opacity(0.7))
    }
}
