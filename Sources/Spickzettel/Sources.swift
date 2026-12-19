import Foundation

// Where the keymap comes from, how it is fetched, and how the physical layout
// of the keyboard is found (your repository → ZMK modules → ZMK itself).

enum KeymapSource: Codable, Equatable {
    case example
    case file(path: String)
    case github(GitHubRepo)

    /// Stable id, used for cache file names.
    var id: String {
        let raw: String = switch self {
        case .example: "example"
        case .file(let p): "file-" + p
        case .github(let r): "gh-\(r.owner)-\(r.repo)-\(r.branch ?? "")-\(r.path ?? "")"
        }
        return String(raw.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }.suffix(120))
    }

    var title: String {
        switch self {
        case .example: L("Example keymap")
        case .file(let p): (p as NSString).abbreviatingWithTildeInPath
        case .github(let r): r.path.map { "\(r.slug) · \($0)" } ?? r.slug
        }
    }

    private static let key = "keymapSource"

    static func load() -> KeymapSource? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(KeymapSource.self, from: data)
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

/// A keymap plus the files it includes with `#include "…"` (e.g. locale headers).
struct KeymapBundle: Codable {
    var keymap: String
    var headers: [String]
    var date: Date
}

enum AppPaths {
    static var support: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Spickzettel", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func cache(_ name: String) -> URL { support.appendingPathComponent(name) }

    /// Bundled resource; when run from `swift run` it is read from ./Resources.
    static func resource(_ name: String, _ ext: String) -> String? {
        let url = Bundle.main.url(forResource: name, withExtension: ext)
            ?? URL(fileURLWithPath: "Resources/\(name).\(ext)")
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

enum Cache {
    static func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let data = try? Data(contentsOf: AppPaths.cache(name)) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(T.self, from: data)
    }

    static func write<T: Encodable>(_ value: T, _ name: String) {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        if let data = try? e.encode(value) { try? data.write(to: AppPaths.cache(name), options: .atomic) }
    }
}

// MARK: - Fetching the keymap

enum KeymapFetcher {
    enum Failure: LocalizedError {
        case noKeymapFound(String)
        case missingExample

        var errorDescription: String? {
            switch self {
            case .noKeymapFound(let repo): L("No .keymap file found in %@.", repo)
            case .missingExample: L("The example keymap is missing from the app.")
            }
        }
    }

    /// Fills in branch and keymap path if they are missing.
    static func complete(_ r: GitHubRepo) async throws -> (repo: GitHubRepo, keymaps: [String]) {
        var r = r
        if r.branch == nil { r.branch = try await GitHub.defaultBranch(r.owner, r.repo) }
        let paths = try await GitHub.tree(r.owner, r.repo, ref: r.branch!)
        let keymaps = GitHub.keymaps(in: paths)
        guard !keymaps.isEmpty else { throw Failure.noKeymapFound(r.slug) }
        if r.path == nil || !keymaps.contains(r.path!) { r.path = keymaps[0] }
        return (r, keymaps)
    }

    /// Fetches the keymap. Returns the source too, because a GitHub source gets completed on the way.
    static func fetch(_ source: KeymapSource) async throws -> (KeymapBundle, KeymapSource) {
        switch source {
        case .example:
            guard let text = AppPaths.resource("example", "keymap") else { throw Failure.missingExample }
            return (KeymapBundle(keymap: text, headers: [], date: Date()), source)
        case .file(let path):
            let text = try String(contentsOfFile: path, encoding: .utf8)
            let dir = (path as NSString).deletingLastPathComponent
            let headers = ZMK.localIncludes(text).compactMap {
                try? String(contentsOfFile: (dir as NSString).appendingPathComponent($0), encoding: .utf8)
            }
            return (KeymapBundle(keymap: text, headers: headers, date: Date()), source)
        case .github(var r):
            if r.branch == nil || r.path == nil { r = try await complete(r).repo }
            let ref = r.branch!, path = r.path!
            let text = try await GitHub.fresh(r.owner, r.repo, ref: ref, path: path)
            var headers: [String] = []
            for inc in ZMK.localIncludes(text) {
                let p = normalizePath(directory(of: path) + "/" + inc)
                if let h = try? await GitHub.raw(r.owner, r.repo, ref: ref, path: p) { headers.append(h) }
            }
            return (KeymapBundle(keymap: text, headers: headers, date: Date()), .github(r))
        }
    }
}

// MARK: - Finding the physical layout

/// Files of a repository, read on demand.
protocol RepoFiles: AnyObject {
    var paths: [String] { get }
    func read(_ path: String) async -> String?
}

final class GitHubFiles: RepoFiles {
    let owner: String, repo: String, ref: String
    let paths: [String]

