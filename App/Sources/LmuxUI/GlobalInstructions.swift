import Foundation

// One global file, FS_AGENTS.md, that every agent inherits before its own instructions. It lives in
// ~/.fsterminal (no spaces: an `@path` import stops at one). Each agent reads a user-level file of
// its own, and that file is what points at the global one:
//   Claude Code   ~/.claude/CLAUDE.md  gets a one-line `@/…/FS_AGENTS.md` import: nothing is copied.
//   the others    get a marked block holding the text, rewritten whenever FS_AGENTS.md is saved
//                 (they do not expand imports, or not from outside their project).
// State comes from the files on disk. A link is never written through, a file the app cannot read
// whole is left alone, and the text outside the marked block / import line is never touched.

struct GlobalInstructions {
    enum Mode { case importLine, block }

    enum State: Equatable {
        /// The agent has no user-level file this app knows.
        case none
        /// Its folder (~/.codex, …) does not exist: the agent is not set up on this Mac.
        case absent
        /// The folder exists, the file does not.
        case missing
        /// The file has its own instructions and does not mention FS_AGENTS.md.
        case unlinked
        /// Points at FS_AGENTS.md and shows its current text.
        case linked
        /// Has a block, but not the current text (the global file changed outside the app).
        case stale
        /// A link, or a file too big or unreadable: never touched.
        case blocked
    }

    struct Target { let path: String; let mode: Mode }

    static let name = "FS_AGENTS.md"
    static let blockStart = "<!-- FS Terminal: FS_AGENTS.md (managed block; edit it in FS Terminal) -->"
    static let blockEnd = "<!-- /FS Terminal -->"
    static let maxBytes = 256 * 1024
    static let targets: [String: Target] = [
        "claude": Target(path: ".claude/CLAUDE.md", mode: .importLine),
        "codex": Target(path: ".codex/AGENTS.md", mode: .block),
        "gemini": Target(path: ".gemini/GEMINI.md", mode: .block),
        "qwen": Target(path: ".qwen/QWEN.md", mode: .block),
        "opencode": Target(path: ".config/opencode/AGENTS.md", mode: .block),
    ]

    let home: URL
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    var file: URL { home.appendingPathComponent(".fsterminal").appendingPathComponent(Self.name) }
    var importLine: String { "@" + file.path }
    func url(_ command: String) -> URL? { Self.targets[command].map { home.appendingPathComponent($0.path) } }

