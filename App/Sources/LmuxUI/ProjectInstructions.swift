import AppKit
import SwiftUI
import LmuxTokens

private typealias T = LmuxTokens

// One shared file per project: AGENTS.md. Codex, Antigravity, Copilot, Cursor, OpenCode, Kimi and
// MiniMax read it as it is. Claude Code, Gemini CLI and Qwen Code read their own file (CLAUDE.md,
// GEMINI.md, QWEN.md), so that file gets one line, `@AGENTS.md`, which they all expand. Nothing is
// copied: editing AGENTS.md is enough, and what the window shows comes from the files on disk, so
// there is no state to go stale.

struct InstructionSync {
    enum State: Equatable {
        /// The agent reads AGENTS.md as it is.
        case reads
        /// Its own file points at AGENTS.md (an `@AGENTS.md` line, or the same file by a link).
        case linked
        /// Its own file does not exist yet.
        case missing
        /// Its own file has instructions of its own and no `@AGENTS.md`.
        case unlinked
        /// A link to somewhere else, or a file too big or unreadable: never touched.
        case blocked
    }

    static let shared = "AGENTS.md"
    static let link = "@AGENTS.md"
    /// The agents that do not read AGENTS.md, and the file each reads instead.
    static let linkFiles = ["claude": "CLAUDE.md", "gemini": "GEMINI.md", "qwen": "QWEN.md"]
    static let maxBytes = 256 * 1024

    let root: URL

    private func url(_ name: String) -> URL { root.appendingPathComponent(name) }
    private func isLink(_ u: URL) -> Bool { (try? u.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true }
    private func read(_ u: URL) -> String? {
        guard let data = try? Data(contentsOf: u), data.count <= Self.maxBytes else { return nil }
        return String(data: data, encoding: .utf8)
    }

    var hasShared: Bool { FileManager.default.fileExists(atPath: url(Self.shared).path) }

    /// Whether `text` already expands AGENTS.md (the import may sit anywhere in the file).
    static func imports(_ text: String) -> Bool {
        text.split(whereSeparator: \.isNewline).contains {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return line == link || line == "@./" + shared
        }
    }

    func state(for command: String) -> State {
        guard let name = Self.linkFiles[command] else { return .reads }
        let file = url(name)
        // The same file under both names (one is a link to the other): already shared, and an import
        // would make it expand itself.
        if hasShared, file.resolvingSymlinksInPath().path == url(Self.shared).resolvingSymlinksInPath().path { return .linked }
        if isLink(file) { return .blocked }
        guard FileManager.default.fileExists(atPath: file.path) else { return .missing }
        guard let text = read(file) else { return .blocked }
        return Self.imports(text) ? .linked : .unlinked
    }

    /// What syncing `commands` would do, in the order of `linkFiles`.
    func changes(for commands: [String]) -> [(command: String, file: String, creates: Bool)] {
        guard hasShared else { return [] }
        return commands.sorted().compactMap { c in
            guard let name = Self.linkFiles[c] else { return nil }
            switch state(for: c) {
            case .missing: return (c, name, true)
            case .unlinked: return (c, name, false)
            default: return nil
            }
        }
    }

    /// Create AGENTS.md when there is none. The starter only says what the file is for.
    @discardableResult
    func createShared(projectName: String) -> Bool {
        guard !hasShared else { return true }
        let text = "# \(projectName)\n\nInstructions shared by every agent in this project. Keep them short and specific.\n"
        return (try? text.write(to: url(Self.shared), atomically: true, encoding: .utf8)) != nil
    }

    /// Create the missing link files. Never edits a file that has content.
    func createMissing() {
        _ = apply(changes(for: Array(Self.linkFiles.keys)).filter(\.creates).map(\.command))
    }

    /// Write the link for each of `commands`: a new file is just the link; an existing one gets the link
    /// on top and keeps everything else. Returns the files that could not be written.
    @discardableResult
    func apply(_ commands: [String]) -> [String] {
        var failed: [String] = []
        for change in changes(for: commands) {
            let file = url(change.file)
            let body = change.creates ? "" : (read(file) ?? "")
            let text = Self.link + "\n" + (body.isEmpty ? "" : "\n" + body)
            do { try text.write(to: file, atomically: true, encoding: .utf8) } catch { failed.append(change.file) }
        }
        return failed
    }
}

// MARK: - Window

@MainActor @Observable
final class InstructionsModel {
    let controller: LmuxController
    let project: Project
    var hasShared = false
    var states: [String: InstructionSync.State] = [:]
    var picked: Set<String> = []
    var failure: String?
    var sharesInstructions: Bool { didSet { project.sharesInstructions = sharesInstructions; controller.scheduleSave() } }
    private var sync: InstructionSync { InstructionSync(root: URL(fileURLWithPath: project.path)) }

    init(_ controller: LmuxController, _ project: Project) {
        self.controller = controller
        self.project = project
        sharesInstructions = project.sharesInstructions
        refresh()
        picked = Set(todo.filter { controller.model.installedCommands?.contains($0.command) ?? true }.map(\.command))
    }

