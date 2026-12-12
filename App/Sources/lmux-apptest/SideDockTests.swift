import AppKit
import WebKit
@testable import LmuxUI

@MainActor
func checkSideDock(_ c: LmuxController, _ r: Report, _ original: Workspace) async {
    r.section = "project tabs"
    let dir = paths.stateDir.appendingPathComponent("dock-tests")
    let file = dir.appendingPathComponent("notes.md")
    do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("# Title\n\n**hello**".utf8).write(to: file)
        let project = c.addProject(path: dir.path, openTerminal: false)
        let a = c.newWorkspace(project: project)
        let b = c.newWorkspace(project: project)
        let pane = a.panes[0]
        pane.claudeSessionID = "test"
        pane.agentKind = .codex
        pane.sessionModel = "gpt-test"
        r.check("Codex model without Claude artifacts", !c.model.hasActiveClaude && a.sidebarTitle(nestedAt: nil) == "gpt-test")
        c.renameWorkspace(a, to: "Review")
        r.check("manual title wins", a.sidebarTitle(nestedAt: 0) == "Review")
        c.renameWorkspace(a, to: nil)
        pane.agentKind = .claude
        r.check("Claude enables artifacts for sibling terminal", c.model.hasActiveClaude)
        c.select(original)
        r.check("Claude artifacts stay in their project", !c.model.hasActiveClaude)
        c.select(a)
        c.select(b)
        pane.claudeSessionID = nil
        pane.sessionModel = nil
        r.check("disconnect removes artifacts", !c.model.hasActiveClaude)
        let choices = c.terminalChoices()
        r.check("previous terminal is first", choices.first?.id == a.panes[0].id)
        // AppKit moves an offscreen parent onto a display when attaching a sheet.
        // Exercise the real panel unattached in headless runs.
        let item = NSApp.mainMenu?.items.compactMap { $0.submenu }.flatMap { $0.items }
            .first { $0.action == #selector(LmuxController.menuSwitchTerminal(_:)) }
        r.check("⌘P is wired to Switch Terminal", item?.keyEquivalent == "p" &&
                item?.keyEquivalentModifierMask == .command && item?.target === c)
        do {
            let sheet = TerminalSwitcher(choices, width: 480)
            r.check("switcher preselects the previous terminal", sheet.selection == a.panes[0].id)
            func key(_ code: UInt16) {
                guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber,
                    context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) else { return }
                sheet.sendEvent(e)
            }
            key(126)
            r.check("up wraps to the current terminal", sheet.selection == b.panes[0].id)
            key(125)
            if let id = sheet.selection { c.jumpToTerminal(id) }
            r.check("switching gives the terminal the keyboard", await waitFor(2) {
                c.model.selected === a && firstResponderPane(c) === a.panes[0]
            })
            c.focus(b.panes[0])
        }
        let many = (1...100).map {
            TerminalChoice(id: String($0), number: $0, cli: "codex", title: "Sesión " + String($0), detail: "Nuboo")
        }
        let picker = TerminalSwitcher(many, width: 480)
        picker.search.stringValue = "100"
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        r.check("direct choice 100", picker.selection == "100")
        picker.search.stringValue = "nuboo codex sesion 93"
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        r.check("search across title, project and CLI", picker.selection == "93")
        picker.search.stringValue = "missing"
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        r.check("no stale selection", picker.selection == nil)
        project.expanded = false
        c.jumpToTerminal(a.panes[0].id)
        r.check("switch reveals project and focuses terminal", project.expanded && firstResponderPane(c) === a.panes[0])
        c.jumpToTerminal(b.panes[0].id)
        defer {
            c.select(original)
            for ws in [a,b] where c.model.workspaces.contains(where: { $0 === ws }) { c.closeWorkspace(ws) }
            c.model.projects.removeAll { $0 === project }
        }
        guard let tab = c.openMarkdown(file, in: a), let doc = tab.markdown,
              let token = c.token(for: b.panes[0]) else {
            r.check("open Markdown", false); return
        }
        r.check("two consoles share one native document", b.browser === tab && tab.webView == nil)
        r.check("selecting a file twice reuses its tab", c.openMarkdown(file, in: b) === tab && b.dock.tabs.count == 1)
        r.check("Markdown formatting", MarkdownView.preview(doc.source).string.contains("Title\n\nhello"))
        doc.update("# draft")
        var response = [String: Any]()
        let req: [String: Any] = ["cmd": "browser_snapshot", "browser": tab.id, "token": token]
        _ = c.handleBrowser(req) { response = $0 }
        r.check("unshared draft denied", response["ok"] as? Bool == false)
        tab.sharedWithAgents = true
        _ = c.handleBrowser(req) { response = $0 }
        r.check("shared draft available from second pane", response["snapshot"] as? String == "# draft")
        var change = req
        change["cmd"] = "browser_type"
        change["text"] = "# from second console"
        _ = c.handleBrowser(change) { response = $0 }
        r.check("read-only draft rejects writes", response["ok"] as? Bool == false && doc.source == "# draft")
        tab.allowsDraftChanges = true
        _ = c.handleBrowser(change) { response = $0 }
        r.check("edit permission changes draft only", doc.source == "# from second console" &&
            (try? String(contentsOf: file, encoding: .utf8)) != doc.source)
        doc.update("# draft")
        try doc.write()
        r.check("saved UTF-8 source", (try? String(contentsOf: file, encoding: .utf8)) == "# draft")
        let agent = c.attachBrowser(to: a, profile: .agent, url: nil)
        c.select(a)
        r.check("blank tab defers WebKit", agent.hasView && agent.webView == nil)
        let page = dir.appendingPathComponent("button.html")
        try Data("<button onclick=\"this.innerText='Updated'\">First</button>".utf8).write(to: page)
        r.check("first navigation creates web view", agent.open(page, typed: false) == nil && agent.webView != nil)
        let live = agent.webView
        c.select(b)
        r.check("agent tab retains WebKit instance", live != nil && b.browser?.webView === live && c.targetBrowser([:], caller: b) === agent)
        r.check("other workspace cannot request by ID", c.targetBrowser(["browser": agent.id], caller: original) == nil)
        let loaded = await waitFor(5) { live?.isLoading == false }
        r.check("agent page loaded", loaded)
        response = [:]
        _ = c.handleBrowser(["cmd": "browser_click", "selector": "button", "token": token]) { response = $0 }
        _ = await waitFor(5) { !response.isEmpty }
        r.check("second terminal clicks on the first tab", response["ok"] as? Bool == true, String(describing: response))
        response = [:]
        _ = c.handleBrowser(["cmd": "browser_snapshot", "token": token]) { response = $0 }
        _ = await waitFor(5) { !response.isEmpty }
        r.check("second terminal sees the result", (response["snapshot"] as? String)?.contains("Updated") == true)
        let layout = c.snapshotLayout()
        r.check("project stores both tabs once", layout.projects.first { $0.id == project.id }?.tabs?.count == 2 &&
            layout.workspaces.filter { $0.projectID == project.id }.allSatisfy { $0.browser == nil })
        c.closeWorkspace(a)
        r.check("closing opener retains project", b.browser === agent && agent.workspace === b)
        c.closeTab(agent)
        r.check("closing web tab releases view and returns to Markdown", agent.webView == nil && b.browser === tab)
        c.closeWorkspace(b)
        let reopened = c.newWorkspace(project: project)
        r.check("empty project keeps its tabs", reopened.browser === tab)
        c.closeTab(tab)
        c.closeWorkspace(reopened)
        let conflict = try MarkdownDocument(file.resolvingSymlinksInPath())
        conflict.update("local")
        try Data("external".utf8).write(to: file)
        do { try conflict.write(); r.check("detect concurrent edits", false) }
        catch { r.check("preserve external changes", (try? String(contentsOf: file, encoding: .utf8)) == "external") }
    } catch { r.check("project tabs", false, error.localizedDescription) }
}