    init(owner: String, repo: String, ref: String, paths: [String]) {
        self.owner = owner
        self.repo = repo
        self.ref = ref
        self.paths = paths
    }

    func read(_ path: String) async -> String? { try? await GitHub.raw(owner, repo, ref: ref, path: path) }
}

final class LocalFiles: RepoFiles {
    let root: URL
    let paths: [String]

    /// The repository root is the folder with build.yaml above the keymap (or the keymap's folder).
    init(keymapPath: String) {
        let fm = FileManager.default
        var dir = URL(fileURLWithPath: keymapPath).deletingLastPathComponent()
        var root = dir.lastPathComponent == "config" ? dir.deletingLastPathComponent() : dir
        for _ in 0..<3 {
            if fm.fileExists(atPath: dir.appendingPathComponent("build.yaml").path) { root = dir; break }
            dir = dir.deletingLastPathComponent()
        }
        self.root = root
        var found: [String] = []
        if let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey],
                                 options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let url as URL in e {
                if ["build", "node_modules", "zephyr", "modules"].contains(url.lastPathComponent) { e.skipDescendants(); continue }
                let p = url.path.replacingOccurrences(of: root.path + "/", with: "")
                if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { found.append(p) }
                if found.count > 4000 { break }
            }
        }
        paths = found
    }

    func relative(_ path: String) -> String { path.replacingOccurrences(of: root.path + "/", with: "") }

    func read(_ path: String) async -> String? {
        try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}

enum LayoutResolver {
    /// Collects physical layouts that fit the keymap: the same number of keys, or (if the
    /// layout is explicitly chosen) up to two keys fewer, e.g. bindings for an encoder.
    struct Collector {
        let count: Int
        var found: [(layout: PhysicalLayout, label: String?, exact: Bool)] = []
        var chosen: Set<String> = []

        mutating func add(_ scan: DTSScan, name: String, origin: PhysicalLayout.Origin) {
            chosen.formUnion(scan.chosen)
            for l in scan.layouts where l.keys.count <= count && l.keys.count >= count - 2 {
                var n = name
                if let d = l.displayName, !d.isEmpty, d.lowercased() != "default" { n += " · " + d }
                let keys: [PhysicalKey?] = l.keys + Array(repeating: nil, count: count - l.keys.count)
                found.append((PhysicalLayout(name: n, origin: origin, keys: keys), l.label, l.keys.count == count))
            }
        }

        var best: PhysicalLayout? {
            let isChosen = { (f: (layout: PhysicalLayout, label: String?, exact: Bool)) in f.label.map(chosen.contains) ?? false }
            return (found.first { isChosen($0) && $0.exact } ?? found.first { isChosen($0) } ?? found.first { $0.exact })?.layout
        }
    }

    static func resolve(_ source: KeymapSource, bundle: KeymapBundle, count: Int) async -> PhysicalLayout? {
        var c = Collector(count: count)
        c.add(ZMK.scanLayouts(bundle.keymap), name: L("from the keymap"), origin: .keymap)
        if c.best != nil { return c.best }
        switch source {
        case .example:
            if let t = AppPaths.resource("example-layout", "dtsi") { c.add(ZMK.scanLayouts(t), name: "Lily58", origin: .bundled) }
        case .file(let path):
            let repo = LocalFiles(keymapPath: path)
            await search(repo, keymapPath: repo.relative(path), into: &c)
        case .github(let r):
            guard let ref = r.branch, let paths = try? await GitHub.tree(r.owner, r.repo, ref: ref) else { return nil }
            await search(GitHubFiles(owner: r.owner, repo: r.repo, ref: ref, paths: paths), keymapPath: r.path ?? "", into: &c)
        }
        return c.best
    }

    private static func isDTS(_ p: String) -> Bool {
        p.hasSuffix(".dtsi") || p.hasSuffix(".overlay") || p.hasSuffix(".dts")
    }

    /// Files directly inside a `boards/…/<name>/` folder.
    static func boardFiles(named name: String, in paths: [String]) -> [String] {
        paths.filter { p in
            let comps = p.split(separator: "/")
            return isDTS(p) && comps.count >= 2 && comps.contains("boards") && comps[comps.count - 2] == name
        }
    }

