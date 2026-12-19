import AppKit
import SwiftUI

// Command line helpers for testing (the app itself runs without arguments):
//
//   Spickzettel --dump <source> [search …]                    what the app understood
//   Spickzettel --render <source> out.png [--query q] [--layer name] [--all] [--keyboard-only] [--scale 2]
//
// <source> is a .keymap file, "owner/repo", a github.com link or "example".
// --input-source com.apple.keylayout.US translates with another macOS keyboard layout.

let args = CommandLine.arguments

func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func source(from s: String) -> KeymapSource {
    if s == "example" { return .example }
    if FileManager.default.fileExists(atPath: s) { return .file(path: URL(fileURLWithPath: s).standardizedFileURL.path) }
    if let r = GitHubRepo.parse(s) { return .github(r) }
    return .file(path: s)
}

@MainActor
func loadKeymap(_ spec: String) async throws -> Keymap {
    let (bundle, src) = try await KeymapFetcher.fetch(source(from: spec))
    let doc = try ZMK.parse(bundle.keymap, headers: bundle.headers)
    let layout = await LayoutResolver.resolve(src, bundle: bundle, count: doc.bindingCount)
    if case .github(let r) = src { print("Source: \(r.slug)@\(r.branch ?? "?") \(r.path ?? "")") }
    let translator = KeyTranslator(sourceID: option("--input-source"))
    return KeymapBuilder(doc: doc, translator: translator).build(includeAll: args.contains("--all"), layout: layout)
}

@MainActor
func dump(_ km: Keymap, queries: [String]) {
    let g = km.geometry
    print("Keyboard layout: \(km.layoutName) · \(g.slots.count) keys · \(g.layout.summary)")
    print("Rows: \(g.rows), home row: \(g.homeRow), thumbs: \(g.slots.filter { $0.thumb != nil }.count)")
    if args.contains("--slots") {
        for s in g.slots {
            let f = s.finger.map { "\($0)" } ?? "-"
            print(String(format: "  %3d %@ row %@ %@ thumb %@ x %.2f y %.2f rot %.0f", s.pos, s.side == .left ? "L" : "R",
                         s.row.map(String.init) ?? "-", f, s.thumb.map { "\($0)/\(s.thumbCount)" } ?? "-", s.cx, s.cy, s.rot))
        }
    }
    for layer in km.layers {
        print("\n== \(layer.name) (layer \(layer.id))")
        func cell(_ s: Slot) -> String {
            let k = s.pos < layer.keys.count ? layer.keys[s.pos] : .none
            var t = k.kind == .trans ? "▽" : k.kind == .none ? "·" : k.label
            if let sh = k.shiftChar { t += "/" + sh }
            if let m = k.holdMod { t += "@" + m.glyph }
            return t.padding(toLength: 7, withPad: " ", startingAt: 0)
        }
        for row in 0..<g.rows {
            print(g.slots.filter { $0.row == row }.sorted { $0.cx < $1.cx }.map(cell).joined())
        }
        print("thumbs: " + g.slots.filter { $0.thumb != nil }.sorted { $0.cx < $1.cx }.map(cell).joined())
    }
    let index = SearchIndex(keymap: km)
    for q in queries {
        print("\n🔎 \(q)")
        for r in index.search(q).prefix(6) {
            let loc = r.item.locations[0]
            let alts = r.item.locations.dropFirst().map { km.shortSteps(for: $0) }.joined(separator: ", ")
            print("  \(r.item.symbol)  \(r.item.name): \(km.steps(for: loc))  [\(km.whereText(loc.pos))]" + (alts.isEmpty ? "" : "  also: \(alts)"))
        }
    }
}

@MainActor
func render(_ km: Keymap, to path: String) throws {
    CheatSheetView.staticRendering = true
    let model = AppModel()
    model.use(km)
    model.hotkeyText = "⌥⌘K"
    if let q = option("--query") { model.query = q }
    if let name = option("--layer"), let l = km.layers.first(where: { $0.name.lowercased().hasPrefix(name.lowercased()) }) {
        model.layerID = l.id
    }
    let background = Color(red: 0.13, green: 0.13, blue: 0.15)
    let view: AnyView
    if args.contains("--keyboard-only") {
        let u = CheatSheetView.unit(for: km.geometry)
        view = AnyView(KeyboardView(keymap: km, layerID: km.base.id, highlight: Highlight(), u: u)
            .padding(16).background(background).environment(\.colorScheme, .dark))
    } else {
        view = AnyView(CheatSheetView(model: model).environment(\.colorScheme, .dark).background(background))
    }
    let renderer = ImageRenderer(content: view)
    renderer.scale = Double(option("--scale") ?? "2") ?? 2
    guard let tiff = renderer.nsImage?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: URL(fileURLWithPath: path))
    print("Rendered \(path)")
}

if let spec = option("--dump") ?? option("--render") {
    Task { @MainActor in
        do {
            let km = try await loadKeymap(spec)
            if args.contains("--render") {
                guard let i = args.firstIndex(of: "--render"), i + 2 < args.count else { throw CocoaError(.fileWriteInvalidFileName) }
                try render(km, to: args[i + 2])
            } else {
                let i = args.firstIndex(of: "--dump")!
                dump(km, queries: Array(args.dropFirst(i + 2)).filter { !$0.hasPrefix("--") })
            }
            exit(0)
        } catch {
            print("Error: \(error.localizedDescription)")
            exit(1)
        }
    }
    RunLoop.main.run()  // keeps the real main thread (SwiftUI rendering needs it)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
