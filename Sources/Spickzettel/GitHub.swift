import Foundation

/// A public GitHub repository, optionally narrowed down to a branch and a .keymap file.
struct GitHubRepo: Codable, Hashable {
    var owner: String
    var repo: String
    var branch: String?
    var path: String?

    var slug: String { "\(owner)/\(repo)" }

    /// Accepts `owner/repo`, github.com links (also …/tree/… and …/blob/…), raw links and git remotes.
    static func parse(_ input: String) -> GitHubRepo? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("git@github.com:") { s = "https://github.com/" + s.dropFirst("git@github.com:".count) }
        if s.hasSuffix(".git") { s = String(s.dropLast(4)) }
        for host in ["github.com/", "www.github.com/", "raw.githubusercontent.com/"] where s.hasPrefix(host) {
            s = "https://" + s
        }
        if s.contains("://") {
            guard let url = URL(string: s), let host = url.host?.lowercased() else { return nil }
            let parts = url.pathComponents.filter { $0 != "/" }
            if host == "raw.githubusercontent.com", parts.count >= 3 {
                var rest = Array(parts.dropFirst(2))
                if rest.count > 2, rest[0] == "refs", rest[1] == "heads" { rest.removeFirst(2) }
                var r = GitHubRepo(owner: parts[0], repo: parts[1], branch: rest.first)
                let p = rest.dropFirst().joined(separator: "/")
                if p.hasSuffix(".keymap") { r.path = p }
                return r
            }
            guard host == "github.com" || host == "www.github.com", parts.count >= 2 else { return nil }
            var r = GitHubRepo(owner: parts[0], repo: parts[1])
            if parts.count >= 4, parts[2] == "blob" || parts[2] == "tree" {
                r.branch = parts[3]
                let p = parts.dropFirst(4).joined(separator: "/")
                if p.hasSuffix(".keymap") { r.path = p }
            }
            return r
        }
        let comps = s.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let valid = comps.count == 2 && comps.allSatisfy {
            !$0.isEmpty && $0.range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil
        }
        return valid ? GitHubRepo(owner: comps[0], repo: comps[1]) : nil
    }
}

enum NetError: LocalizedError {
    case notFound(String)
    case rateLimited
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .notFound(let what): L("Not found (or private): %@", what)
        case .rateLimited: L("GitHub's rate limit was reached. Try again in a few minutes.")
        case .http(let code): L("GitHub answered with error %d.", code)
        }
    }
}

enum GitHub {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 15
        c.httpAdditionalHeaders = ["User-Agent": "Spickzettel"]
        return URLSession(configuration: c)
    }()

    static func get(_ url: URL, accept: String? = nil, what: String) async throws -> Data {
        var r = URLRequest(url: url)
        if let accept { r.setValue(accept, forHTTPHeaderField: "Accept") }
        let (data, response) = try await session.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200: return data
        case 404: throw NetError.notFound(what)
        case 403, 429: throw NetError.rateLimited
        default: throw NetError.http(code)
        }
    }

    private static func encode(_ path: String) -> String {
        path.split(separator: "/").map {
            String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? String($0)
        }.joined(separator: "/")
    }

    static func defaultBranch(_ owner: String, _ repo: String) async throws -> String {
        let url = URL(string: "https://api.github.com/repos/\(encode(owner))/\(encode(repo))")!
        let data = try await get(url, accept: "application/vnd.github+json", what: "\(owner)/\(repo)")
        struct Info: Decodable { let default_branch: String }
        return try JSONDecoder().decode(Info.self, from: data).default_branch
    }

    /// All file paths of a repository at `ref` (one API request).
    static func tree(_ owner: String, _ repo: String, ref: String) async throws -> [String] {
        let url = URL(string: "https://api.github.com/repos/\(encode(owner))/\(encode(repo))/git/trees/\(encode(ref))?recursive=1")!
        let data = try await get(url, accept: "application/vnd.github+json", what: "\(owner)/\(repo)@\(ref)")
        struct Tree: Decodable {
            struct Entry: Decodable { let path: String; let type: String }
            let tree: [Entry]
        }
        return try JSONDecoder().decode(Tree.self, from: data).tree.filter { $0.type == "blob" }.map(\.path)
    }

    /// raw.githubusercontent.com: no rate limit, but cached for about five minutes.
    static func raw(_ owner: String, _ repo: String, ref: String, path: String) async throws -> String {
        let url = URL(string: "https://raw.githubusercontent.com/\(encode(owner))/\(encode(repo))/\(encode(ref))/\(encode(path))")!
        let data = try await get(url, what: path)
        return String(decoding: data, as: UTF8.self)
    }

    /// The contents API is fresh right after a push; falls back to raw (e.g. when rate limited).
    static func fresh(_ owner: String, _ repo: String, ref: String, path: String) async throws -> String {
        let url = URL(string: "https://api.github.com/repos/\(encode(owner))/\(encode(repo))/contents/\(encode(path))?ref=\(encode(ref))")!
        if let data = try? await get(url, accept: "application/vnd.github.raw", what: path) {
            return String(decoding: data, as: UTF8.self)
        }
        return try await raw(owner, repo, ref: ref, path: path)
    }

    /// `.keymap` files of a repository, the most likely one first (config/ folder, short paths).
    static func keymaps(in paths: [String]) -> [String] {
        paths.filter { $0.hasSuffix(".keymap") && !$0.hasPrefix(".") }
            .sorted {
                let a = ($0.hasPrefix("config/") ? 0 : 1, $0.split(separator: "/").count, $0)
                let b = ($1.hasPrefix("config/") ? 0 : 1, $1.split(separator: "/").count, $1)
                return a < b
            }
    }
}

/// Resolves `../` and `./` in a path relative to a repository root.
func normalizePath(_ path: String) -> String {
    var out: [Substring] = []
    for part in path.split(separator: "/") {
        if part == "." || part.isEmpty { continue }
        if part == ".." { if !out.isEmpty { out.removeLast() } } else { out.append(part) }
    }
    return out.joined(separator: "/")
}

func directory(of path: String) -> String {
    guard let i = path.lastIndex(of: "/") else { return "" }
    return String(path[..<i])
}