    private static func search(_ repo: RepoFiles, keymapPath: String, into c: inout Collector) async {
        let buildPath = repo.paths.contains("build.yaml") ? "build.yaml" : repo.paths.first { $0.hasSuffix("build.yaml") }
        var names = BuildConfig.keyboardNames(buildPath != nil ? await repo.read(buildPath!) ?? "" : "")
        // config/corne.keymap is named after its shield
        let stem = ((keymapPath as NSString).lastPathComponent as NSString).deletingPathExtension
        for v in BuildConfig.variants(stem) where !names.contains(v) { names.append(v) }

        let westPath = repo.paths.first { $0 == "config/west.yml" } ?? repo.paths.first { $0.hasSuffix("west.yml") }
        let west = West.parse(westPath != nil ? await repo.read(westPath!) ?? "" : "")
        let zmkRev = west.zmkRevision ?? "main"

        // 1. Your own repository (custom shields and boards)
        let own = repo.paths.filter { p in isDTS(p) && p.contains("boards/") && names.contains { p.contains($0) } }
        for p in own.prefix(12) {
            await collect(p, in: repo, zmkRev: zmkRev, name: boardName(p), origin: .repo, into: &c)
        }
        if c.best != nil { return }

        // 2. ZMK modules listed in west.yml (keyboards that live outside ZMK)
        for m in west.modules.prefix(4) {
            guard let paths = try? await GitHub.tree(m.owner, m.repo, ref: m.revision) else { continue }
            let files = GitHubFiles(owner: m.owner, repo: m.repo, ref: m.revision, paths: paths)
            for name in names {
                for p in boardFiles(named: name, in: paths) {
                    await collect(p, in: files, zmkRev: zmkRev, name: name, origin: .module, into: &c)
                }
            }
            if c.best != nil { return }
        }

        // 3. ZMK itself
        guard let zmk = await ZMKRepo.files(revision: zmkRev) else { return }
        for name in names {
            for p in boardFiles(named: name, in: zmk.paths) {
                await collect(p, in: zmk, zmkRev: zmkRev, name: name, origin: .zmk, into: &c)
            }
            if c.best != nil { return }
        }
    }

    private static func boardName(_ path: String) -> String {
        let comps = path.split(separator: "/")
        return comps.count >= 2 ? String(comps[comps.count - 2]) : path
    }

    /// Reads one devicetree file and the files it includes (layouts are often in an include).
    private static func collect(_ path: String, in repo: RepoFiles, zmkRev: String, name: String,
                                origin: PhysicalLayout.Origin, into c: inout Collector, depth: Int = 0) async {
        guard depth < 4, let text = await repo.read(path) else { return }
        let scan = ZMK.scanLayouts(text)
        c.add(scan, name: name, origin: origin)
        for inc in scan.includes {
            if inc.angle {
                guard inc.path.hasPrefix("layouts/") else { continue }
                let local = "dts/" + inc.path
                if repo.paths.contains(local) {
                    await collect(local, in: repo, zmkRev: zmkRev, name: name, origin: origin, into: &c, depth: depth + 1)
                } else {
                    let zmk = GitHubFiles(owner: "zmkfirmware", repo: "zmk", ref: zmkRev, paths: [])
                    await collect("app/dts/" + inc.path, in: zmk, zmkRev: zmkRev, name: name, origin: origin,
                                  into: &c, depth: depth + 1)
                }
            } else {
                let p = normalizePath(directory(of: path) + "/" + inc.path)
                await collect(p, in: repo, zmkRev: zmkRev, name: name, origin: origin, into: &c, depth: depth + 1)
            }
        }
    }
}

/// The ZMK repository's file list, cached for a week (it's one large API request).
enum ZMKRepo {
    private struct Stored: Codable {
        let date: Date
        let paths: [String]
    }

    @MainActor private static var memory: [String: GitHubFiles] = [:]

    static func files(revision: String) async -> GitHubFiles? {
        if let m = await MainActor.run(body: { memory[revision] }) { return m }
        let name = "zmk-tree-\(revision.replacingOccurrences(of: "/", with: "_")).json"
        var paths: [String]?
        if let s = Cache.read(Stored.self, name), Date().timeIntervalSince(s.date) < 7 * 86400 {
            paths = s.paths
        } else if let fetched = try? await GitHub.tree("zmkfirmware", "zmk", ref: revision) {
            // Only what layout lookups need
            paths = fetched.filter { $0.hasPrefix("app/boards/") || $0.hasPrefix("app/dts/layouts/") }
            Cache.write(Stored(date: Date(), paths: paths!), name)
        }
        guard let paths else { return nil }
        let f = GitHubFiles(owner: "zmkfirmware", repo: "zmk", ref: revision, paths: paths)
        await MainActor.run { memory[revision] = f }
        return f
    }
}

// MARK: - build.yaml and west.yml

