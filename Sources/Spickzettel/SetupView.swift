import AppKit
import Observation
import SwiftUI

/// "Where is your keymap?" – GitHub repository, local file or the bundled example.
@MainActor
@Observable
final class SetupModel {
    enum Kind: Hashable { case github, file, example }

    var kind: Kind
    var input = ""
    var looking = false
    var error: String?
    var repo: GitHubRepo?
    var keymaps: [String] = []
    var chosenPath = ""
    var filePath: String?

    @ObservationIgnored private var lookupTask: Task<Void, Never>?

    init(current: KeymapSource?) {
        switch current {
        case .github(let r):
            kind = .github
            input = r.slug
            repo = r
            keymaps = r.path.map { [$0] } ?? []
            chosenPath = r.path ?? ""
        case .file(let p):
            kind = .file
            filePath = p
        case .example:
            kind = .example
        case nil:
            kind = .github
        }
    }

    var result: KeymapSource? {
        switch kind {
        case .github:
            guard var r = repo, !chosenPath.isEmpty else { return nil }
            r.path = chosenPath
            return .github(r)
        case .file: return filePath.map { .file(path: $0) }
        case .example: return .example
        }
    }

    func inputChanged() {
        if repo?.slug != GitHubRepo.parse(input)?.slug {
            repo = nil
            keymaps = []
            chosenPath = ""
        }
        error = nil
    }

    func lookUp() {
        guard let parsed = GitHubRepo.parse(input) else {
            error = L("That doesn't look like a GitHub repository. Use “owner/repo” or a github.com link.")
            return
        }
        lookupTask?.cancel()
        looking = true
        error = nil
        lookupTask = Task { [weak self] in
            do {
                let (r, keymaps) = try await KeymapFetcher.complete(parsed)
                guard let self, !Task.isCancelled else { return }
                self.repo = r
                self.keymaps = keymaps
                self.chosenPath = r.path ?? keymaps.first ?? ""
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.error = (error as? LocalizedError)?.errorDescription ?? L("Network error: %@", error.localizedDescription)
            }
            self?.looking = false
        }
    }

    func chooseFile() {
        let p = NSOpenPanel()
        p.title = L("Choose ZMK Keymap")
        p.message = L("Choose your .keymap file (e.g. config/corne.keymap in your zmk-config folder).")
        p.allowsMultipleSelection = false
        p.canChooseDirectories = false
        if p.runModal() == .OK, let url = p.url { filePath = url.path }
    }
}

struct SetupView: View {
    @Bindable var model: SetupModel
    let onDone: (KeymapSource?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Where is your ZMK keymap?")).font(.title2.weight(.semibold))
                Text(L("Spickzettel reads your .keymap and shows which key types which character – translated with your current macOS keyboard layout."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Picker("", selection: $model.kind) {
                Text(L("GitHub repository")).tag(SetupModel.Kind.github)
                Text(L("Local file")).tag(SetupModel.Kind.file)
                Text(L("Example")).tag(SetupModel.Kind.example)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                switch model.kind {
                case .github: github
                case .file: file
                case .example: example
                }
            }
            .frame(minHeight: 120, alignment: .top)

            HStack {
                Spacer()
                Button(L("Cancel")) { onDone(nil) }
                    .keyboardShortcut(.cancelAction)
                Button(L("Use This Keymap")) { onDone(model.result) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.result == nil)
            }
        }
        .padding(22)
        .frame(width: 520)
    }

    private var github: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField(L("owner/zmk-config or a github.com link"), text: $model.input)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.lookUp() }
                    .onChange(of: model.input) { model.inputChanged() }
                Button(L("Look Up")) { model.lookUp() }
                    .disabled(model.input.trimmingCharacters(in: .whitespaces).isEmpty || model.looking)
            }
            if model.looking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("Looking up …")).foregroundStyle(.secondary)
                }
            } else if let e = model.error {
                Label(e, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let r = model.repo, !model.keymaps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label(L("Found in %@ (branch %@)", r.slug, r.branch ?? "?"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    if model.keymaps.count > 1 {
                        Picker(L("Keymap file"), selection: $model.chosenPath) {
                            ForEach(model.keymaps, id: \.self) { Text($0).tag($0) }
                        }
                    } else {
                        Text(model.chosenPath).font(.system(.body, design: .monospaced))
                    }
                }
            }
            Text(L("Public repositories only. Spickzettel checks for changes when you open it (at most every 10 minutes) and once an hour. It also finds your keyboard's shape via build.yaml."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var file: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(L("Choose .keymap File …")) { model.chooseFile() }
                Text(model.filePath.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? L("No file chosen"))
                    .foregroundStyle(model.filePath == nil ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(L("The file is read again every time you open the cheat sheet. If it sits in your zmk-config folder, Spickzettel also finds your keyboard's shape via build.yaml."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var example: some View {
        Text(L("A Silakka54 keymap (Lily58 matrix, German macOS layout in mind) to try things out."))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Window controller for the setup view.
@MainActor
final class SetupWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model: SetupModel
    private let onDone: (KeymapSource?) -> Void
    private var finished = false

    init(current: KeymapSource?, repo: String? = nil, onDone: @escaping (KeymapSource?) -> Void) {
        self.onDone = onDone
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        model = SetupModel(current: current)
        super.init()
        window.title = L("Keymap Source")
        window.isReleasedWhenClosed = false
        window.delegate = self
        prefill(repo)
        window.contentViewController = NSHostingController(rootView: SetupView(model: model) { [weak self] result in
            self?.finish(result)
        })
    }

    func prefill(_ repo: String?) {
        guard let repo, !repo.isEmpty else { return }
        model.kind = .github
        model.input = repo
        model.lookUp()
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { finish(nil) }

    private func finish(_ result: KeymapSource?) {
        guard !finished else { return }
        finished = true
        window.close()
        onDone(result)
    }
}
