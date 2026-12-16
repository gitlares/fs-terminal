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
    // FS_AGENTS.md: the global file every agent inherits.
    let global: GlobalInstructions
    var hasGlobal = false
    var globalStates: [String: GlobalInstructions.State] = [:]
    var pickedGlobal: Set<String> = []
    var globalNote = ""
    var viewing = "claude"
    var sources: [GlobalInstructions.Source] = []
    /// The editor's text; saved a moment after the last keystroke.
    var globalText = "" { didSet { if globalText != oldValue, !loadingGlobal { scheduleGlobalSave() } } }
    private var loadingGlobal = false
    private var dirty = false
    private var saveTask: Task<Void, Never>?
    var sharesInstructions: Bool { didSet { project.sharesInstructions = sharesInstructions; controller.scheduleSave() } }
    private var sync: InstructionSync { InstructionSync(root: URL(fileURLWithPath: project.path)) }

    init(_ controller: LmuxController, _ project: Project, global: GlobalInstructions = GlobalInstructions()) {
        self.controller = controller
        self.project = project
        self.global = global
        sharesInstructions = project.sharesInstructions
        refresh()
        loadGlobal()
        pickedGlobal = Set(globalTodo.filter { controller.model.installedCommands?.contains($0) ?? true })
        picked = Set(todo.filter { controller.model.installedCommands?.contains($0.command) ?? true }.map(\.command))
    }

    var todo: [(command: String, file: String, creates: Bool)] { sync.changes(for: Array(InstructionSync.linkFiles.keys)) }

    func refresh() {
        let s = sync
        hasShared = s.hasShared
        states = Dictionary(uniqueKeysWithValues: AgentCLI.catalog.map { ($0.command, s.state(for: $0.command)) })
        picked.formIntersection(todo.map(\.command))
        // Edited elsewhere while this window was open: show it (never over text not saved yet).
        if !dirty, global.hasGlobal, global.globalText() != globalText {
            loadingGlobal = true
            globalText = global.globalText()
            loadingGlobal = false
        }
        refreshGlobal()
    }

    var globalTodo: [String] { global.pending(Array(GlobalInstructions.targets.keys)) }

    private func loadGlobal() {
        loadingGlobal = true
        hasGlobal = global.hasGlobal
        globalText = hasGlobal ? global.globalText() : ""
        loadingGlobal = false
        refreshGlobal()
    }

    func refreshGlobal() {
        hasGlobal = global.hasGlobal
        globalStates = Dictionary(uniqueKeysWithValues: GlobalInstructions.targets.keys.map { ($0, global.state(for: $0)) })
        pickedGlobal.formIntersection(globalTodo)
        sources = global.sources(for: viewing, project: URL(fileURLWithPath: project.path))
    }

    func createGlobal() {
        if !global.createGlobal() { failure = "Could not create FS_AGENTS.md." }
        loadGlobal()
    }

    private func scheduleGlobalSave() {
        dirty = true
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            self.saveGlobalNow()
        }
    }

    func saveGlobalNow() {
        saveTask?.cancel()
        dirty = false
        guard hasGlobal else { return }
        let before = Set(GlobalInstructions.targets.keys.filter { global.state(for: $0) == .linked })
        guard global.save(globalText) else { failure = "Could not save FS_AGENTS.md."; return }
        failure = nil
        refreshGlobal()
        globalNote = before.isEmpty ? "Saved." : "Saved. \(before.count) linked agent\(before.count == 1 ? "" : "s") updated; they read it at their next session."
    }

    func linkGlobal() {
        saveGlobalNow()
        let failed = global.link(Array(pickedGlobal))
        failure = failed.isEmpty ? nil : "Could not write " + failed.joined(separator: ", ")
        refreshGlobal()
    }

    func unlinkGlobal(_ command: String) {
        let failed = global.unlink([command])
        failure = failed.isEmpty ? nil : "Could not write " + failed.joined(separator: ", ")
        refreshGlobal()
    }

    func openGlobal() { NSWorkspace.shared.open(global.file) }
    func view(_ command: String) { viewing = command; refreshGlobal() }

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
    enum Tab: String, CaseIterable { case global = "All projects", project = "This project", reads = "What an agent reads" }
    @Bindable var model: InstructionsModel
    @State var tab: Tab
    init(model: InstructionsModel, tab: Tab = .global) { self.model = model; _tab = State(initialValue: tab) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Agent Instructions").font(.title3.weight(.semibold))
                Text(model.project.name).font(.callout).foregroundStyle(T.Colors.textSecondary.color)
            }
            Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
            switch tab {
            case .global: globalTab
            case .project: projectTab
            case .reads: readsTab
            }
            if let failure = model.failure { Text(failure).font(.callout).foregroundStyle(.red) }
        }
        .padding(20)
        .frame(width: 520)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in model.refresh() }
    }

    // MARK: All projects: FS_AGENTS.md

    private var globalTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Image(systemName: "globe").foregroundStyle(T.Colors.accent.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text("FS_AGENTS.md").font(.body.weight(.medium))
                    Text(model.hasGlobal ? "Every agent reads this first, in every project, then its own instructions."
                         : "No global file yet. Create it to give every agent in every project the same starting instructions.")
                        .font(.callout).foregroundStyle(T.Colors.textSecondary.color)
                }
                Spacer()
                if model.hasGlobal { Button("Open") { model.openGlobal() } }
                else { Button("Create FS_AGENTS.md") { model.createGlobal() } }
            }
            if model.hasGlobal {
                TextEditor(text: $model.globalText)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(height: 150)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(T.Colors.separator.color))
                if !model.globalNote.isEmpty { Text(model.globalNote).font(.callout).foregroundStyle(T.Colors.textSecondary.color) }
                Divider()
                VStack(spacing: 0) { ForEach(AgentCLI.catalog, id: \.command) { globalRow($0) } }
                globalFooter
            }
        }
    }

    private func globalRow(_ cli: AgentCLI) -> some View {
        let state = model.globalStates[cli.command] ?? .none
        let mode = GlobalInstructions.targets[cli.command]?.mode
        return HStack(spacing: 8) {
            if [.missing, .unlinked, .stale].contains(state) {
                Toggle("", isOn: Binding(get: { model.pickedGlobal.contains(cli.command) },
                                         set: { if $0 { model.pickedGlobal.insert(cli.command) } else { model.pickedGlobal.remove(cli.command) } }))
                    .labelsHidden().toggleStyle(.checkbox).frame(width: 20)
            } else { Color.clear.frame(width: 20, height: 1) }
            AgentLogo(cli: cli.command)
            Text(cli.name)
            Spacer()
            Text(globalDetail(state, mode)).font(.callout).foregroundStyle(globalColor(state))
            if state == .linked || state == .stale {
                Button("Unlink") { model.unlinkGlobal(cli.command) }.buttonStyle(.link).font(.callout)
            }
        }
        .padding(.vertical, 5)
    }

    private func globalDetail(_ s: GlobalInstructions.State, _ mode: GlobalInstructions.Mode?) -> String {
        switch s {
        case .none: return "Project instructions only"
        case .absent: return "Not set up on this Mac"
        case .missing: return "No file of its own yet"
        case .unlinked: return "Has its own instructions"
        case .linked: return mode == .importLine ? "Imports FS_AGENTS.md" : "Up to date"
        case .stale: return "Out of date"
        case .blocked: return "Left alone"
        }
    }

    private func globalColor(_ s: GlobalInstructions.State) -> Color {
        switch s {
        case .linked: return .green
        case .missing, .unlinked, .stale: return .orange
        case .none, .absent, .blocked: return T.Colors.textTertiary.color
        }
    }

    private var globalFooter: some View {
        let chosen = model.globalTodo.filter { model.pickedGlobal.contains($0) }
        return HStack {
            Text(chosen.isEmpty ? "Saving updates every linked agent's file." : "Adds FS_AGENTS.md to each agent's own file; what is already there stays.")
                .font(.callout).foregroundStyle(T.Colors.textSecondary.color)
            Spacer()
            Button(chosen.isEmpty ? "Linked" : "Link \(chosen.count) agent\(chosen.count == 1 ? "" : "s")") { model.linkGlobal() }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen.isEmpty)
        }
    }

    // MARK: What an agent reads

    private var readsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Agent", selection: Binding(get: { model.viewing }, set: { model.view($0) })) {
                ForEach(AgentCLI.catalog, id: \.command) { Text($0.name).tag($0.command) }
            }
            Text(model.hasGlobal ? "It reads FS_AGENTS.md first (once linked), then these files:" : "It reads these files:")
                .font(.callout).foregroundStyle(T.Colors.textSecondary.color)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(model.sources, id: \.path) { src in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(src.label).font(.callout.weight(.medium))
                                Spacer()
                                if src.text != nil { Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: src.path)) }.buttonStyle(.link).font(.callout) }
                            }
                            Text(src.text.map { $0.isEmpty ? "(empty)" : String($0.prefix(8000)) } ?? "No file.")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(src.text == nil ? T.Colors.textTertiary.color : T.Colors.textPrimary.color)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                        }
                    }
                }
            }
            .frame(height: 260)
        }
    }

    // MARK: This project: AGENTS.md

    private var projectTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            shared
            Divider()
            VStack(spacing: 0) { ForEach(AgentCLI.catalog, id: \.command) { row($0) } }
            footer
        }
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
