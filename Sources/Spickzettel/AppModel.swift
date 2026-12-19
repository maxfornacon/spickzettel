import AppKit
import Observation

struct Highlight {
    var targets: Set<Int> = []
    var activator: Int?
    var shiftKeys: Set<Int> = []
}

/// A physical layout remembered for one keymap source (or the fact that none was found).
private struct LayoutCacheEntry: Codable {
    let count: Int
    let layout: PhysicalLayout?
    let date: Date
}

@MainActor
@Observable
final class AppModel {
    var keymap: Keymap?
    var query = "" {
        didSet { if query != oldValue { runSearch() } }
    }
    var results: [SearchResult] = []
    var selected = 0
    var layerID = 0
    var status = L("Loading keymap …")
    var errorText: String?
    var focusTick = 0
    var hotkeyText = ""
    var helpKeysText = ""
    /// nil until the user picked a source; the example keymap is shown meanwhile.
    private(set) var source: KeymapSource? = KeymapSource.load()
    var showAllLayers = UserDefaults.standard.bool(forKey: "showAllLayers") {
        didSet {
            UserDefaults.standard.set(showAllLayers, forKey: "showAllLayers")
            rebuild()
        }
    }

    /// Called whenever a (new) keymap was loaded, e.g. to register its help keys.
    @ObservationIgnored var onKeymapChange: ((Keymap) -> Void)?
    @ObservationIgnored private var index: SearchIndex?
    @ObservationIgnored private var bundle: KeymapBundle?
    @ObservationIgnored private var layout: PhysicalLayout?
    @ObservationIgnored private var bindingCount = 0
    @ObservationIgnored private var layoutID = ""
    @ObservationIgnored private var lastFetch: Date?
    @ObservationIgnored private var fetching = false
    @ObservationIgnored private var resolvingLayout = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var generation = 0

    var effectiveSource: KeymapSource { source ?? .example }
    var isConfigured: Bool { source != nil }

    private var bundleCacheName: String { "keymap-\(effectiveSource.id).json" }
    private var layoutCacheName: String { "layout-\(effectiveSource.id).json" }

    // MARK: Loading

