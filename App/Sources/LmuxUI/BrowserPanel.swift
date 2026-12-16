import AppKit
import SwiftUI
import LmuxTokens
import Observation
import WebKit

private typealias T = LmuxTokens

// FS Terminal: a browser docked beside a workspace's panes (or filling it). WebKit is touched only
// when a browser is shown: a panel restored from layout.json is just a URL until then, and closing
// it drops its WKWebView (the WebContent process goes with the last one).
//
// Two cookie jars, never mixed:
//   personal  WKWebsiteDataStore.default(): the user's logins (claude.ai, artifacts). Agents can't
//             drive it; the user may share it read-only (snapshot / screenshot / scroll) until closed.
//   agent     a separate persistent store: what agents open (`fsterm browser open`, MCP). Full
//             automation, none of the user's cookies.

public enum BrowserProfile: String, Codable {
    case personal, agent
}

@MainActor @Observable
public final class BrowserPanel: SplitRatio {
    public let id: String
    public let profile: BrowserProfile
    /// Share of the workspace given to the terminal side (the browser takes the rest).
    public var ratio: CGFloat = 0.5
    /// The browser fills the workspace; its panes keep running, hidden.
    public var maximized = false
    /// A personal browser the user opened to agents (read-only), until it closes. Never saved.
    public var sharedWithAgents = false
    var allowsDraftChanges = false
    public internal(set) var url: URL?
    public internal(set) var title = ""
    public internal(set) var canGoBack = false
    public internal(set) var canGoForward = false
    public internal(set) var isLoading = false

    var isUsage = false
    var markdown: MarkdownDocument?
    @ObservationIgnored weak var controller: LmuxController?
    @ObservationIgnored weak var project: Project?
    @ObservationIgnored weak var looseWorkspace: Workspace?
    var workspace: Workspace? {
        guard let project else { return looseWorkspace }
        guard let model = controller?.model else { return nil }
        if let selected = model.selected, selected.projectID == project.id { return selected }
        return model.workspaces.first { $0.projectID == project.id }
    }
    @ObservationIgnored public private(set) var webView: WKWebView?
    @ObservationIgnored private var delegate: BrowserDelegate?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var _view: BrowserView?
    /// Console lines (agent profile only), newest last, capped.
    @ObservationIgnored var console: [String] = []
    /// Called when the URL or layout changes (layout.json).
    @ObservationIgnored var onChange: (() -> Void)?
    /// The page or its title changed (personal browsers: recent artifacts).
    @ObservationIgnored var onPage: ((URL, String) -> Void)?
    /// Waiting for the current navigation to end (`browser_navigate`): ok, error.
    @ObservationIgnored var loadWaiters: [(Bool, String?) -> Void] = []
    /// Asked before a local file outside the workspace's folders is shown (nil: refuse).
    @ObservationIgnored var confirmFile: ((URL) -> Bool)?
    /// Pending hibernation (a hidden browser gives WebKit back after a while; see Browser.swift).
    @ObservationIgnored var hibernateWork: DispatchWorkItem?
    /// A sign-in popup is open: never hibernate under it.
    var hasPopups: Bool { delegate?.hasPopups ?? false }

    static let consoleCap = 300
    /// Artifacts popover: the user's Claude artifacts (claude.ai/artifacts lists them all).
    static let artifactsGallery = URL(string: "https://claude.ai/artifacts")!
    static let claudeSignIn = URL(string: "https://claude.ai/login")!
    /// The agents' cookie jar (fixed, so their localhost logins survive a relaunch).
    static let agentStore = UUID(uuidString: "0F5E7E12-6A0B-4B8B-9C1F-5A6E2B7C9D01")!
    /// Isolated JavaScript world for snapshot / click / type: page scripts can't see or spoof it.
    static let world = WKContentWorld.world(name: "fsterminal")

    public init(id: String = UUID().uuidString, profile: BrowserProfile, url: URL? = nil) {
        self.id = id
        self.profile = profile
        self.url = url
    }

