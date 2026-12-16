import Foundation
@testable import LmuxUI

/// FS_AGENTS.md: the one global file every agent inherits. What gets written into each agent's own
/// file, what never does, and that an edit reaches every linked agent while nothing else changes.
@MainActor
func runGlobalInstructions() async -> Int32 {
    let c = makeController(), r = Report()
    r.section = "FS_AGENTS.md"
    let fm = FileManager.default
    func home(_ agents: [String] = ["claude", "codex", "gemini", "qwen", "opencode"]) -> (URL, GlobalInstructions) {
        let d = fm.temporaryDirectory.appendingPathComponent("fs-global-\(UUID().uuidString)")
        for a in agents { try? fm.createDirectory(at: d.appendingPathComponent(GlobalInstructions.targets[a]!.path).deletingLastPathComponent(), withIntermediateDirectories: true) }
        return (d, GlobalInstructions(home: d))
    }
    func put(_ g: GlobalInstructions, _ command: String, _ text: String) { try? text.write(to: g.url(command)!, atomically: true, encoding: .utf8) }
    func get(_ g: GlobalInstructions, _ command: String) -> String? { try? String(contentsOf: g.url(command)!, encoding: .utf8) }
    let all = Array(GlobalInstructions.targets.keys)

    // No global file yet: nothing to link, nothing is created behind your back.
    var (d, g) = home()
    r.check("no FS_AGENTS.md: nothing pending", !g.hasGlobal && g.pending(all).isEmpty)
    _ = g.link(all)
    r.check("…and link writes nothing", all.allSatisfy { get(g, $0) == nil })
    r.check("the global file lives where an @ import can reach it (no spaces)", !g.file.path.contains(" ") || d.path.contains(" "), g.file.path)
    r.check("createGlobal makes it, and never overwrites it", g.createGlobal() && g.hasGlobal && g.save("mine\n") && g.createGlobal() && g.globalText() == "mine\n")

    // States before linking.
    r.check("every agent with a folder is missing its file", all.allSatisfy { g.state(for: $0) == .missing })
    r.check("an agent without a user-level file is .none", g.state(for: "agy") == .none && g.state(for: "cursor-agent") == .none)
    let (_, bare) = home(["claude"])
    r.check("an agent that is not set up (no folder) is absent", bare.state(for: "codex") == .absent && bare.pending(["codex"]).isEmpty)

    // Claude: one import line, nothing copied.
    _ = g.save("Always answer in Spanish.\n")
    r.check("link creates only the asked file", g.link(["claude"]).isEmpty && get(g, "claude") == g.importLine + "\n" && get(g, "codex") == nil)
    r.check("Claude imports it (no copy of the text)", g.state(for: "claude") == .linked && !(get(g, "claude") ?? "").contains("Spanish"))

    // The others: a marked block with the text.
    _ = g.link(all)
    let codex = get(g, "codex") ?? ""
    r.check("Codex gets a block holding the text", codex.contains(GlobalInstructions.blockStart) && codex.contains("Always answer in Spanish.") && g.state(for: "codex") == .linked, codex)
    let stamp = (try? fm.attributesOfItem(atPath: g.url("claude")!.path)[.modificationDate]) as? Date
    _ = g.link(all)
    r.check("a second link changes nothing", get(g, "codex") == codex && get(g, "claude") == g.importLine + "\n"
            && (try? fm.attributesOfItem(atPath: g.url("claude")!.path)[.modificationDate]) as? Date == stamp)
    r.check("after a restart nothing is pending", GlobalInstructions(home: d).pending(all).isEmpty)

    // Editing the global file reaches every linked agent at once.
    r.check("saving rewrites every block", g.save("Be brief.\n") && all.filter { $0 != "claude" }.allSatisfy { (get(g, $0) ?? "").contains("Be brief.") && !(get(g, $0) ?? "").contains("Spanish") })
    r.check("…and they are linked, not stale", all.allSatisfy { g.state(for: $0) == .linked })
    r.check("Claude's file did not need to change", get(g, "claude") == g.importLine + "\n")
    try? fm.removeItem(at: d)

    // A file with instructions of its own keeps them, above and below the block.
    (d, g) = home()
    _ = g.save("Global rule.\n")
    put(g, "codex", "# Mine\n\nUse tabs.\n")
    put(g, "claude", "@RTK.md\n\n# Claude notes\n")
    r.check("own content: unlinked, not missing", g.state(for: "codex") == .unlinked && g.state(for: "claude") == .unlinked)
    _ = g.link(["codex", "claude"])
    r.check("the block goes after the agent's own text", (get(g, "codex") ?? "").hasPrefix("# Mine\n\nUse tabs.\n\n" + GlobalInstructions.blockStart))
    r.check("the import goes on top and keeps the rest", get(g, "claude") == g.importLine + "\n\n@RTK.md\n\n# Claude notes\n", get(g, "claude") ?? "")
    put(g, "codex", "Before.\n\n" + GlobalInstructions.block("old") + "\n\nAfter.\n")
    r.check("an out-of-date block is stale", g.state(for: "codex") == .stale)
    _ = g.link(["codex"])
    r.check("linking refreshes it in place, the text around it stays",
            get(g, "codex") == "Before.\n\n" + GlobalInstructions.block("Global rule.") + "\n\nAfter.\n", get(g, "codex") ?? "")
    put(g, "gemini", "Say hi.\n")
    _ = g.link(["gemini"])
    put(g, "gemini", (get(g, "gemini") ?? "") + "\nAdded by hand below.\n")
    _ = g.save("Global rule v2.\n")
    r.check("a refresh never touches what is outside the block", (get(g, "gemini") ?? "").hasPrefix("Say hi.\n") && (get(g, "gemini") ?? "").hasSuffix("Added by hand below.\n")
            && (get(g, "gemini") ?? "").contains("v2."))
    r.check("a refresh adds no block to a file that has none", { put(g, "qwen", "Plain.\n"); _ = g.save("v3\n"); return get(g, "qwen") == "Plain.\n" }())

    // Unlinking takes only our part out.
    _ = g.unlink(["codex", "claude", "gemini"])
    r.check("unlink removes the block and keeps the rest", get(g, "codex") == "Before.\n\nAfter.\n" && g.state(for: "codex") == .unlinked, get(g, "codex") ?? "")
    r.check("…and the import line", get(g, "claude") == "@RTK.md\n\n# Claude notes\n", get(g, "claude") ?? "")
    r.check("…a block we added at the end leaves the text above", get(g, "gemini") == "Say hi.\n\nAdded by hand below.\n", get(g, "gemini") ?? "")
    r.check("unlinking an unlinked agent is a no-op", g.unlink(["qwen"]).isEmpty && get(g, "qwen") == "Plain.\n")
    try? fm.removeItem(at: d)

    // Links and big files are never touched.
    (d, g) = home()
    _ = g.save("Rule.\n")
    let real = d.appendingPathComponent("elsewhere.md")
    try? "outside\n".write(to: real, atomically: true, encoding: .utf8)
    try? fm.createSymbolicLink(at: g.url("codex")!, withDestinationURL: real)
    r.check("a symlinked file is blocked and never written through", g.state(for: "codex") == .blocked && g.link(["codex"]).isEmpty
            && (try? String(contentsOf: real, encoding: .utf8)) == "outside\n" && g.pending(["codex"]).isEmpty)
    put(g, "gemini", String(repeating: "x", count: GlobalInstructions.maxBytes + 1))
    r.check("a file over 256 KB is blocked", g.state(for: "gemini") == .blocked && g.pending(["gemini"]).isEmpty)
    r.check("saving does not rewrite a blocked file", { _ = g.save("Rule 2.\n"); return (try? String(contentsOf: real, encoding: .utf8)) == "outside\n" }())

    // What an agent reads for itself.
    let project = d.appendingPathComponent("proj")
    try? fm.createDirectory(at: project, withIntermediateDirectories: true)
    try? "# Project rules\n".write(to: project.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
    put(g, "opencode", "Opencode own.\n")
    let codexSources = g.sources(for: "codex", project: project)
    r.check("Codex: its user file and the project's AGENTS.md", codexSources.map(\.label) == ["Your .codex/AGENTS.md", "This project's AGENTS.md"] && codexSources[1].text == "# Project rules\n")
    r.check("Claude: its project file is CLAUDE.md (absent here)", g.sources(for: "claude", project: project).last?.label == "This project's CLAUDE.md" && g.sources(for: "claude", project: project).last?.text == nil)
    r.check("an agent with no user file shows the project's only", g.sources(for: "agy", project: project).map(\.label) == ["This project's AGENTS.md"])
    try? fm.removeItem(at: d)

    // Defaults: the real home is used unless a test passes one.
    r.check("the default global file is under the real home", GlobalInstructions().file.path.hasSuffix("/.fsterminal/FS_AGENTS.md"))
    return finish(r, c)
}
