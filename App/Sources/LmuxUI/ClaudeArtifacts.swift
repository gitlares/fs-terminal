import AppKit
import LmuxTokens
import SwiftUI
import WebKit

private typealias T = LmuxTokens

// FS Terminal: the Artifacts popover, a native list of the user's Claude artifacts.
//
// When the user is signed in to claude.ai in the side browser, the list is claude.ai's own
// gallery (claude.ai/artifacts) as their browser shows it: FS Terminal loads that page with the
// same session in a hidden web view, reads the artifact links on it (address and title), and
// closes the web view. It reads no cookie, token or password and calls no claude.ai endpoint of
// its own; signed out, it offers claude.ai's sign-in in the side browser. The list is cached
// (stateDir/claude-artifacts.json, 0600) and refreshed when the popover opens, at most every 10
// minutes unless asked. Artifacts opened here (Artifacts.swift) are listed too.

public struct ClaudeArtifact: Codable, Equatable, Identifiable {
    public var url: String
    public var title: String
    public var id: String { url }
}

public enum ArtifactListStatus: Equatable {
    case idle, loading, signedOut
    case failed(String)
}

private struct ClaudeArtifactsCache: Codable {
    var at: Date
    var items: [ClaudeArtifact]
}

/// Reads claude.ai's artifacts gallery in a hidden web view with the user's own session.
@MainActor
final class ArtifactGalleryReader {
    private var webView: WKWebView?
    private var timer: Timer?
    private var done: ((Result<[ClaudeArtifact], ArtifactListError>) -> Void)?
    private var polls = 0
    private var lastCount = -1
    private var stable = 0

    struct ArtifactListError: Error, Equatable { let signedOut: Bool; let message: String }

