import AppKit
import WebKit

// FS Terminal: browsers in workspaces (open, close, maximize) and the browser_* commands agents
// use through the control socket (`fsterm browser …`, `fsterm mcp`). One implementation: the CLI
// and the MCP server are both thin clients of these.

extension LmuxController {
    // MARK: - User actions

    @discardableResult
    public func openInBrowser(_ url: URL?, in ws: Workspace? = nil, select: Bool = true) -> BrowserPanel? {
        guard let ws = ws ?? model.selected else { return nil }
        if let url, url.isMarkdownFile { return openMarkdown(url, in: ws) }
        if let url, let tab = ws.dock.tabs.first(where: { $0.profile == .personal && $0.url == url }) {
            activateTab(tab, in: ws)
            if select { showBrowser(ws) }
            return tab
        }
        let b = attachBrowser(to: ws, profile: .personal, url: url)
        if select { showBrowser(ws) }
        return b
    }

    @discardableResult
    public func newBrowserWorkspace(_ url: URL?, project: Project?, profile: BrowserProfile = .personal,
                                    select: Bool = true) -> BrowserPanel {
        let existing = project.flatMap { p in
            model.selected?.projectID == p.id ? model.selected : model.workspaces.first { $0.projectID == p.id }
        }
        let ws = existing ?? newWorkspace(cwd: project?.path, select: false, project: project)
        let b = attachBrowser(to: ws, profile: profile, url: url)
        if select { showBrowser(ws) }
        return b
    }

    @discardableResult
    func attachBrowser(to ws: Workspace, profile: BrowserProfile, url: URL?) -> BrowserPanel {
        let b = BrowserPanel(profile: profile, url: url)
        wire(b, in: ws)
        activateTab(b, in: ws)
        return b
    }