    func start() {
        loadFromCache()
        reload(force: true)
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload(force: false) }
        }
    }

    private func loadFromCache() {
        bundle = nil
        layout = nil
        keymap = nil
        if case .github = effectiveSource, let b = Cache.read(KeymapBundle.self, bundleCacheName) {
            bundle = b
            status = L("GitHub · as of %@", Formatting.time(b.date, withDay: true))
        }
        if let entry = Cache.read(LayoutCacheEntry.self, layoutCacheName) { layout = entry.layout }
        rebuild()
    }

    /// `force` skips the 10-minute throttle; `refreshLayout` also looks for the physical layout again.
    func reload(force: Bool, refreshLayout: Bool = false) {
        let src = effectiveSource
        if case .github = src, !force, let last = lastFetch, Date().timeIntervalSince(last) < 600 { return }
        guard !fetching else { return }
        fetching = true
        let gen = generation
        Task { [weak self] in
            let result: Result<(KeymapBundle, KeymapSource), Error>
            do { result = .success(try await KeymapFetcher.fetch(src)) } catch { result = .failure(error) }
            guard let self, gen == self.generation else { return }
            self.fetching = false
            switch result {
            case .success(let (b, completed)):
                self.lastFetch = Date()
                if completed != src, self.source != nil { self.source = completed; completed.save() }
                self.bundle = b
                switch completed {
                case .github:
                    Cache.write(b, self.bundleCacheName)
                    self.status = L("GitHub · updated %@", Formatting.time(b.date, withDay: false))
                case .file(let p): self.status = L("File · %@", (p as NSString).lastPathComponent)
                case .example: self.status = L("Example keymap")
                }
                self.errorText = nil
                self.rebuild()
                self.ensureLayout(refresh: refreshLayout)
            case .failure(let error):
                if self.bundle != nil, case .github = src {
                    self.status = L("GitHub unreachable · showing saved copy")
                } else {
                    self.errorText = error.localizedDescription
                }
            }
        }
    }

    /// Looks for the keyboard's physical layout unless a fitting one is cached (refreshed weekly).
    private func ensureLayout(refresh: Bool) {
        guard let b = bundle, bindingCount > 0 else { return }
        if !refresh, let entry = Cache.read(LayoutCacheEntry.self, layoutCacheName), entry.count == bindingCount,
           Date().timeIntervalSince(entry.date) < 7 * 86400 {
            return
        }
        guard !resolvingLayout else { return }
        resolvingLayout = true
        let src = effectiveSource, count = bindingCount, gen = generation
        Task { [weak self] in
            let found = await LayoutResolver.resolve(src, bundle: b, count: count)
            guard let self, gen == self.generation else { return }
            self.resolvingLayout = false
            Cache.write(LayoutCacheEntry(count: count, layout: found, date: Date()), self.layoutCacheName)
            if found != self.layout {
                self.layout = found
                self.rebuild()
            }
        }
    }

    func setSource(_ s: KeymapSource) {
        source = s
        s.save()
        generation += 1
        fetching = false
        resolvingLayout = false
        lastFetch = nil
        loadFromCache()
        reload(force: true)
    }

    private func rebuild() {
        guard let b = bundle ?? (effectiveSource == .example ? exampleBundle() : nil) else {
            keymap = nil
            return
        }
        bundle = b
        do {
            let doc = try ZMK.parse(b.keymap, headers: b.headers)
            bindingCount = doc.bindingCount
            let tr = KeyTranslator()
            let km = KeymapBuilder(doc: doc, translator: tr).build(includeAll: showAllLayers, layout: layout)
            keymap = km
            index = SearchIndex(keymap: km)
            layoutID = tr.layoutID
            if km.layer(layerID) == nil { layerID = defaultLayerID }
            runSearch()
            onKeymapChange?(km)
        } catch {
            errorText = L("Can't read keymap: %@", error.localizedDescription)
        }
    }

    /// For `--render`: show an already built keymap.
    func use(_ km: Keymap) {
        keymap = km
        index = SearchIndex(keymap: km)
        layerID = defaultLayerID
        status = L("Example keymap")
        runSearch()
    }

    private func exampleBundle() -> KeymapBundle? {
        AppPaths.resource("example", "keymap").map { KeymapBundle(keymap: $0, headers: [], date: Date()) }
    }

    var layoutSummary: String { keymap?.geometry.layout.summary ?? "" }

    // MARK: Panel state

    var defaultLayerID: Int {
        guard let km = keymap else { return 0 }
        if let sym = km.layers.first(where: { $0.name.lowercased().contains("sym") }) { return sym.id }
        return km.layers.count > 1 ? km.layers[1].id : km.base.id
    }

    func prepareForShow(query q: String?, layer: String? = nil, layerID forced: Int? = nil) {
        if KeyTranslator.currentLayoutID() != layoutID {
            rebuild()  // the macOS keyboard layout changed (e.g. German -> US)
        }
        switch effectiveSource {
        case .github: reload(force: false)
        case .file: reload(force: true)
        case .example: break
        }
        layerID = defaultLayerID
        let newQuery = q ?? ""
        if query == newQuery { runSearch() } else { query = newQuery }
        if let layer, let km = keymap,
           let l = km.layers.first(where: { $0.name.lowercased().hasPrefix(layer.lowercased()) }) {
            layerID = l.id
        }
        if let forced, keymap?.layer(forced) != nil { layerID = forced }
        focusTick += 1
    }

    private func runSearch() {
        results = index?.search(query) ?? []
        selected = 0
        follow()
    }

    private func follow() {
        guard results.indices.contains(selected), let first = results[selected].item.locations.first else { return }
        layerID = first.layer
    }

    func moveSelection(_ d: Int) {
        guard !results.isEmpty else { return }
        selected = max(0, min(results.count - 1, selected + d))
        follow()
    }

    func select(_ i: Int) {
        guard results.indices.contains(i) else { return }
        selected = i
        follow()
    }

    func cycleLayer(_ d: Int) {
        guard let km = keymap, !km.layers.isEmpty else { return }
        let i = km.layers.firstIndex { $0.id == layerID } ?? 0
        layerID = km.layers[(i + d + km.layers.count) % km.layers.count].id
    }

    func selectLayer(at i: Int) {
        guard let km = keymap, km.layers.indices.contains(i) else { return }
        layerID = km.layers[i].id
    }

    var selectedItem: SearchItem? {
        guard !query.isEmpty, results.indices.contains(selected) else { return nil }
        return results[selected].item
    }

    /// Copies the selected character. Returns true if something was copied.
    func copySelected() -> Bool {
        guard let it = selectedItem, it.isCopyable else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(it.raw, forType: .string)
        return true
    }

    var highlight: Highlight {
        guard let km = keymap else { return Highlight() }
        var h = Highlight()
        if layerID != km.base.id { h.activator = km.activator(for: layerID) }
        if let it = selectedItem {
            let locs = it.locations.filter { $0.layer == layerID }
            h.targets = Set(locs.map(\.pos))
            if let s = locs.first(where: \.shift) {
                h.shiftKeys = Set(km.shiftKeys(layerID: layerID, oppositeTo: s.pos).prefix(1))
            }
        }
        return h
    }
}