    private func isLink(_ u: URL) -> Bool { (try? u.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true }
    private func read(_ u: URL) -> String? {
        guard let data = try? Data(contentsOf: u), data.count <= Self.maxBytes else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: The global file

    var hasGlobal: Bool { FileManager.default.fileExists(atPath: file.path) }
    func globalText() -> String { read(file) ?? "" }

    @discardableResult
    func createGlobal() -> Bool {
        guard !hasGlobal else { return true }
        let text = "# Instructions for every agent\n\nShared by all projects and read before each agent's own instructions. Keep them short and specific.\n"
        return save(text)
    }

    /// Write the global file, then bring every linked block up to date. Returns the files it could not write.
    @discardableResult
    func save(_ text: String) -> Bool {
        let dir = file.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        } catch { return false }
        refreshBlocks()
        return true
    }

    /// Rewrite the block of every agent that has one (linked or stale); never adds one.
    @discardableResult
    func refreshBlocks() -> [String] {
        var failed: [String] = []
        for (command, target) in Self.targets where target.mode == .block {
            guard [.linked, .stale].contains(state(for: command)), let u = url(command), let body = read(u) else { continue }
            let next = Self.replacingBlock(in: body, with: globalText())
            if next != body, (try? next.write(to: u, atomically: true, encoding: .utf8)) == nil { failed.append(target.path) }
        }
        return failed
    }

    // MARK: Blocks

    static func block(_ text: String) -> String {
        blockStart + "\n" + text.trimmingCharacters(in: .newlines) + "\n" + blockEnd
    }

    /// The text between the markers, or nil when the file has no block.
    static func blockText(in body: String) -> String? {
        guard let s = body.range(of: blockStart), let e = body.range(of: blockEnd, range: s.upperBound..<body.endIndex) else { return nil }
        return String(body[s.upperBound..<e.lowerBound]).trimmingCharacters(in: .newlines)
    }

    static func replacingBlock(in body: String, with text: String) -> String {
        guard let s = body.range(of: blockStart), let e = body.range(of: blockEnd, range: s.upperBound..<body.endIndex) else { return body }
        return String(body[..<s.lowerBound]) + block(text) + String(body[e.upperBound...])
    }

    static func removingBlock(from body: String) -> String {
        guard let s = body.range(of: blockStart), let e = body.range(of: blockEnd, range: s.upperBound..<body.endIndex) else { return body }
        var head = String(body[..<s.lowerBound]), tail = String(body[e.upperBound...])
        while head.hasSuffix("\n\n") { head.removeLast() }
        while tail.hasPrefix("\n\n") { tail.removeFirst() }
        if tail.hasPrefix("\n") && head.isEmpty { tail.removeFirst() }
        return head + tail
    }

    // MARK: State

    func hasImport(_ text: String) -> Bool {
        text.split(whereSeparator: \.isNewline).contains { $0.trimmingCharacters(in: .whitespaces) == importLine }
    }

    func state(for command: String) -> State {
        guard let target = Self.targets[command], let u = url(command) else { return .none }
        guard FileManager.default.fileExists(atPath: u.deletingLastPathComponent().path) else { return .absent }
        if isLink(u) { return .blocked }
        guard FileManager.default.fileExists(atPath: u.path) else { return .missing }
        guard let body = read(u) else { return .blocked }
        switch target.mode {
        case .importLine: return hasImport(body) ? .linked : .unlinked
        case .block:
            guard let held = Self.blockText(in: body) else { return .unlinked }
            return held == globalText().trimmingCharacters(in: .newlines) ? .linked : .stale
        }
    }

    /// The agents `link` would write to: not linked yet, and its file can be written.
    func pending(_ commands: [String]) -> [String] {
        guard hasGlobal else { return [] }
        return commands.sorted().filter { [.missing, .unlinked, .stale].contains(state(for: $0)) }
    }

    // MARK: Link / unlink

    /// Link `commands`. A new file is just the link; an existing one keeps everything it has. Returns the files not written.
    @discardableResult
    func link(_ commands: [String]) -> [String] {
        var failed: [String] = []
        for command in pending(commands) {
            guard let target = Self.targets[command], let u = url(command) else { continue }
            let body = FileManager.default.fileExists(atPath: u.path) ? (read(u) ?? "") : ""
            let next: String
            switch target.mode {
            case .importLine:
                next = importLine + "\n" + (body.isEmpty ? "" : "\n" + body)
            case .block:
                if Self.blockText(in: body) != nil { next = Self.replacingBlock(in: body, with: globalText()) }
                else { next = (body.isEmpty ? "" : body.trimmingCharacters(in: .newlines) + "\n\n") + Self.block(globalText()) + "\n" }
            }
            do { try next.write(to: u, atomically: true, encoding: .utf8) } catch { failed.append(target.path) }
        }
        return failed
    }

    /// Take the link out again: the import line, or the whole block. The rest of the file stays.
    @discardableResult
    func unlink(_ commands: [String]) -> [String] {
        var failed: [String] = []
        for command in commands {
            guard [.linked, .stale].contains(state(for: command)), let target = Self.targets[command],
                  let u = url(command), let body = read(u) else { continue }
            let next: String
            switch target.mode {
            case .importLine:
                var lines = body.components(separatedBy: "\n")
                lines.removeAll { $0.trimmingCharacters(in: .whitespaces) == importLine }
                next = lines.joined(separator: "\n").replacingOccurrences(of: "^\n+", with: "", options: .regularExpression)
            case .block:
                next = Self.removingBlock(from: body)
            }
            do { try next.write(to: u, atomically: true, encoding: .utf8) } catch { failed.append(target.path) }
        }
        return failed
    }

    // MARK: What an agent reads on its own

    struct Source: Equatable { let label: String; let path: String; let text: String? }

    /// The files an agent reads for itself, user level first: what the global file is added to.
    func sources(for command: String, project: URL?) -> [Source] {
        var out: [Source] = []
        if let u = url(command) {
            out.append(Source(label: "Your \(Self.targets[command]?.path ?? "")", path: u.path, text: read(u)))
        }
        if let project {
            let name = InstructionSync.linkFiles[command] ?? InstructionSync.shared
            let u = project.appendingPathComponent(name)
            out.append(Source(label: "This project's \(name)", path: u.path, text: read(u)))
        }
        return out
    }
}
