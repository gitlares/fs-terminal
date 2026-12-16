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
        await checkTerminalScope(c, r, a, b, original)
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
        let sample = #"{"timestamp":"2026-12-12T11:23:11Z","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":2411},"last_token_usage":{"total_tokens":301},"model_context_window":8192},"rate_limits":{"primary":{"used_percent":100,"window_minutes":300,"resets_at":1900000000},"secondary":{"used_percent":27,"window_minutes":10080}}}}"#
        let u = AgentUsage.parse(Data((sample + "\n{").utf8), claude: false, truncated: false)
        r.check("Codex local totals and last context", u.tokens == 2411 && u.context == 301 && u.capacity == 8192)
        r.check("Two account windows including exhausted", u.limits.map(\.used) == [100,27] && u.limits.first?.reset != nil && u.observed != nil)
        let message = #"{"type":"assistant","message":{"id":"abc","usage":{"input_tokens":30,"output_tokens":2,"cache_read_input_tokens":5}}}"#
        let v = AgentUsage.parse(Data(("partial\n" + message + "\n" + message).utf8), claude: true, truncated: true)
        r.check("Claude partial suffix counts each message once", v.tokens == 37 && v.partial)
        let limits = UsageProbe.claude.decode(["response":["request_id":"usage","response":["rate_limits":["limits":[["group":"session","percent":32,"resets_at":"2027-01-04T14:00:00.000Z"]]]]]])
        r.check("Claude control response", limits?.first?.used == 32 && limits?.first?.reset != nil)
        r.check("Invalid percent rejected", UsageWindow("bad", 101, nil) == nil && UsageWindow("missing", nil, nil) == nil)
        r.check("Missing RPC total unavailable", UsageProbe.codex.decode(["id":2,"result":[:]])?.isEmpty == true)
        c.openUsage(in: a)
        c.openUsage(in: b)
        let usage = b.browser!
        r.check("Usage shared, single and isolated", usage.isUsage && a.browser === usage && original.browser !== usage && b.dock.tabs.count == 1)
        r.check("No browser or agent access", usage.webView == nil && c.targetBrowser(["browser":usage.id], caller:a) == nil)
        let blank = c.attachBrowser(to: b, profile: .personal, url: nil)
        r.check("Switching away releases usage", !usage.hasView)
        b.dock.remove(blank)
        c.closeBrowser(b)
        r.check("Closing releases usage", !usage.hasView && b.dock.tabs.isEmpty)
        let art = c.attachBrowser(to: b, profile: .personal, url: URL(string: "https://claude.ai/artifact/abc")!)
        let site = c.attachBrowser(to: b, profile: .personal, url: URL(string: "https://example.com/")!)
        c.openUsage(in: b)
        let stats = b.browser!
        for tab in [art, site, stats, art, stats, site] {
            c.activateTab(tab, in: b)
            _ = tab.view
        }
        r.check("Switching between artifact, page and usage keeps every tab", b.dock.tabs.count == 3 && b.dock.active === site)
        c.activateTab(stats, in: b)
        r.check("Usage tab shows again after switching", stats.hasView && b.browser === stats)
        for t in b.dock.tabs { b.dock.remove(t) }
        let gemini = dir.appendingPathComponent(".gemini/tmp/atlas")
        try FileManager.default.createDirectory(at: gemini.appendingPathComponent("chats"), withIntermediateDirectories: true)
        try Data(#"{"projects":{"/Atlas":"atlas"}}"#.utf8).write(to: dir.appendingPathComponent(".gemini/projects.json"))
        try Data("/Atlas".utf8).write(to: gemini.appendingPathComponent(".project_root"))
        try Data(#"{"type":"gemini","tokens":{"total":771}}"#.utf8).write(to: gemini.appendingPathComponent("chats/session-test.jsonl"))
        r.check("Gemini project usage", ProjectUsageLog.gemini.latest(project: "/Atlas", home: dir).tokens == 771)
        r.check("No cross-project Gemini data", ProjectUsageLog.gemini.latest(project: "/Other", home: dir).tokens == nil)
        let kimi = dir.appendingPathComponent(".kimi/sessions/facbc5317c2687b4abec8337662e15d2/session1")
        try FileManager.default.createDirectory(at: kimi, withIntermediateDirectories: true)
        try Data(#"{"message":{"type":"StatusUpdate","payload":{"context_tokens":87,"max_context_tokens":100,"token_usage":{"input_other":50,"input_cache_read":20,"output":9}}}}"#.utf8).write(to: kimi.appendingPathComponent("wire.jsonl"))
        let k = ProjectUsageLog.kimi.latest(project: "/Atlas", home: dir)
        r.check("Kimi Wire context and usage", k.tokens == 79 && k.context == 87 && k.capacity == 100)
        r.check("No cross-project Kimi data", ProjectUsageLog.kimi.latest(project: "/Other", home: dir).tokens == nil)
        let g = ProviderQuota.geminiWindows(["buckets":[["modelId":"Pro","remainingFraction":0.8],["modelId":"Pro","remainingFraction":0.25],["modelId":"Flash","remainingFraction":0.0],["modelId":"Missing"]]])
        r.check("Gemini keeps narrowest quota per model", g.map(\.used) == [100,75])
        let pools = ProviderQuota.kimiWindows(["usages":["limit_5h":["used_ratio":0.5],"limit_7d":["used_ratio":0.8],"limit_month_total":["used_ratio":0.0]]])
        r.check("Kimi separate quota pools", pools.map(\.used) == [50,80,0])
        let legacy = ProviderQuota.kimiWindows(["usage":["limit":"200","remaining":"50"]])
        r.check("Kimi legacy count quotas", legacy.first?.used == 75)
        let mini = ProviderQuota.miniMaxWindows(["model_remains":[["current_interval_total_count":100,"current_interval_usage_count":80,"current_weekly_remaining_percent":60]]])
        r.check("MiniMax remaining count and percentage", mini.map(\.used) == [20,40])
        var cache = UsageSnapshot()
        cache.update(.codex, limits: u.limits, now: .distantPast)
        cache.update(.codex, limits: [], now: Date())
        r.check("A failed refresh preserves prior reading and time", cache.accounts[.codex]?.observed == .distantPast && cache.accounts[.codex]?.limits.count == 2)
        let sampleRow = UsageSession(id: "1", cli: "gemini", name: "Gemini", path: nil, project: "/Atlas")
        r.check("One quota check per present provider", UsageSession.providers([sampleRow,sampleRow]) == [.gemini] && UsageSession.providers([]).isEmpty)
        let oldCommand = original.panes[0].launchCommand
        original.panes[0].launchCommand = "kimi"
        r.check("Project scope excludes other sessions", !c.usageSessions(in: a).contains { $0.id == original.panes[0].id })
        r.check("All scope includes other sessions", c.usageSessions(in: a, all: true).contains { $0.id == original.panes[0].id })
        original.panes[0].launchCommand = oldCommand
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

@MainActor
private func checkTerminalScope(_ c: LmuxController, _ r: Report, _ a: Workspace, _ b: Workspace, _ other: Workspace) async {
    let sender = a.panes[0], target = b.panes[0], stranger = other.panes[0]
    let token = c.token(for: sender) ?? ""
    let oldDefaults = c.defaults, oldID = other.projectID, oldTitle = other.customTitle
    let suite = "dev.fsterminal.tests.\(UUID().uuidString)"
    let otherProject = c.addProject(path: paths.stateDir.path, name: "Other", openTerminal: false)
    c.defaults = UserDefaults(suiteName: suite)!
    defer {
        c.defaults.removePersistentDomain(forName: suite)
        c.defaults = oldDefaults
        other.projectID = oldID
        other.customTitle = oldTitle
        b.customTitle = nil
        c.model.projects.removeAll { $0 === otherProject }
    }
    other.projectID = otherProject.id
    other.customTitle = "Other only"
    b.customTitle = "Migración DB"
    func list(_ name: String = "") -> [[String:Any]] {
        c.handleControl(["cmd":"agent_list","token":token,"name":name])["workspaces"] as? [[String:Any]] ?? []
    }
    func denied(_ cmd: String, _ ref: String) -> Bool {
        c.handleControl(["cmd":cmd,"token":token,"pane":ref,"text":"blocked"])["ok"] as? Bool == false
    }
    r.check("MCP list requires caller", c.handleControl(["cmd":"agent_list"])["ok"] as? Bool == false)
    r.check("list only caller project", Set(list().compactMap { $0["id"] as? String }) == Set([a.id,b.id]))
    r.check("name filter accepts accents and case", list(" MIGRACION db ").first?["title"] as? String == b.customTitle && list("Other only").isEmpty)
    let rpc = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"terminals_list","arguments":{"name":"migracion db"}}}"#
    let mcp = await runProcess(paths.binDir!.appendingPathComponent("lmux").path, ["mcp"],
        env: ["LMUX_CONTROL_SOCKET":paths.controlSocket, "LMUX_PANE_NONCE":token, "LMUX_PANE_ID":sender.id],
        stdin: Data((rpc + "\n").utf8))
    r.check("MCP name filter through the real socket", mcp.status == 0 && mcp.out.contains(target.id)
            && !mcp.out.contains(stranger.id) && !mcp.out.contains(sender.id), mcp.err)
    r.check("no lookup outside project by name or id", denied("resolve_pane", "Other only") && denied("resolve_pane", stranger.id))
    var answer: [String:Any] = [:]
    _ = c.startAgentWait(["token":token,"pane":target.id]) { answer = $0 }
    r.check("wait respects disabled setting", answer["ok"] as? Bool == false)
    c.defaults.set(true, forKey:"allowCrossPaneSend")
    r.check("cross-project send, read and new-tab denied", ["send","read_pane","new-tab"].allSatisfy { denied($0, stranger.id) })
    answer = [:]
    _ = c.startAgentMessage(["token":token,"pane":"Other only","text":"blocked"]) { answer = $0 }
    r.check("cross-project ask denied", answer["ok"] as? Bool == false)
    answer = [:]
    _ = c.startAgentWait(["token":token,"pane":stranger.id]) { answer = $0 }
    r.check("cross-project agent wait denied", answer["ok"] as? Bool == false)
    answer = [:]
    _ = c.startWait(["token":token,"target":other.id]) { answer = $0 }
    r.check("cross-project CLI workspace wait denied", answer["ok"] as? Bool == false)
    let env = ["LMUX_CONTROL_SOCKET":paths.controlSocket, "LMUX_PANE_NONCE":token, "LMUX_PANE_ID":sender.id]
    let cli = paths.binDir!.appendingPathComponent("lmux").path
    let detached = await runProcess(cli, ["mcp"],
        env:["LMUX_CONTROL_SOCKET":paths.controlSocket, "LMUX_PANE_NONCE":"", "LMUX_PANE_TOKEN":"", "LMUX_PANE_ID":sender.id],
        stdin:Data((rpc + "\n").utf8))
    r.check("detached MCP cannot use a pane ID and tells the agent to stop",
            detached.out.contains("Never fall back to Computer Use") && !detached.out.contains(target.id), detached.out)
    let resume = " codex resume --model test " + UUID().uuidString + "\n"
    r.check("Codex launches and restores use the isolated MCP client",
            LmuxController.codexMCPInput("codex\n") == " fsterm codex\n"
            && LmuxController.codexMCPInput(resume) == " fsterm" + resume)
    r.check("explicit remote and unrelated commands stay untouched",
            ["codex --remote x", "echo codex", "codex mcp list", "codex && echo test", "fsterm codex"].allSatisfy {
                LmuxController.codexMCPInput($0) == $0
            })
    let blocked = await runProcess(cli, ["send", "--pane", stranger.id, "blocked"], env: env)
    let allowed = await runProcess(cli, ["send", "--pane", target.id, "local"], env: env)
    r.check("CLI send only reaches the same project", blocked.status != 0 && allowed.status == 0, allowed.err)
    let read = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"terminal_read","arguments":{"pane":"PLACEHOLDER"}}}"#
        .replacingOccurrences(of:"PLACEHOLDER", with:stranger.id)
    let refused = await runProcess(cli, ["mcp"], env:env, stdin:Data((read + "\n").utf8))
    r.check("MCP refuses a foreign pane ID", refused.out.contains("No matching terminal in this project"), refused.out)
    c.select(other)
    let created = c.handleControl(["cmd":"new-workspace","token":token,"background":true])
    let child = c.model.workspaces.first { $0.id == created["workspace"] as? String }
    r.check("new terminal follows caller even with another project selected", child?.projectID == a.projectID)
    if let child { c.closeWorkspace(child) }
    r.check("cannot launch in another project folder", c.handleControl(["cmd":"new-workspace","token":token,
            "cwd":otherProject.path,"command":"blocked"])["ok"] as? Bool == false)
    r.check("stale token cannot fall back to external access", ["new-tab","new-workspace","send","notify"].allSatisfy {
        c.handleControl(["cmd":$0,"token":"expired","pane":stranger.id,"text":"blocked"])["ok"] as? Bool == false
    })
    c.select(b)
    other.customTitle = b.customTitle
    r.check("same name in another project ignored", (try? c.resolveTerminal("migracion db", caller:sender).get()) === target)
    r.check("named terminal can be read", !denied("read_pane","migracion db"))
    let deliver = c.scopedReply(from:sender, to:target) { answer = $0 }
    other.projectID = a.projectID
    r.check("ambiguous local name refused", denied("resolve_pane","Migración DB"))
    other.projectID = otherProject.id
    let id = b.projectID
    let pending = c.scopedReply(from:sender, to:target) { answer = $0 }
    b.projectID = otherProject.id
    answer = [:]
    deliver(["ok":true,"reply":"private"])
    r.check("moving while waiting blocks answer",answer["ok"] as? Bool == false && answer["reply"] == nil)
    a.projectID = otherProject.id
    answer = [:]
    pending(["ok":true,"reply":"private"])
    r.check("moving both panes cannot carry over a private reply", answer["ok"] as? Bool == false && answer["reply"] == nil)
    b.projectID = nil
    a.projectID = nil
    r.check("loose terminals cannot talk",denied("resolve_pane",target.id) && list().count == 1)
    a.projectID = id
    b.projectID = id
}