    /// Links to one artifact, deduplicated, with the link's own text as the title.
    private static let script = #"""
    (function () {
      var p = location.pathname;
      if (/\/(login|signin|sign-in|oauth)/.test(p) || location.hostname !== 'claude.ai') return JSON.stringify({ signin: true });
      var seen = {}, items = [];
      document.querySelectorAll('a[href*="/artifact/"]').forEach(function (a) {
        var m = (a.href || '').match(/^https:\/\/claude\.ai\/((?:[\w-]+\/)*artifact\/[A-Za-z0-9_-]+)/);
        if (!m || seen[m[1]]) return;
        seen[m[1]] = 1;
        var t = (a.getAttribute('aria-label') || a.innerText || a.title || '').trim().split('\n')[0];
        t = t.replace(/\s+(Artifact|Artefact|Artefacto)$/i, '');
        items.push({ u: 'https://claude.ai/' + m[1], t: t.slice(0, 200) });
      });
      return JSON.stringify({ signin: false, ready: document.readyState === 'complete', items: items });
    })();
    """#

    func read(_ completion: @escaping (Result<[ClaudeArtifact], ArtifactListError>) -> Void) {
        done = completion
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()  // the side browser's own session (personal profile)
        cfg.applicationNameForUserAgent = "FSTerminal/0.1"
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 1600), configuration: cfg)
        webView = wv
        wv.load(URLRequest(url: BrowserPanel.artifactsGallery))
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    private func poll() {
        polls += 1
        guard polls <= 25, let wv = webView else {
            finish(.failure(.init(signedOut: false, message: "claude.ai didn't answer. Try ↻ again.")))
            return
        }
        wv.evaluateJavaScript(Self.script) { [weak self] value, _ in
            MainActor.assumeIsolated {
                guard let self, self.done != nil,
                      let json = (value as? String)?.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return }
                if obj["signin"] as? Bool == true {
                    self.finish(.failure(.init(signedOut: true, message: "Sign in to claude.ai to list your artifacts.")))
                    return
                }
                let raw = obj["items"] as? [[String: String]] ?? []
                let items = raw.compactMap { d -> ClaudeArtifact? in
                    guard let u = d["u"] else { return nil }
                    return ClaudeArtifact(url: u, title: d["t"] ?? "")
                }
                // Done once the page has loaded and the list stopped growing for 2 seconds.
                self.stable = items.count == self.lastCount ? self.stable + 1 : 0
                self.lastCount = items.count
                if obj["ready"] as? Bool == true, self.stable >= 2, !items.isEmpty || self.polls >= 12 {
                    self.finish(.success(items))
                }
            }
        }
    }

    private func finish(_ result: Result<[ClaudeArtifact], ArtifactListError>) {
        timer?.invalidate()
        timer = nil
        webView?.stopLoading()
        webView = nil  // its web process goes away with it
        let d = done
        done = nil
        d?(result)
    }
}

extension LmuxController {
    static let artifactsRefreshInterval: TimeInterval = 600

    var claudeArtifactsFile: URL { paths.stateDir.appendingPathComponent("claude-artifacts.json") }

    func loadClaudeArtifacts() {
        BrowserPanel.focusArtifacts = settings.claudeArtifacts
        guard let data = try? Data(contentsOf: claudeArtifactsFile),
              let cache = try? JSONDecoder().decode(ClaudeArtifactsCache.self, from: data) else { return }
        model.claudeArtifacts = cache.items
        model.claudeArtifactsAt = cache.at
    }

    public func refreshClaudeArtifacts(force: Bool = false) {
        guard model.hasActiveClaude, settings.claudeArtifacts, !headless, model.claudeArtifactsStatus != .loading else { return }
        if !force, let t = model.claudeArtifactsAt, Date().timeIntervalSince(t) < Self.artifactsRefreshInterval { return }
        model.claudeArtifactsStatus = .loading
        let reader = ArtifactGalleryReader()
        artifactReader = reader
        reader.read { [weak self] result in
            guard let self else { return }
            self.artifactReader = nil
            switch result {
            case .success(let items):
                NSLog("lmux: %d artifacts read from claude.ai", items.count)
                self.model.claudeArtifacts = items
                self.model.claudeArtifactsAt = Date()
                self.model.claudeArtifactsStatus = .idle
                self.saveClaudeArtifacts()
            case .failure(let e):
                NSLog("lmux: artifacts list: %@", e.message)
                self.model.claudeArtifactsStatus = e.signedOut ? .signedOut : .failed(e.message)
                if e.signedOut { self.model.claudeArtifacts = []; try? FileManager.default.removeItem(at: self.claudeArtifactsFile) }
            }
        }
    }

    private func saveClaudeArtifacts() {
        let cache = ClaudeArtifactsCache(at: model.claudeArtifactsAt ?? Date(), items: model.claudeArtifacts)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: claudeArtifactsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: claudeArtifactsFile.path)
    }
}

/// The titlebar's Artifacts button: a native list of the user's artifacts.
struct ArtifactsMenuButton: View {
    let model: AppModel
    let controller: LmuxController
    @State private var hover = false
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle((hover || open ? T.Colors.titlebarIconHover : T.Colors.titlebarIcon).color)
                .frame(width: T.Layout.titlebarButtonSize, height: T.Layout.titlebarButtonSize)
                .background(RoundedRectangle(cornerRadius: T.Radius.control).fill(hover || open ? T.Colors.controlHover.color : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Your Claude artifacts")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ArtifactsPopover(model: model, controller: controller) { open = false }
        }
    }
}

struct ArtifactsPopover: View {
    let model: AppModel
    let controller: LmuxController
    let dismiss: () -> Void
    @State private var query = ""

    private var listed: Bool { controller.settings.claudeArtifacts }

    /// claude.ai's list first (when signed in), then the ones opened here that it doesn't have.
    private var items: [ClaudeArtifact] {
        var all = listed ? model.claudeArtifacts : []
        let known = Set(all.map(\.url))
        all += model.recentArtifacts.filter { !known.contains($0.url) }.map { ClaudeArtifact(url: $0.url, title: $0.title) }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? all : all.filter { $0.title.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Artifacts").font(.system(size: 13, weight: .semibold))
                Spacer()
                if model.claudeArtifactsStatus == .loading {
                    ProgressView().controlSize(.small)
                } else if listed {
                    Button { controller.refreshClaudeArtifacts(force: true) } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless)
                        .help("Read the list from claude.ai again")
                }
            }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)
            TextField("Search", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 12).padding(.bottom, 8)
            Divider()
            if items.isEmpty {
                Text(emptyText)
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(items) { a in
                            ArtifactRow(artifact: a) {
                                if let u = URL(string: a.url) { controller.openArtifact(u) }
                                dismiss()
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 380)
            }
            Divider()
            HStack {
                if listed, model.claudeArtifactsStatus == .signedOut {
                    Button("Sign in to claude.ai") { controller.openArtifact(BrowserPanel.claudeSignIn); dismiss() }
                        .buttonStyle(.link).font(.system(size: 11))
                } else {
                    Text(statusText).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button("claude.ai") { controller.openArtifact(BrowserPanel.artifactsGallery); dismiss() }
                    .buttonStyle(.link).font(.system(size: 11))
                    .help("Your artifacts gallery on claude.ai")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .frame(width: 340)
        .onAppear { controller.refreshClaudeArtifacts() }
    }

    private var emptyText: String {
        if !query.isEmpty { return "No artifact matches “\(query)”." }
        if model.claudeArtifactsStatus == .loading { return "Reading your artifacts from claude.ai…" }
        if model.claudeArtifactsStatus == .signedOut { return "Sign in to claude.ai in the side browser to see your artifacts here." }
        return "No artifacts yet."
    }

    private var statusText: String {
        guard listed else { return "Opened here" }
        switch model.claudeArtifactsStatus {
        case .loading: return "Reading claude.ai…"
        case .signedOut: return ""
        case .failed(let why): return why
        case .idle:
            guard let t = model.claudeArtifactsAt else { return "" }
            return "claude.ai · " + t.formatted(.relative(presentation: .named))
        }
    }
}

private struct ArtifactRow: View {
    let artifact: ClaudeArtifact
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                Text(artifact.title.isEmpty ? artifact.url : artifact.title)
                    .font(.system(size: 12.5)).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(hover ? T.Colors.controlHover.color : .clear).padding(.horizontal, 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