    /// FS Terminal: show a Claude artifact's page as the artifact alone (Settings → List my Claude
    /// artifacts). The page keeps working as claude.ai made it, signed in as the user: the frame
    /// holding the artifact (the page's largest iframe) is only laid over the rest of the page.
    /// It doesn't depend on claude.ai's markup, and does nothing where there is no such frame
    /// (a sign-in page, an error).
    nonisolated(unsafe) static var focusArtifacts = true
    static let artifactFocusScript = #"""
    (function () {
      if (location.hostname !== 'claude.ai') return;
      var onArtifact = function () { return /\/artifact\/[^/]+/.test(location.pathname); };
      // Inline styles set through the CSSOM: claude.ai's CSP refuses an injected <style>.
      var fill = { position: 'fixed', inset: '0', width: '100vw', height: '100vh', 'max-width': 'none',
                   'max-height': 'none', margin: '0', border: '0', 'border-radius': '0', 'z-index': '2147483647',
                   background: '#fff' };
      var ticks = 0;
      function apply() {
        ticks++;
        if (!onArtifact()) return;
        var best = null, area = 60000;
        document.querySelectorAll('iframe').forEach(function (f) {
          if (f.hasAttribute('data-fsterm-focus')) { best = f; area = Infinity; return; }
          var a = f.clientWidth * f.clientHeight;
          if (a > area) { best = f; area = a; }
        });
        if (!best) return;
        best.setAttribute('data-fsterm-focus', '');
        for (var k in fill) {
          if (best.style.getPropertyValue(k) !== fill[k]) best.style.setProperty(k, fill[k], 'important');
        }
      }
      // Fast while the page settles, then a light check in case it redraws the frame.
      var fast = setInterval(function () {
        apply();
        if (ticks > 60) { clearInterval(fast); setInterval(apply, 2000); }
      }, 500);
    })();
    """#

    /// Blank tabs only need the address bar until their first navigation.
    var view: BrowserView {
        if let v = _view { return v }
        let v = BrowserView(panel: self)
        _view = v
        if isUsage || markdown != nil { return v }
        if let url { open(url, typed: false) }
        return v
    }

    var hasView: Bool { _view != nil }

    func ensureWebView() {
        guard !isUsage, webView == nil, markdown == nil, let v = _view else { return }
        v.attach(makeWebView())
    }

    private func makeWebView() -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = profile == .personal ? .default() : WKWebsiteDataStore(forIdentifier: Self.agentStore)
        // Honest: WebKit's own UA plus our name. No impersonation of Safari or Chrome.
        cfg.applicationNameForUserAgent = "FSTerminal/0.1"
        cfg.preferences.isElementFullscreenEnabled = true
        let d = BrowserDelegate(panel: self)
        if profile == .personal, Self.focusArtifacts {
            cfg.userContentController.addUserScript(WKUserScript(source: Self.artifactFocusScript, injectionTime: .atDocumentEnd,
                                                                 forMainFrameOnly: true))
        }
        if profile == .agent {
            cfg.userContentController.addUserScript(WKUserScript(source: Self.consoleCapture, injectionTime: .atDocumentStart,
                                                                 forMainFrameOnly: true))
            cfg.userContentController.add(d, name: "fsConsole")
        }
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.allowsBackForwardNavigationGestures = true
        wv.isInspectable = true  // the user's own Web Inspector (right-click → Inspect Element)
        wv.navigationDelegate = d
        wv.uiDelegate = d
        delegate = d
        observations = [
            wv.observe(\.url, options: [.new]) { [weak self] w, _ in MainActor.assumeIsolated { self?.syncState(w) } },
            wv.observe(\.title, options: [.new]) { [weak self] w, _ in MainActor.assumeIsolated { self?.syncState(w) } },
            wv.observe(\.canGoBack, options: [.new]) { [weak self] w, _ in MainActor.assumeIsolated { self?.syncState(w) } },
            wv.observe(\.canGoForward, options: [.new]) { [weak self] w, _ in MainActor.assumeIsolated { self?.syncState(w) } },
            wv.observe(\.isLoading, options: [.new]) { [weak self] w, _ in MainActor.assumeIsolated { self?.syncState(w) } },
        ]
        webView = wv
        return wv
    }

    private func syncState(_ w: WKWebView) {
        let before = (url, title)
        if let u = w.url, u != url { url = u; onChange?() }
        let t = w.title ?? ""
        if t != title { title = t }
        if profile == .personal, let u = url, !t.isEmpty, u != before.0 || t != before.1 { onPage?(u, t) }
        if canGoBack != w.canGoBack { canGoBack = w.canGoBack }
        if canGoForward != w.canGoForward { canGoForward = w.canGoForward }
        if isLoading != w.isLoading { isLoading = w.isLoading }
        _view?.refresh()
    }

    /// Free WebKit: the view leaves the window, the web view and its process go.
    func tearDown() {
        hibernateWork?.cancel()
        hibernateWork = nil
        observations.forEach { $0.invalidate() }
        observations = []
        if let wv = webView {
            wv.stopLoading()
            wv.navigationDelegate = nil
            wv.uiDelegate = nil
            wv.configuration.userContentController.removeAllScriptMessageHandlers()
            wv.removeFromSuperview()
        }
        finishLoad(ok: false, error: "browser closed")
        webView = nil
        delegate?.closePopups()
        delegate = nil
        _view?.removeFromSuperview()
        _view = nil
    }

    // MARK: - Navigation

    /// What the address bar (or an agent) asked for, as a URL: a scheme is kept, `localhost:3000`
    /// and IPs get http, anything with a dot gets https, the rest is a search.
    static func url(from input: String) -> URL? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("/") || s.hasPrefix("~/") {
            return URL(fileURLWithPath: (s as NSString).expandingTildeInPath)
        }
        let lower = s.lowercased()
        if let u = URL(string: s), let scheme = u.scheme?.lowercased(),
           ["http", "https", "file", "about"].contains(scheme) { return u }
        if lower.hasPrefix("localhost") || lower.hasPrefix("127.") || lower.hasPrefix("[::1]") || lower.hasPrefix("0.0.0.0") {
            return URL(string: "http://" + s)
        }
        if !s.contains(" "), s.contains("."), let u = URL(string: "https://" + s), u.host != nil { return u }
        var c = URLComponents(string: "https://duckduckgo.com/")!
        c.queryItems = [URLQueryItem(name: "q", value: s)]
        return c.url
    }

    /// Load `url`. A local file only shows when it is inside the workspace's project or pane
    /// folders, or the user says yes (`typed`: they asked for it themselves).
    @discardableResult
    func open(_ url: URL, typed: Bool = true) -> String? {
        if url.isFileURL {
            guard isAuthorizedFile(url) || (typed && confirmFile?(url) == true) else {
                return "local file outside this project's folders: \(url.path)"
            }
            self.url = url
            ensureWebView()
            guard let wv = webView else { return nil }
            wv.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            return nil
        }
        self.url = url
        ensureWebView()
        webView?.load(URLRequest(url: url))
        onChange?()
        return nil
    }

    /// Folders a local page may come from: the project's, and those of the workspace's panes.
    func isAuthorizedFile(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        var roots = project.map { [$0.path] } ?? []
        if let ws = workspace {
            if let p = ws.model?.project(ws.projectID) { roots.append(p.path) }
            roots += ws.panes.compactMap(\.cwd)
        }
        return roots.contains { root in
            let r = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath().path
            return path == r || path.hasPrefix(r.hasSuffix("/") ? r : r + "/")
        }
    }

    func finishLoad(ok: Bool, error: String?) {
        let waiters = loadWaiters
        loadWaiters = []
        for w in waiters { w(ok, error) }
    }

    func appendConsole(_ line: String) {
        console.append(line)
        if console.count > Self.consoleCap { console.removeFirst(console.count - Self.consoleCap) }
    }

    /// Page as PNG (what's on screen in the web view). A browser that isn't on screen (a hidden
    /// workspace, an agent's background one) is drawn in an offscreen window for the shot, then
    /// put back: WebKit only paints what is in a window.
    func screenshot(_ done: @escaping (Data?) -> Void) {
        guard let wv = webView else { return done(nil) }
        let v = view
        var host: NSWindow?
        let parent = v.superview
        if v.window == nil {
            let size = v.frame.width > 100 ? v.frame.size : NSSize(width: 1280, height: 800)
            let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size),
                             styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = FlippedView(frame: NSRect(origin: .zero, size: size))
            v.removeFromSuperview()
            v.frame = NSRect(origin: .zero, size: size)
            w.contentView?.addSubview(v)
            w.orderBack(nil)
            v.layoutSubtreeIfNeeded()
            host = w
        }
        let finish: (Data?) -> Void = { data in
            if let host {
                v.removeFromSuperview()
                parent?.addSubview(v)
                host.orderOut(nil)
                host.close()
            }
            done(data)
        }
        // A freshly hosted page needs a frame to paint.
        DispatchQueue.main.asyncAfter(deadline: .now() + (host == nil ? 0 : 0.3)) {
            wv.takeSnapshot(with: nil) { image, _ in
                guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return finish(nil) }
                finish(rep.representation(using: .png, properties: [:]))
            }
        }
    }

    /// Wraps console.* and page errors (agent profile only; the personal jar never gets this).
    static let consoleCapture = """
    (() => {
      const send = (level, args) => {
        try {
          const text = Array.from(args).map(a => {
            if (typeof a === 'string') return a;
            if (a instanceof Error) return a.stack || String(a);
            try { return JSON.stringify(a); } catch { return String(a); }
          }).join(' ').slice(0, 4000);
          window.webkit.messageHandlers.fsConsole.postMessage({ level, text });
        } catch {}
      };
      for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
        const orig = console[level];
        console[level] = function (...args) { send(level, args); return orig.apply(this, args); };
      }
      addEventListener('error', e => {
        if (!e.filename && e.message === 'Script error.') return;  // the same error, reported again without details
        send('error', [e.message + ' (' + (e.filename || '') + ':' + (e.lineno || 0) + ')']);
      });
      addEventListener('unhandledrejection', e => send('error', ['Unhandled rejection: ' + ((e.reason && e.reason.stack) || e.reason)]));
    })();
    """
}

/// WebKit's delegates for one panel (an NSObject, so the panel itself stays a plain class).
@MainActor
final class BrowserDelegate: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    weak var panel: BrowserPanel?
    private var popups: [NSWindow] = []
    var hasPopups: Bool { !popups.isEmpty }

    init(panel: BrowserPanel) { self.panel = panel }

    func closePopups() {
        for w in popups { w.close() }
        popups = []
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return decisionHandler(.cancel) }
        if ["http", "https", "about", "blob", "data", "file"].contains(scheme) { return decisionHandler(.allow) }
        // mailto:, tel:, app links: handed to the system only from a user's click.
        if action.navigationType == .linkActivated, ["mailto", "tel"].contains(scheme) { NSWorkspace.shared.open(url) }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        panel?.finishLoad(ok: true, error: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        panel?.finishLoad(ok: false, error: error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        panel?.finishLoad(ok: false, error: error.localizedDescription)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        panel?.appendConsole("[error] web content process terminated; reloading")
        webView.reload()
    }

    /// A target=_blank link opens here; a script's window.open (sign-in popups need their opener)
    /// gets a small window of its own that closes with the page's window.close().
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.navigationType == .linkActivated {
            if let url = action.request.url { webView.load(URLRequest(url: url)) }
            return nil
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 680),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let popup = WKWebView(frame: w.contentLayoutRect, configuration: configuration)
        popup.uiDelegate = self
        popup.navigationDelegate = self
        w.contentView = popup
        w.title = action.request.url?.host ?? ""
        w.center()
        w.makeKeyAndOrderFront(nil)
        popups.append(w)
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        guard let w = popups.first(where: { $0.contentView === webView }) else { return }
        w.close()
        popups.removeAll { $0 === w }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable () -> Void) {
        let a = NSAlert()
        a.messageText = frame.request.url?.host ?? "Page"
        a.informativeText = message
        a.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
        let a = NSAlert()
        a.messageText = frame.request.url?.host ?? "Page"
        a.informativeText = message
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Cancel")
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.canChooseDirectories = parameters.allowsDirectories
        completionHandler(p.runModal() == .OK ? p.urls : nil)
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let body = message.body as? [String: Any], let text = body["text"] as? String else { return }
            panel?.appendConsole("[\(body["level"] as? String ?? "log")] \(text)")
        }
    }
}

/// The browser's chrome: back, forward, reload, address, then screenshot, open in the default
/// browser, share with agents (personal only), maximize and close; the page below.
final class BrowserView: FlippedView, NSTextFieldDelegate {
    weak var panel: BrowserPanel?
    let bar = FlippedView()
    private var strip: NSHostingView<DockTabs>?
    private var usage: NSView?
    /// A single Claude artifact is showing: the page alone, no address bar or navigation (the tab
    /// strip's row keeps share, maximize and close). Any other address brings the bar back.
    private var artifactOnly = false
    private var compact: Bool { usage != nil || artifactOnly }
    private var document: MarkdownView?
    private var editing = false
    private lazy var mode = button("pencil", "Edit / Preview") { [weak self] in
        guard let self else { return }
        editing.toggle()
        document?.show(edit: editing)
        refresh()
    }
    private lazy var save = button("square.and.arrow.down", "Save Markdown (⌘S)") { [weak self] in
        self?.document?.doc.save()
    }
    let address = NSTextField()
    private var webView: WKWebView?
    private lazy var back = button("chevron.left", "Back") { [weak self] in self?.webView?.goBack() }
    private lazy var forward = button("chevron.right", "Forward") { [weak self] in self?.webView?.goForward() }
    private lazy var reload = button("arrow.clockwise", "Reload") { [weak self] in
        guard let w = self?.webView else { return }
        if w.isLoading { w.stopLoading() } else { w.reload() }
    }
    private lazy var more = button("ellipsis.circle", "Page actions") { [weak self] in self?.pageMenu() }

    private func pageMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if document == nil {
            let capture = menu.addItem(withTitle: "Copy Screenshot and Save to Downloads", action: #selector(screenshot), keyEquivalent: "")
            capture.target = self
            capture.isEnabled = webView != nil
        }
        let external = menu.addItem(withTitle: "Open in Default Browser", action: #selector(openExternal), keyEquivalent: "")
        external.target = self
        external.isEnabled = panel?.url != nil
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.maxY), in: more)
    }

    @objc private func openExternal() {
        if let u = panel?.url { NSWorkspace.shared.open(u) }
    }
    private lazy var share = button("person.badge.key", "Let agents read this page (snapshot, screenshot)") { [weak self] in
        guard let p = self?.panel else { return }
        if !p.sharedWithAgents, p.markdown != nil {
            let alert = NSAlert()
            alert.messageText = "Share this Markdown tab with project agents?"
            alert.informativeText = "Agents can see unsaved text. With editing enabled, they can replace the draft. Only you can save it here."
            alert.addButton(withTitle: "Read Only")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Edit Draft")
            let choice = alert.runModal()
            guard choice != .alertSecondButtonReturn else { return }
            p.allowsDraftChanges = choice == .alertThirdButtonReturn
        } else { p.allowsDraftChanges = false }
        p.sharedWithAgents.toggle()
        self?.refresh()
    }
    private lazy var maximize = button("arrow.up.left.and.arrow.down.right", "Fill terminal") { [weak self] in
        self?.onToggleMaximize?()
    }
    private let badge = NSTextField(labelWithString: "agent")
    var onClose: (() -> Void)?
    var onToggleMaximize: (() -> Void)?
    static let barHeight: CGFloat = 32

    init(panel: BrowserPanel) {
        self.panel = panel
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(bar)
        let tabs = NSHostingView(rootView: DockTabs(controller: panel.controller, dock: panel.workspace?.dock))
        tabs.sizingOptions = []
        strip = tabs
        addSubview(tabs)
        if panel.isUsage {
            let host = NSHostingView(rootView: UsageView(panel: panel))
            host.sizingOptions = []
            usage = host
            addSubview(host)
            for v: NSView in [back, forward, reload, address, more] { v.isHidden = true }
        } else if let doc = panel.markdown {
            let view = MarkdownView(doc)
            document = view
            addSubview(view)
            for v: NSView in [back, forward, reload, address] { v.isHidden = true }
            bar.addSubview(mode)
            bar.addSubview(save)
        }
        address.delegate = self
        address.placeholderString = "Address, localhost:3000 or search"
        address.font = .systemFont(ofSize: 12)
        address.bezelStyle = .roundedBezel
        address.lineBreakMode = .byTruncatingTail
        address.usesSingleLineMode = true
        address.cell?.isScrollable = true
        badge.font = .systemFont(ofSize: 10, weight: .medium)
        badge.textColor = T.Colors.textTertiary.nsColor
        badge.toolTip = "Agents' browser: its own cookies, none of yours"
        for v: NSView in [back, forward, reload, address, badge, more, share, maximize] { bar.addSubview(v) }
        badge.isHidden = panel.profile != .agent
        share.isHidden = panel.isUsage || panel.profile != .personal
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    func attach(_ wv: WKWebView) {
        webView = wv
        addSubview(wv)
        needsLayout = true
    }

    private func button(_ symbol: String, _ help: String, _ run: @escaping () -> Void) -> NSButton {
        let b = ClosureButton(run)
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)
        b.isBordered = false
        b.bezelStyle = .regularSquare
        b.imagePosition = .imageOnly
        b.contentTintColor = T.Colors.titlebarIcon.nsColor
        b.toolTip = help
        b.setAccessibilityLabel(help)
        return b
    }

    func displayDraft() { document?.show(edit: editing) }

    func refresh() {
        guard let p = panel else { return }
        if document != nil {
            mode.image = NSImage(systemSymbolName: editing ? "eye" : "pencil", accessibilityDescription: editing ? "Preview" : "Edit")
            mode.toolTip = editing ? "Preview Markdown" : "Edit Markdown"
        }
        let alone = document == nil && usage == nil && p.profile == .personal
            && (p.url.map { LmuxController.isClaudeArtifact($0) && LmuxController.isSingleArtifact($0) } ?? false)
        if alone != artifactOnly {
            artifactOnly = alone
            for v: NSView in [back, forward, reload, address, more] { v.isHidden = alone }
            needsLayout = true
            needsDisplay = true
        }
        back.isEnabled = p.canGoBack
        forward.isEnabled = p.canGoForward
        reload.image = NSImage(systemSymbolName: p.isLoading ? "xmark" : "arrow.clockwise", accessibilityDescription: "Reload")
        if window?.firstResponder !== address.currentEditor() {
            address.stringValue = p.url?.absoluteString ?? ""
        }
        share.contentTintColor = p.sharedWithAgents ? T.Colors.stateNeedsInput.nsColor : T.Colors.titlebarIcon.nsColor
        share.toolTip = p.sharedWithAgents ? "Shared with agents (read-only). Click to stop sharing."
            : "Let agents read this page (snapshot, screenshot)"
        if document != nil {
            share.toolTip = p.sharedWithAgents
                ? (p.allowsDraftChanges ? "Agents can edit draft. Stop sharing" : "Read-only. Stop sharing")
                : "Share Markdown with project agents"
            share.setAccessibilityLabel(share.toolTip)
        }
        maximize.image = NSImage(systemSymbolName: p.maximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                 accessibilityDescription: "Maximize")
    }

    override func layout() {
        super.layout()
        let h = Self.barHeight
        let top: CGFloat = compact ? 0 : 30
        let buttons: CGFloat = usage != nil ? 36 : artifactOnly ? 64 : bounds.width
        let stripWidth = compact ? max(0, bounds.width - buttons) : bounds.width
        strip?.frame = NSRect(x: 0, y: 0, width: stripWidth, height: 30)
        bar.frame = NSRect(x: bounds.width - buttons, y: top, width: buttons, height: h)
        let content = NSRect(x: 0, y: top + h, width: bounds.width, height: max(0, bounds.height - h - top))
        webView?.frame = content
        usage?.frame = content
        document?.frame = content
        if document != nil {
            mode.frame = NSRect(x: 6, y: 4, width: 24, height: 24)
            save.frame = NSRect(x: 34, y: 4, width: 24, height: 24)
        }
        let s: CGFloat = 24, y = (h - s) / 2
        var x: CGFloat = 6
        for b in [back, forward, reload] { b.frame = NSRect(x: x, y: y, width: s, height: s); x += s + 2 }
        var right = buttons - 6
        for b in [maximize, share, more] where !b.isHidden {
            right -= s
            b.frame = NSRect(x: right, y: y, width: s, height: s)
            right -= 2
        }
        if !badge.isHidden {
            badge.sizeToFit()
            right -= badge.frame.width + 4
            badge.frame.origin = NSPoint(x: right, y: (h - badge.frame.height) / 2)
            right -= 4
        }
        address.frame = NSRect(x: x + 4, y: (h - 22) / 2, width: max(40, right - x - 8), height: 22)
    }

    override func draw(_ dirtyRect: NSRect) {
        T.Colors.windowBackground.nsColor.setFill()
        bounds.intersection(dirtyRect).fill()
        T.Colors.separator.nsColor.setFill()
        NSRect(x: 0, y: Self.barHeight + (compact ? -1 : 29), width: bounds.width, height: 1).intersection(dirtyRect).fill()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if let p = panel, let u = BrowserPanel.url(from: address.stringValue) {
                if u.isMarkdownFile, p.profile == .personal, let ws = p.workspace {
                    p.controller?.openMarkdown(u, in: ws)
                    return true
                }
                if let err = p.open(u) { NSSound.beep(); NSLog("fsterminal: %@", err) }
                window?.makeFirstResponder(webView)
            }
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            address.stringValue = panel?.url?.absoluteString ?? ""
            window?.makeFirstResponder(webView)
            return true
        }
        return false
    }

    func focusAddress() {
        window?.makeFirstResponder(address)
        address.currentEditor()?.selectAll(nil)
    }

    @objc private func screenshot() {
        panel?.screenshot { data in
            guard let data else { return NSSound.beep() }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setData(data, forType: .png)
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
            try? data.write(to: dir.appendingPathComponent("FS Terminal \(f.string(from: Date())).png"))
        }
    }
}

/// An NSButton that runs a closure.
final class ClosureButton: NSButton {
    private let run: () -> Void
    init(_ run: @escaping () -> Void) {
        self.run = run
        super.init(frame: .zero)
        target = self
        action = #selector(fire)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}