    var todo: [(command: String, file: String, creates: Bool)] { sync.changes(for: Array(InstructionSync.linkFiles.keys)) }

    func refresh() {
        let s = sync
        hasShared = s.hasShared
        states = Dictionary(uniqueKeysWithValues: AgentCLI.catalog.map { ($0.command, s.state(for: $0.command)) })
        picked.formIntersection(todo.map(\.command))
    }

    func create() {
        if !sync.createShared(projectName: project.name) { failure = "Could not create AGENTS.md." }
        refresh()
    }

    func open() { NSWorkspace.shared.open(URL(fileURLWithPath: project.path).appendingPathComponent(InstructionSync.shared)) }

    func syncSelected() {
        let failed = sync.apply(Array(picked))
        failure = failed.isEmpty ? nil : "Could not write " + failed.joined(separator: ", ")
        refresh()
    }
}

struct InstructionsView: View {
    @Bindable var model: InstructionsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Agent Instructions").font(.title3.weight(.semibold))
                Text(model.project.name).font(.callout).foregroundStyle(T.Colors.textSecondary.color)
            }
            shared
            Divider()
            VStack(spacing: 0) { ForEach(AgentCLI.catalog, id: \.command) { row($0) } }
            if let failure = model.failure { Text(failure).font(.callout).foregroundStyle(.red) }
            footer
        }
        .padding(20)
        .frame(width: 480)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in model.refresh() }
    }

    private var shared: some View {
        HStack {
            Image(systemName: "doc.text").foregroundStyle(T.Colors.accent.color)
            VStack(alignment: .leading, spacing: 2) {
                Text("AGENTS.md").font(.body.weight(.medium))
                Text(model.hasShared ? "The one file every agent in this project follows."
                     : "No shared file yet. Create it to give every agent the same instructions.")
                    .font(.callout).foregroundStyle(T.Colors.textSecondary.color)
            }
            Spacer()
            Button(model.hasShared ? "Open" : "Create AGENTS.md") { model.hasShared ? model.open() : model.create() }
        }
    }

    private func row(_ cli: AgentCLI) -> some View {
        let state = model.states[cli.command] ?? .reads
        let file = InstructionSync.linkFiles[cli.command]
        return HStack(spacing: 8) {
            if (state == .missing || state == .unlinked) && model.hasShared {
                Toggle("", isOn: Binding(get: { model.picked.contains(cli.command) },
                                         set: { if $0 { model.picked.insert(cli.command) } else { model.picked.remove(cli.command) } }))
                    .labelsHidden().toggleStyle(.checkbox).frame(width: 20)
            } else { Color.clear.frame(width: 20, height: 1) }
            AgentLogo(cli: cli.command)
            Text(cli.name)
            Spacer()
            Text(detail(state, file)).font(.callout).foregroundStyle(color(state))
        }
        .padding(.vertical, 5)
    }

    private func detail(_ state: InstructionSync.State, _ file: String?) -> String {
        switch state {
        case .reads: return "Reads AGENTS.md"
        case .linked: return "\(file ?? "") → AGENTS.md"
        case .missing: return "\(file ?? "") missing"
        case .unlinked: return "\(file ?? "") has its own instructions"
        case .blocked: return "\(file ?? "") left alone"
        }
    }

    private func color(_ state: InstructionSync.State) -> Color {
        switch state {
        case .reads, .linked: return .green
        case .missing, .unlinked: return .orange
        case .blocked: return T.Colors.textTertiary.color
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            let chosen = model.todo.filter { model.picked.contains($0.command) }
            if !chosen.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(chosen, id: \.file) {
                        Text($0.creates ? "Create \($0.file) with the line @AGENTS.md"
                             : "Add @AGENTS.md to the top of \($0.file); the rest stays")
                    }
                }
                .font(.callout).foregroundStyle(T.Colors.textSecondary.color)
            }
            HStack {
                Toggle("Link new agents automatically", isOn: $model.sharesInstructions)
                    .help("When an agent starts in this project and its file is missing, create it. Files with content are never edited without asking.")
                Spacer()
                Button(chosen.isEmpty ? "Synced" : "Sync \(chosen.count) file\(chosen.count == 1 ? "" : "s")") { model.syncSelected() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty)
            }
        }
    }
}

@MainActor
private final class InstructionsWindow: NSWindowController {
    private static var windows: [String: InstructionsWindow] = [:]

    static func show(_ controller: LmuxController, _ project: Project) {
        let w = windows[project.id] ?? InstructionsWindow(controller, project)
        windows[project.id] = w
        w.model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        w.showWindow(nil)
        w.window?.makeKeyAndOrderFront(nil)
    }

    let model: InstructionsModel
    private var closeObserver: NSObjectProtocol?

    init(_ controller: LmuxController, _ project: Project) {
        model = InstructionsModel(controller, project)
        let host = NSHostingController(rootView: InstructionsView(model: model))
        host.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.title = "Agent Instructions"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        let id = project.id
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { Self.windows[id] = nil }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) } }
}

extension LmuxController {
    func showInstructions(_ project: Project) {
        guard !headless else { return }
        InstructionsWindow.show(self, project)
    }
}