enum BuildConfig {
    private static let skip = ["settings_reset", "nice_view", "nice_view_adapter", "nice_oled", "studio"]

    /// Keyboard names from a zmk-config build.yaml: the shields, or the board when there is no shield.
    static func keyboardNames(_ yaml: String) -> [String] {
        var entries: [[String: String]] = []
        var current: [String: String]?
        var topBoards: [String] = [], topShields: [String] = []
        var listKey: String?
        for raw in yaml.components(separatedBy: .newlines) {
            let line = raw.components(separatedBy: "#").first ?? ""
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t == "---" { continue }
            let indent = line.prefix { $0 == " " }.count
            if t.hasPrefix("- ") {
                let item = String(t.dropFirst(2))
                if case let (k, v)? = keyValue(item) {
                    if let c = current { entries.append(c) }
                    current = [k: v]
                } else if listKey == "board" {
                    topBoards.append(unquote(item))
                } else if listKey == "shield" {
                    topShields.append(unquote(item))
                }
                continue
            }
            guard case let (k, v)? = keyValue(t) else { continue }
            if indent == 0 {
                if let c = current { entries.append(c) }
                current = nil
                listKey = v.isEmpty ? k : nil
                if k == "board" { topBoards += list(v) }
                if k == "shield" { topShields += list(v) }
            } else if current != nil {
                current![k] = v
            }
        }
        if let c = current { entries.append(c) }

        var tokens: [String] = []
        for e in entries {
            if let s = e["shield"], !s.isEmpty { tokens += s.split(separator: " ").map(String.init) } else if let b = e["board"] { tokens.append(b) }
        }
        tokens += topShields.isEmpty ? topBoards : topShields.flatMap { $0.split(separator: " ").map(String.init) }

        var out: [String] = []
        for t in tokens where !skip.contains(where: { t.hasPrefix($0) }) {
            for v in variants(t) where !out.contains(v) { out.append(v) }
        }
        return out
    }

    /// corne_left -> corne_left, corne · kyria_rev3_left -> …, kyria_rev3, kyria
    static func variants(_ t: String) -> [String] {
        let side = t.replacingOccurrences(of: #"_(left|right|lh|rh|central|peripheral|dongle)$"#, with: "", options: .regularExpression)
        let version = side.replacingOccurrences(of: #"_(v\d+|rev\d+)$"#, with: "", options: .regularExpression)
        var out: [String] = []
        for v in [t, side, version] where !v.isEmpty && !out.contains(v) { out.append(v) }
        return out
    }

    static func keyValue(_ s: String) -> (String, String)? {
        guard let r = s.range(of: ":") else { return nil }
        let k = s[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
        guard !k.isEmpty, !k.contains(" ") else { return nil }
        return (k, unquote(String(s[r.upperBound...])))
    }

    static func unquote(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }

    static func list(_ v: String) -> [String] {
        let t = v.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("[") else { return t.isEmpty ? [] : [t] }
        return t.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).split(separator: ",").map { unquote(String($0)) }
    }
}

struct West {
    var zmkRevision: String?
    var modules: [(owner: String, repo: String, revision: String)] = []

    static func parse(_ yaml: String) -> West {
        var remotes: [String: String] = [:]
        var projects: [[String: String]] = []
        var section = ""
        var current: [String: String]?
        func flush() {
            guard let c = current else { return }
            if section == "remotes", let n = c["name"], let u = c["url-base"] { remotes[n] = u }
            if section == "projects" { projects.append(c) }
            current = nil
        }
        for raw in yaml.components(separatedBy: .newlines) {
            let t = (raw.components(separatedBy: "#").first ?? "").trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            if t == "remotes:" || t == "projects:" || t == "self:" || t == "manifest:" {
                flush()
                section = String(t.dropLast())
                continue
            }
            if t.hasPrefix("- ") {
                flush()
                current = [:]
                if case let (k, v)? = BuildConfig.keyValue(String(t.dropFirst(2))) { current![k] = v }
            } else if case let (k, v)? = BuildConfig.keyValue(t), current != nil {
                current![k] = v
            }
        }
        flush()

        var west = West()
        for p in projects {
            guard let name = p["name"] else { continue }
            let url = p["url"] ?? p["remote"].flatMap { remotes[$0] }.map { "\($0)/\(p["repo-path"] ?? name)" } ?? ""
            let rev = p["revision"] ?? "main"
            if name == "zmk" || url.hasSuffix("zmkfirmware/zmk") {
                west.zmkRevision = rev
            } else if let r = GitHubRepo.parse(url) {
                west.modules.append((r.owner, r.repo, rev))
            }
        }
        return west
    }
}