    func wire(_ b: BrowserPanel, in ws: Workspace?, project: Project? = nil) {
        b.project = project ?? model.project(ws?.projectID)
        if b.project == nil { b.looseWorkspace = ws }
        b.controller = self
        b.onChange = { [weak self] in self?.scheduleSave() }
        b.onPage = { [weak self, weak b] url, title in
            self?.noteArtifact(url, title: title)
            // The first local site a project's browser visits becomes its page, until one is chosen.
            if let self, let project = b?.project, project.home == nil, url.scheme == "http",
               ["localhost", "127.0.0.1", "[::1]"].contains(url.host ?? ""),
               var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                c.path = "/"; c.query = nil; c.fragment = nil
                project.home = c.url
                self.scheduleSave()
            }
        }
        b.confirmFile = { [weak self] url in self?.confirmLocalFile(url) ?? false }
    }

    func showBrowser(_ ws: Workspace) {
        if model.selected?.dock !== ws.dock { select(ws) }
        if let b = ws.browser, b.url == nil { b.view.focusAddress() } else { focusCurrent() }
        scheduleSave()
    }

    /// ⇧⌘B: open the selected workspace's browser, or close it when it's open.
    public func toggleBrowser() {
        guard let ws = model.selected else { return }
        if ws.browser == nil, let dock = mosaicBrowserOwner() { closeBrowser(dock); return }
        // A project's browser opens on its own page (its dev site), not a blank tab.
        if ws.browser != nil { closeBrowser(ws) } else { openInBrowser(model.project(ws.projectID)?.home, in: ws) }
    }

    public func closeBrowser(_ ws: Workspace) {
        if let tab = ws.browser { closeTab(tab) }
    }

    func closeTab(_ tab: BrowserPanel) {
        guard let dock = tab.project?.dock ?? tab.workspace?.dock, tab.markdown?.mayClose() ?? true else { return }
        dock.remove(tab)
        scheduleHibernation(dock.active)
        if model.selected?.dock === dock { rebuildContent(); focusCurrent() }
        scheduleSave()
    }

    public func toggleBrowserMaximized(_ ws: Workspace) {
        guard let b = ws.browser else { return }
        b.maximized.toggle()
        if model.selected?.dock === ws.dock { rebuildContent(); focusCurrent() }
        scheduleSave()
    }

    /// ⌘L: the browser's address bar (opening one if needed).
    public func focusBrowserAddress() {
        guard let ws = model.selected else { return }
        if ws.browser == nil || ws.browser?.isUsage == true || ws.browser?.markdown != nil { openInBrowser(nil, in: ws) }
        ws.browser?.view.focusAddress()
    }

    func confirmLocalFile(_ url: URL) -> Bool {
        guard !headless else { return false }
        let a = NSAlert()
        a.messageText = "Open a local file outside this project?"
        a.informativeText = url.path
        a.addButton(withTitle: "Open")
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    /// Terminal links: a claude.ai artifact link (⌘-click) opens in the workspace's browser, as
    /// does any web link ⌥⌘-clicked. Everything else goes to the system as before.
    /// ⌘-click on a terminal link: web links open in the side browser (Settings: "Open links in
    /// FS Terminal", default on); ⌥ picks the other place (the default browser, or the side one).
    func openTerminalLinkInApp(_ url: URL) -> Bool {
        if url.isMarkdownFile, !NSEvent.modifierFlags.contains(.option), let ws = model.selected {
            openMarkdown(url, in: ws)
            return true
        }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        let option = NSEvent.modifierFlags.contains(.option)
        guard settings.linksInApp != option else { return false }
        openInBrowser(url)
        return true
    }

    nonisolated static func isClaudeArtifact(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), host == "claude.ai" else { return false }
        return url.path.hasPrefix("/artifact") || url.path.hasPrefix("/code/artifact") || url.path.hasPrefix("/public/artifact")
    }

    /// Sign-in and authorization pages stay in the default browser (password managers, passkeys,
    /// and providers that refuse embedded browsers), even when links open here.
    nonisolated static func looksLikeSignIn(_ url: URL) -> Bool {
        if isClaudeArtifact(url) { return false }
        let s = (url.path + "?" + (url.query ?? "")).lowercased()
        return ["oauth", "authorize", "login", "signin", "sign-in", "sign_in", "/auth", "device", "callback", "sso"]
            .contains { s.contains($0) } || (url.host ?? "").lowercased().hasPrefix("accounts.")
    }

    /// `$BROWSER` in FS Terminal's panes (`fsterm-open`): what an agent CLI opens (Claude Code's
    /// artifacts, docs, a dev server) shows in the side browser of the pane's workspace, on screen
    /// only when that workspace is. Anything else answers `external` and the CLI runs `open`.
    func handleShowURL(_ req: [String: Any]) -> [String: Any] {
        guard let raw = req["url"] as? String, let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              settings.linksInApp, !Self.looksLikeSignIn(url) else { return ["ok": true, "external": true] }
        let caller = callerPane(token: req["token"] as? String, peerPID: req["_peerpid"] as? Int)
        guard let ws = caller?.workspace ?? model.selected else { return ["ok": true, "external": true] }
        let visible = ws.dock === model.selected?.dock
        let b = openInBrowser(url, in: ws, select: visible)
        if visible { NSApp.activate() }
        return ["ok": true, "external": false, "browser": b?.id ?? "", "workspace": ws.id]
    }

    // MARK: - Agent commands

    /// Who may run `op` on `b`: the agents' browsers, anything; a personal one only when the user
    /// shared it, and then only reading it.
    static let readOnlyOps: Set<String> = ["browser_snapshot", "browser_screenshot", "browser_scroll", "browser_close"]

    func browserDenial(_ b: BrowserPanel, op: String) -> String? {
        if b.profile == .agent { return nil }
        guard b.sharedWithAgents else {
            return "browser \(b.id) is the user's personal browser; agents can't use it unless the user "
                + "shares it (the key button in its toolbar). Use browser_open for a browser of your own."
        }
        if b.markdown != nil, b.allowsDraftChanges, op == "browser_type" { return nil }
        if op == "browser_close" { return "only the user can close their personal browser" }
        return Self.readOnlyOps.contains(op) ? nil : "the user shared browser \(b.id) read-only (snapshot, screenshot, scroll)"
    }

    var allBrowsers: [BrowserPanel] {
        model.projects.flatMap { $0.dock.tabs } + model.workspaces.flatMap { $0.localDock.tabs }
    }

    func browserInfo(_ b: BrowserPanel) -> [String: Any] {
        let ws = b.workspace
        return ["id": b.id, "workspace": ws?.id ?? "", "project": b.project?.name ?? "",
                "url": b.url?.absoluteString ?? "", "title": b.title, "profile": b.profile.rawValue,
                "shared": b.sharedWithAgents, "agentAccess": b.profile == .agent ? "full" : (b.sharedWithAgents ? (b.allowsDraftChanges ? "edit-draft" : "read-only") : "none")]
    }

    /// The browser a request names (`browser`), else the calling pane's workspace's, else the
    /// selected workspace's agent browser.
    func targetBrowser(_ req: [String: Any], caller: Workspace?) -> BrowserPanel? {
        let available = (caller?.dock.tabs ?? allBrowsers).filter { !$0.isUsage }
        if let id = req["browser"] as? String, !id.isEmpty { return available.first { $0.id == id } }
        if let active = (caller ?? model.selected)?.browser, active.profile == .agent || active.sharedWithAgents {
            return active
        }
        return available.last { $0.profile == .agent }
    }

    /// The browser_* commands. Answered through `reply` (page work is asynchronous); the returned
    /// closure runs if the client hangs up first.
    func handleBrowser(_ req: [String: Any], reply: @escaping ([String: Any]) -> Void) -> () -> Void {
        let op = req["cmd"] as? String ?? ""
        func fail(_ e: String) { reply(["ok": false, "error": e]) }
        let caller = callerPane(token: req["token"] as? String, peerPID: req["_peerpid"] as? Int)?.workspace
        if req["token"] != nil && caller == nil { fail("unknown terminal"); return {} }
        switch op {
        case "browser_list":
            reply(["ok": true, "browsers": (caller?.dock.tabs ?? allBrowsers).filter { !$0.isUsage }.map(browserInfo)])
            return {}
        case "browser_open":
            guard !needsProject else { fail("Open a project first."); return {} }
            guard let raw = req["url"] as? String, let url = BrowserPanel.url(from: raw) else { fail("browser_open needs url"); return {} }
            var project = model.project(caller?.projectID)
            if let name = req["project"] as? String, !name.isEmpty {
                guard let p = model.projects.first(where: { $0.name == name || $0.id == name }),
                      caller == nil || caller?.projectID == p.id else { fail("project unavailable"); return {} }
                project = p
            }
            if url.isFileURL, project == nil, caller == nil { fail("local files need a project"); return {} }
            if url.isMarkdownFile, let caller {
                let file = url.standardizedFileURL.resolvingSymlinksInPath()
                let check = BrowserPanel(profile: .personal)
                wire(check, in: caller)
                guard check.isAuthorizedFile(file), let tab = openMarkdown(file, in: caller) else {
                    fail("cannot open Markdown outside the project or unreadable file"); return {}
                }
                reply(["ok": true, "browser": tab.id, "url": file.absoluteString, "title": tab.title,
                       "workspace": caller.id, "agentAccess": browserInfo(tab)["agentAccess"] ?? "none"])
                return {}
            }
            let b: BrowserPanel
            if let caller {
                b = attachBrowser(to: caller, profile: .agent, url: nil)
            } else {
                b = newBrowserWorkspace(nil, project: project, profile: .agent, select: false)
            }
            return navigate(b, url, reply: reply)
        default:
            break
        }
        guard let b = targetBrowser(req, caller: caller) else {
            fail((req["browser"] as? String).map { "no such browser: \($0)" } ?? "no agent browser open; call browser_open first")
            return {}
        }
        if b.markdown != nil && caller == nil { fail("Markdown needs a project terminal"); return {} }
        if let denial = browserDenial(b, op: op) { fail(denial); return {} }
        if let doc = b.markdown {
            if op == "browser_type", b.allowsDraftChanges, let text = req["text"] as? String {
                guard caller != nil, text.utf8.count <= 2 * 1024 * 1024 else { fail("invalid project draft"); return {} }
                doc.update(text)
                if b.hasView { b.view.displayDraft() }
                reply(["ok": true, "browser": b.id, "saved": false])
                return {}
            }
            guard op == "browser_snapshot" else { fail("Markdown supports snapshot or explicitly allowed draft edits"); return {} }
            reply(["ok": true, "browser": b.id, "title": b.title, "url": doc.url.absoluteString, "snapshot": doc.source])
            return {}
        }
        // A hidden or hibernated browser still has to exist to be driven: make its view (WebKit)
        // now; a hibernated one reloads its page first.
        let woke = !b.hasView
        _ = b.view
        if op != "browser_close" && op != "browser_console" && op != "browser_navigate" {
            b.ensureWebView()
        }
        scheduleHibernation(b)
        if woke, b.url != nil, !["browser_navigate", "browser_console", "browser_close"].contains(op) {
            var started = false
            let go: () -> Void = { [weak self, weak b] in
                guard !started, let self, let b else { return }
                started = true
                _ = self.runBrowserOp(op, b, req, reply)
            }
            b.loadWaiters.append { _, _ in go() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { go() }
            return { started = true }
        }
        return runBrowserOp(op, b, req, reply)
    }

    /// A browser out of sight this long gives WebKit back (about 65 MB): its URL stays, and it
    /// reloads when shown or driven again. Scroll position and unsent form text are lost.
    static var hibernateAfter: TimeInterval { Double(ProcessInfo.processInfo.environment["FSTERM_HIBERNATE_AFTER"] ?? "") ?? 5 * 60 }

    /// (Re)start the countdown for `b`, or cancel it when `b` is on screen. Event-driven: no timer
    /// runs while nothing is hidden.
    func scheduleHibernation(_ b: BrowserPanel?) {
        guard let b else { return }
        b.hibernateWork?.cancel()
        b.hibernateWork = nil
        if b.isUsage && b !== model.selected?.browser { b.tearDown(); return }
        guard b.hasView, settings.hibernateBrowsers, b !== model.selected?.browser else { return }
        let work = DispatchWorkItem { [weak self, weak b] in
            MainActor.assumeIsolated {
                guard let self, let b, b.hasView, b !== self.model.selected?.browser else { return }
                if !b.loadWaiters.isEmpty || b.hasPopups { return self.scheduleHibernation(b) }
                b.tearDown()
            }
        }
        b.hibernateWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hibernateAfter, execute: work)
    }

    private func runBrowserOp(_ op: String, _ b: BrowserPanel, _ req: [String: Any],
                              _ reply: @escaping ([String: Any]) -> Void) -> () -> Void {
        func fail(_ e: String) { reply(["ok": false, "error": e]) }
        switch op {
        case "browser_navigate":
            guard let raw = req["url"] as? String, let url = BrowserPanel.url(from: raw) else { fail("browser_navigate needs url"); return {} }
            return navigate(b, url, reply: reply)
        case "browser_snapshot":
            runInWorld(b, Self.snapshotJS, args: [:]) { r, e in
                guard let d = r as? [String: Any] else { return fail(e ?? "snapshot failed") }
                reply(["ok": true, "browser": b.id, "url": d["url"] ?? "", "title": d["title"] ?? "", "snapshot": d["tree"] ?? ""])
            }
        case "browser_screenshot":
            b.screenshot { [weak self] data in
                guard let data, let self else { return fail("screenshot failed") }
                let path = (req["path"] as? String).map { ($0 as NSString).expandingTildeInPath }
                    ?? self.paths.stateDir.appendingPathComponent("screenshots/\(b.id.prefix(8))-\(Int(Date().timeIntervalSince1970 * 1000)).png").path
                do {
                    try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    try data.write(to: URL(fileURLWithPath: path))
                    reply(["ok": true, "browser": b.id, "path": path, "bytes": data.count])
                } catch { fail("can't write \(path): \(error.localizedDescription)") }
            }
        case "browser_click":
            runInWorld(b, Self.clickJS, args: ["ref": req["ref"] ?? NSNull(), "selector": req["selector"] ?? NSNull()]) { r, e in
                guard let s = r as? String, e == nil else { return fail(e ?? "click failed") }
                s.hasPrefix("error:") ? fail(String(s.dropFirst(6))) : reply(["ok": true, "clicked": s])
            }
        case "browser_type":
            guard let text = req["text"] as? String else { fail("browser_type needs text"); return {} }
            runInWorld(b, Self.typeJS, args: ["ref": req["ref"] ?? NSNull(), "selector": req["selector"] ?? NSNull(),
                                              "text": text, "submit": req["submit"] as? Bool ?? false]) { r, e in
                guard let s = r as? String, e == nil else { return fail(e ?? "type failed") }
                s.hasPrefix("error:") ? fail(String(s.dropFirst(6))) : reply(["ok": true, "typed": s])
            }
        case "browser_scroll":
            runInWorld(b, Self.scrollJS, args: ["ref": req["ref"] ?? NSNull(), "dx": req["dx"] as? Double ?? 0,
                                                "dy": req["dy"] as? Double ?? 600]) { r, e in
                guard let d = r as? [String: Any], e == nil else { return fail(e ?? "scroll failed") }
                reply(["ok": true, "scrollX": d["x"] ?? 0, "scrollY": d["y"] ?? 0, "height": d["h"] ?? 0])
            }
        case "browser_evaluate":
            guard let code = req["code"] as? String else { fail("browser_evaluate needs code"); return {} }
            evaluate(b, code) { r, e in
                if let e { return fail(e) }
                reply(["ok": true, "result": Self.jsonText(r)])
            }
        case "browser_console":
            let lines = b.profile == .agent ? b.console : []
            if req["clear"] as? Bool == true { b.console = [] }
            reply(["ok": true, "browser": b.id, "lines": lines])
        case "browser_close":
            closeTab(b)
            reply(["ok": true])
        default:
            fail("unknown command")
        }
        return {}
    }

    private func navigate(_ b: BrowserPanel, _ url: URL, reply: @escaping ([String: Any]) -> Void) -> () -> Void {
        _ = b.view  // WebKit starts here, even for a background browser
        scheduleHibernation(b)
        var done = false
        let finish: (Bool, String?) -> Void = { [weak b] ok, err in
            guard !done, let b else { return }
            done = true
            var r: [String: Any] = ["ok": ok, "browser": b.id, "url": b.webView?.url?.absoluteString ?? b.url?.absoluteString ?? "",
                                    "title": b.webView?.title ?? b.title,
                                    "workspace": b.workspace?.id ?? ""]
            if let err { r["error"] = err }
            reply(r)
        }
        b.loadWaiters.append(finish)
        if let err = b.open(url, typed: false) {
            b.loadWaiters.removeAll()
            finish(false, err)
            return {}
        }
        // Slow pages: answer anyway after 20s (the page keeps loading).
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { finish(true, "still loading after 20s") }
        return { done = true }
    }

    /// Our scripts run in their own world: the page can't see the refs or intercept them.
    private func runInWorld(_ b: BrowserPanel, _ body: String, args: [String: Any], _ done: @escaping (Any?, String?) -> Void) {
        guard let wv = b.webView else { return done(nil, "browser not ready") }
        wv.callAsyncJavaScript(body, arguments: args, in: nil, in: BrowserPanel.world) { result in
            switch result {
            case .success(let v): done(v, nil)
            case .failure(let e): done(nil, Self.jsError(e))
            }
        }
    }

    /// Agent code runs in the page's own world (it needs the app's state). As an expression first
    /// (`document.title`), then as a function body (`const x = …; return x`).
    private func evaluate(_ b: BrowserPanel, _ code: String, _ done: @escaping (Any?, String?) -> Void) {
        guard let wv = b.webView else { return done(nil, "browser not ready") }
        wv.callAsyncJavaScript("return await (\n\(code)\n)", arguments: [:], in: nil, in: .page) { result in
            switch result {
            case .success(let v): done(v, nil)
            case .failure:
                wv.callAsyncJavaScript(code, arguments: [:], in: nil, in: .page) { second in
                    switch second {
                    case .success(let v): done(v, nil)
                    case .failure(let e): done(nil, Self.jsError(e))
                    }
                }
            }
        }
    }

    nonisolated static func jsError(_ e: Error) -> String {
        let ns = e as NSError
        return (ns.userInfo["WKJavaScriptExceptionMessage"] as? String) ?? ns.localizedDescription
    }

    nonisolated static func jsonText(_ v: Any?) -> String {
        guard let v, !(v is NSNull) else { return "undefined" }
        if let s = v as? String { return s }
        if JSONSerialization.isValidJSONObject(v), let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys]) {
            return String(decoding: d, as: UTF8.self)
        }
        return "\(v)"
    }

    // MARK: - Page scripts (isolated world)

    /// A compact outline of the page: headings, text, and numbered interactive elements ([n]) that
    /// click / type / scroll address by ref.
    static let snapshotJS = """
    const refs = []; window.__fsRefs = refs;
    const out = [];
    const MAX = 1500;
    const isVisible = el => {
      const r = el.getBoundingClientRect();
      if (r.width === 0 && r.height === 0) return false;
      const s = getComputedStyle(el);
      return s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0';
    };
    const INTERACTIVE = 'a[href],button,input,select,textarea,summary,[role=button],[role=link],[role=checkbox],[role=radio],[role=tab],[role=menuitem],[role=switch],[role=option],[contenteditable=""],[contenteditable=true],[onclick]';
    const clean = s => (s || '').replace(/\\s+/g, ' ').trim();
    const label = el => clean(el.getAttribute('aria-label') || el.getAttribute('alt') || el.getAttribute('title') ||
      (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA' ? (el.value || el.getAttribute('placeholder')) : el.innerText) ||
      el.getAttribute('placeholder') || el.getAttribute('name')).slice(0, 140);
    const walk = (el, depth) => {
      for (const c of el.childNodes) {
        if (out.length >= MAX) return;
        if (c.nodeType === 3) {
          const t = clean(c.textContent);
          if (t) out.push('  '.repeat(depth) + t.slice(0, 300));
          continue;
        }
        if (c.nodeType !== 1) continue;
        const tag = c.tagName.toLowerCase();
        if (['script', 'style', 'noscript', 'template', 'svg', 'head'].includes(tag)) continue;
        if (!isVisible(c)) continue;
        if (c.matches(INTERACTIVE)) {
          refs.push(c);
          let role = c.getAttribute('role') || tag;
          if (tag === 'input') role += '[' + (c.type || 'text') + ']';
          let line = '  '.repeat(depth) + '[' + refs.length + '] ' + role + ' "' + label(c) + '"';
          if (tag === 'a') line += ' -> ' + (c.getAttribute('href') || '').slice(0, 200);
          if (c.disabled) line += ' (disabled)';
          if (c.checked) line += ' (checked)';
          out.push(line);
          continue;
        }
        if (/^h[1-6]$/.test(tag)) { out.push('  '.repeat(depth) + '#'.repeat(+tag[1]) + ' ' + label(c)); continue; }
        if (tag === 'img') { const a = clean(c.alt); if (a) out.push('  '.repeat(depth) + 'img "' + a.slice(0, 100) + '"'); continue; }
        if (tag === 'iframe') { out.push('  '.repeat(depth) + 'iframe ' + (c.src || '').slice(0, 200)); continue; }
        const landmark = ['main', 'nav', 'header', 'footer', 'form', 'dialog', 'section', 'ul', 'ol', 'table'].includes(tag);
        if (landmark) out.push('  '.repeat(depth) + tag + ':');
        walk(c, depth + (landmark ? 1 : 0));
      }
    };
    if (document.body) walk(document.body, 0);
    if (out.length >= MAX) out.push('… (truncated)');
    return { url: location.href, title: document.title, tree: out.join('\\n') };
    """

    static let findJS = """
    const find = (ref, selector) => {
      if (selector) return document.querySelector(selector);
      const refs = window.__fsRefs || [];
      const el = refs[(+ref) - 1];
      return el && el.isConnected ? el : null;
    };
    """

    static let clickJS = findJS + """
    const el = find(ref, selector);
    if (!el) return 'error:element not found (take a new browser_snapshot)';
    el.scrollIntoView({ block: 'center', inline: 'center' });
    const r = el.getBoundingClientRect();
    const opts = { bubbles: true, cancelable: true, view: window, clientX: r.x + r.width / 2, clientY: r.y + r.height / 2 };
    el.dispatchEvent(new PointerEvent('pointerdown', opts));
    el.dispatchEvent(new MouseEvent('mousedown', opts));
    el.dispatchEvent(new PointerEvent('pointerup', opts));
    el.dispatchEvent(new MouseEvent('mouseup', opts));
    if (el.focus) el.focus();
    el.click();
    return (el.tagName.toLowerCase() + ' ' + (el.innerText || el.value || el.getAttribute('aria-label') || '')).trim().slice(0, 120);
    """

    static let typeJS = findJS + """
    const el = find(ref, selector) || document.activeElement;
    if (!el || el === document.body) return 'error:element not found (take a new browser_snapshot)';
    el.scrollIntoView({ block: 'center' });
    el.focus();
    if (el.isContentEditable) {
      document.execCommand('selectAll', false, null);
      document.execCommand('insertText', false, text);
    } else {
      const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : el.tagName === 'SELECT' ? HTMLSelectElement.prototype : HTMLInputElement.prototype;
      const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
      setter.call(el, text);
      el.dispatchEvent(new Event('input', { bubbles: true }));
      el.dispatchEvent(new Event('change', { bubbles: true }));
    }
    if (submit) {
      const k = { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true };
      el.dispatchEvent(new KeyboardEvent('keydown', k));
      el.dispatchEvent(new KeyboardEvent('keypress', k));
      el.dispatchEvent(new KeyboardEvent('keyup', k));
      if (el.form) { el.form.requestSubmit ? el.form.requestSubmit() : el.form.submit(); }
    }
    return el.tagName.toLowerCase() + (submit ? ' (submitted)' : '');
    """

    static let scrollJS = findJS + """
    if (ref) { const el = find(ref, null); if (el) el.scrollIntoView({ block: 'center' }); }
    else window.scrollBy(dx, dy);
    return { x: Math.round(scrollX), y: Math.round(scrollY), h: document.documentElement.scrollHeight };
    """
}
