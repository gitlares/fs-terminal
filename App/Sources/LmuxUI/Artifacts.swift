import AppKit
import LmuxTokens
import SwiftUI

private typealias T = LmuxTokens

// FS Terminal: the Artifacts button. Claude artifacts the user's side browser showed (what Claude
// Code opened, a ⌘-clicked link, a page from the gallery) are remembered here as metadata only:
// address (without its query, which can hold a share key), title and when. Nothing is fetched
// from claude.ai and no credential is read: the full list is claude.ai's own gallery, opened in
// the side browser with the user's session (or its sign-in page).

public struct RecentArtifact: Codable, Equatable, Identifiable {
    public var url: String
    public var title: String
    public var openedAt: Date
    public var id: String { url }
}

extension LmuxController {
    static let recentArtifactsCap = 30
    static let claudeCodeGallery = URL(string: "https://claude.ai/code/artifacts")!

    var recentArtifactsFile: URL { paths.stateDir.appendingPathComponent("artifacts.json") }

    func loadRecentArtifacts() {
        guard let data = try? Data(contentsOf: recentArtifactsFile),
              let list = try? JSONDecoder().decode([RecentArtifact].self, from: data) else { return }
        model.recentArtifacts = list
    }

    private func saveRecentArtifacts() {
        guard let data = try? JSONEncoder().encode(model.recentArtifacts) else { return }
        try? data.write(to: recentArtifactsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recentArtifactsFile.path)
    }

    /// A personal browser showed `url` titled `title`: remember it when it is one artifact (not a gallery).
    func noteArtifact(_ url: URL, title: String) {
        guard Self.isClaudeArtifact(url), Self.isSingleArtifact(url),
              var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        c.query = nil
        c.fragment = nil
        guard let clean = c.url?.absoluteString else { return }
        var name = title
        for suffix in [" | Claude", " - Claude", " – Claude", " · Claude"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        // An error or sign-in page at that address isn't an artifact to come back to.
        let lower = name.lowercased()
        if ["not found", "log in", "sign in", "error"].contains(where: { lower.contains($0) }) { return }
        var list = model.recentArtifacts
        let old = list.firstIndex { $0.url == clean }.map { list.remove(at: $0) }
        let keep = name.isEmpty || name == "Claude" ? (old?.title ?? "") : name
        list.insert(RecentArtifact(url: clean, title: keep, openedAt: Date()), at: 0)
        if list.count > Self.recentArtifactsCap { list.removeLast(list.count - Self.recentArtifactsCap) }
        guard list != model.recentArtifacts else { return }
        model.recentArtifacts = list
        saveRecentArtifacts()
    }

    func clearRecentArtifacts() {
        model.recentArtifacts = []
        try? FileManager.default.removeItem(at: recentArtifactsFile)
    }

    /// One artifact's page, not a list of them (`/artifacts`, `/code/artifacts`).
    nonisolated static func isSingleArtifact(_ url: URL) -> Bool {
        let parts = url.path.split(separator: "/")
        guard let i = parts.firstIndex(where: { $0 == "artifact" }) else { return false }
        return parts.count > i + 1
    }

    /// Opens in the selected workspace's side browser (signed in as the user).
    func openArtifact(_ url: URL) { openInBrowser(url) }
}

/// The titlebar's Artifacts button: recent artifacts, then the galleries on claude.ai.
struct ArtifactsMenuButton: View {
    let model: AppModel
    let controller: LmuxController
    @State private var hover = false

    var body: some View {
        Menu {
            if model.recentArtifacts.isEmpty {
                Text("No artifacts opened here yet")
            } else {
                Section("Recent") {
                    ForEach(model.recentArtifacts.prefix(15)) { a in
                        Button {
                            if let u = URL(string: a.url) { controller.openArtifact(u) }
                        } label: {
                            Text(a.title.isEmpty ? a.url : a.title)
                            Text(a.openedAt.formatted(.relative(presentation: .named)))
                        }
                    }
                }
            }
            Divider()
            Button("All My Artifacts on claude.ai") { controller.openArtifact(BrowserPanel.artifactsGallery) }
            Button("Claude Code Artifacts") { controller.openArtifact(LmuxController.claudeCodeGallery) }
            if !model.recentArtifacts.isEmpty {
                Divider()
                Button("Clear Recent") { controller.clearRecentArtifacts() }
            }
        } label: {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle((hover ? T.Colors.titlebarIconHover : T.Colors.titlebarIcon).color)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: T.Layout.titlebarButtonSize, height: T.Layout.titlebarButtonSize)
        .background(RoundedRectangle(cornerRadius: T.Radius.control).fill(hover ? T.Colors.controlHover.color : .clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .help("Claude artifacts: recent ones, and all of yours on claude.ai")
    }
}
