import AppKit
import SwiftUI
import Foundation
@testable import LmuxUI

/// AGENTS.md shared with the agents that read another file: what gets written, what never does, and
/// that syncing twice (or after a restart) changes nothing.
@MainActor
func runProjectInstructions() async -> Int32 {
    let c = makeController(), r = Report()
    r.section = "Agent Instructions"
    let fm = FileManager.default
    func folder() -> (URL, InstructionSync) {
        let d = fm.temporaryDirectory.appendingPathComponent("fs-instr-\(UUID().uuidString)")
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        return (d, InstructionSync(root: d))
    }
    func write(_ d: URL, _ name: String, _ text: String) { try? text.write(to: d.appendingPathComponent(name), atomically: true, encoding: .utf8) }
    func read(_ d: URL, _ name: String) -> String? { try? String(contentsOf: d.appendingPathComponent(name), encoding: .utf8) }
    let all = Array(InstructionSync.linkFiles.keys)

    // No AGENTS.md: nothing to link, and nothing is created behind your back.
    var (d, s) = folder()
    r.check("no AGENTS.md: nothing to sync", !s.hasShared && s.changes(for: all).isEmpty)
    s.createMissing()
    r.check("…and createMissing writes nothing", read(d, "CLAUDE.md") == nil)
    r.check("createShared makes AGENTS.md", s.createShared(projectName: "Demo") && s.hasShared)
    let starter = read(d, "AGENTS.md")
    r.check("…and never overwrites it", { write(d, "AGENTS.md", "mine\n"); _ = s.createShared(projectName: "Demo"); return read(d, "AGENTS.md") == "mine\n" }(),
            "\(starter ?? "")")

    // States.
    r.check("Codex reads AGENTS.md as it is", s.state(for: "codex") == .reads && s.state(for: "agy") == .reads)
    r.check("Claude, Gemini and Qwen are missing a file", all.allSatisfy { s.state(for: $0) == .missing })

    // A missing file becomes the one line; running it again changes nothing.
    r.check("apply creates only the asked file", s.apply(["claude"]).isEmpty && read(d, "CLAUDE.md") == "@AGENTS.md\n" && read(d, "GEMINI.md") == nil)
    r.check("…which is then linked", s.state(for: "claude") == .linked)
    let stamp = (try? fm.attributesOfItem(atPath: d.appendingPathComponent("CLAUDE.md").path)[.modificationDate]) as? Date
    _ = s.apply(all)
    r.check("a second sync leaves the linked file untouched",
            read(d, "CLAUDE.md") == "@AGENTS.md\n"
            && (try? fm.attributesOfItem(atPath: d.appendingPathComponent("CLAUDE.md").path)[.modificationDate]) as? Date == stamp)
    r.check("…and fills the others", read(d, "GEMINI.md") == "@AGENTS.md\n" && read(d, "QWEN.md") == "@AGENTS.md\n")
    let restarted = InstructionSync(root: d)
    r.check("after a restart nothing is pending", restarted.changes(for: all).isEmpty && all.allSatisfy { restarted.state(for: $0) == .linked })
    try? fm.removeItem(at: d)

    // A file with instructions of its own keeps them.
    (d, s) = folder()
    write(d, "AGENTS.md", "shared\n")
    write(d, "CLAUDE.md", "# Mine\nrule one\n")
    r.check("a file with content is unlinked", s.state(for: "claude") == .unlinked)
    s.createMissing()
    r.check("createMissing never edits it", read(d, "CLAUDE.md") == "# Mine\nrule one\n")
    _ = s.apply(["claude"])
    r.check("apply adds the link on top and keeps the rest", read(d, "CLAUDE.md") == "@AGENTS.md\n\n# Mine\nrule one\n", "\(read(d, "CLAUDE.md") ?? "")")
    _ = s.apply(["claude"])
    r.check("…once", read(d, "CLAUDE.md") == "@AGENTS.md\n\n# Mine\nrule one\n" && s.state(for: "claude") == .linked)
    write(d, "GEMINI.md", "intro\n@AGENTS.md\nmore\n")
    r.check("an import anywhere in the file counts", s.state(for: "gemini") == .linked && s.changes(for: ["gemini"]).isEmpty)
    write(d, "QWEN.md", "mentions @AGENTS.md.txt in prose\n")
    r.check("a mention inside a sentence does not", s.state(for: "qwen") == .unlinked)
    try? fm.removeItem(at: d)

    // Links are never written through.
    (d, s) = folder()
    write(d, "AGENTS.md", "shared\n")
    try? fm.createSymbolicLink(at: d.appendingPathComponent("CLAUDE.md"), withDestinationURL: d.appendingPathComponent("AGENTS.md"))
    r.check("CLAUDE.md linked to AGENTS.md is shared", s.state(for: "claude") == .linked)
    let outside = fm.temporaryDirectory.appendingPathComponent("fs-instr-out-\(UUID().uuidString).md")
    try? "outside\n".write(to: outside, atomically: true, encoding: .utf8)
    try? fm.createSymbolicLink(at: d.appendingPathComponent("GEMINI.md"), withDestinationURL: outside)
    r.check("a link to somewhere else is left alone", s.state(for: "gemini") == .blocked)
    _ = s.apply(all)
    r.check("…and nothing is written through it", (try? String(contentsOf: outside, encoding: .utf8)) == "outside\n" && read(d, "AGENTS.md") == "shared\n")
    try? fm.removeItem(at: outside)
    try? fm.removeItem(at: d)

    // AGENTS.md is a link to CLAUDE.md: already one file, so no import that would loop.
    (d, s) = folder()
    write(d, "CLAUDE.md", "the real one\n")
    try? fm.createSymbolicLink(at: d.appendingPathComponent("AGENTS.md"), withDestinationURL: d.appendingPathComponent("CLAUDE.md"))
    r.check("AGENTS.md → CLAUDE.md counts as shared", s.state(for: "claude") == .linked)
    _ = s.apply(["claude"])
    r.check("…and CLAUDE.md does not import itself", read(d, "CLAUDE.md") == "the real one\n")
    try? fm.removeItem(at: d)

    // Too big to read: left alone.
    (d, s) = folder()
    write(d, "AGENTS.md", "shared\n")
    write(d, "CLAUDE.md", String(repeating: "x", count: InstructionSync.maxBytes + 1))
    r.check("a huge file is left alone", s.state(for: "claude") == .blocked && s.apply(["claude"]).isEmpty)
    try? fm.removeItem(at: d)

    // The project remembers the choice.
    let project = Project(name: "Demo", path: fm.temporaryDirectory.path)
    r.check("sharing is off until chosen", !project.sharesInstructions)

    // FS_INSTR_SHOTS=dir: a picture of the window over a demo folder, light and dark.
    if let dir = ProcessInfo.processInfo.environment["FS_INSTR_SHOTS"] {
        (d, s) = folder()
        write(d, "AGENTS.md", "shared\n")
        write(d, "GEMINI.md", "# Gemini notes\nkeep tests green\n")
        let demo = c.addProject(path: d.path, openTerminal: false)
        demo.name = "Nuboo Marketplace"
        let home = fm.temporaryDirectory.appendingPathComponent("fs-instr-home-\(UUID().uuidString)")
        for a in ["claude", "codex", "gemini"] { try? fm.createDirectory(at: home.appendingPathComponent(GlobalInstructions.targets[a]!.path).deletingLastPathComponent(), withIntermediateDirectories: true) }
        let g = GlobalInstructions(home: home)
        _ = g.save("# House rules\n\n- Answer in Spanish.\n- Run the tests before saying it is done.\n- Never commit secrets.\n")
        try? "# Codex notes\nPrefer small diffs.\n".write(to: g.url("codex")!, atomically: true, encoding: .utf8)
        _ = g.link(["claude"])
        let model = InstructionsModel(c, demo, global: g)
        model.picked = ["claude", "gemini"]
        model.pickedGlobal = ["codex", "gemini"]
        model.view("codex")
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for tab in InstructionsView.Tab.allCases {
                let host = NSHostingView(rootView: InstructionsView(model: model, tab: tab).background(Color(nsColor: .windowBackgroundColor)))
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("instructions-\(tab == .global ? "global" : tab == .project ? "project" : "reads")-\(name).png"))
                }
            }
        }
        try? fm.removeItem(at: home)
        try? fm.removeItem(at: d)
    }
    return finish(r, c)
}
