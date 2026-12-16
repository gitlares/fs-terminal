import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Project-owned. Only ungrouped terminals use their own dock.
@MainActor @Observable
final class SideDock {
    @ObservationIgnored var usageCache: UsageSnapshot?
    private(set) var tabs: [BrowserPanel] = []
    private(set) var active: BrowserPanel?
    var mayClose: Bool { tabs.allSatisfy { $0.markdown?.mayClose() ?? true } }

    func activate(_ tab: BrowserPanel) {
        if let old = active {
            if old !== tab && old.isUsage { old.tearDown() }
            tab.maximized = old.maximized
            tab.ratio = old.ratio
        }
        if !tabs.contains(where: { $0 === tab }) { tabs.append(tab) }
        active = tab
    }

    func remove(_ tab: BrowserPanel) {
        guard let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        tabs.remove(at: i)
        if active === tab {
            if tabs.isEmpty { active = nil } else { activate(tabs[min(i, tabs.count - 1)]) }
        }
        tab.tearDown()
    }

    func clear() {
        tabs.forEach { $0.tearDown() }
        tabs = []
        active = nil
    }
}

extension LmuxController {
    /// Even an empty project keeps its documents. Release only its hidden UI.
    func detachDock(from ws: Workspace) -> Bool {
        let dock = ws.dock
        if ws.projectID == nil {
            guard dock.mayClose else { return false }
            dock.clear()
        } else if !model.workspaces.contains(where: { $0 !== ws && $0.dock === dock }) {
            for tab in dock.tabs where !tab.hasPopups && tab.loadWaiters.isEmpty { tab.tearDown() }
        }
        return true
    }

    func activateTab(_ tab: BrowserPanel, in ws: Workspace) {
        let old = ws.browser
        ws.dock.activate(tab)
        if old !== tab { scheduleHibernation(old) }
        scheduleHibernation(tab)
        if model.selected?.dock === ws.dock { rebuildContent() }
        scheduleSave()
    }

    func pickMarkdown(in ws: Workspace) {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = ["md", "markdown"].compactMap { UTType(filenameExtension: $0) }
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        picker.directoryURL = model.project(ws.projectID).map { URL(fileURLWithPath: $0.path) }
        guard picker.runModal() == .OK else { return }
        for url in picker.urls where url.isMarkdownFile { openMarkdown(url, in: ws, confirmed: true) }
    }

    @discardableResult
    func openMarkdown(_ url: URL, in ws: Workspace, confirmed: Bool = false) -> BrowserPanel? {
        let file = url.standardizedFileURL.resolvingSymlinksInPath()
        guard file.isMarkdownFile else { return nil }
        if let existing = ws.dock.tabs.first(where: { $0.markdown?.url == file }) {
            if ws.browser !== existing { activateTab(existing, in: ws) }
            return existing
        }
        let tab = BrowserPanel(profile: .personal, url: file)
        wire(tab, in: ws)
        guard confirmed || tab.isAuthorizedFile(file) || confirmLocalFile(file) else { return nil }
        do {
            tab.markdown = try MarkdownDocument(file)
            tab.title = file.lastPathComponent
            activateTab(tab, in: ws)
            return tab
        } catch {
            if !headless { NSAlert(error: error).runModal() }
            return nil
        }
    }
}

extension URL {
    var isMarkdownFile: Bool { isFileURL && ["md", "markdown"].contains(pathExtension.lowercased()) }
}

@MainActor
struct DockTabs: View {
    weak var controller: LmuxController?
    weak var dock: SideDock?

    private static let gap: CGFloat = 4, full: CGFloat = 150, icon: CGFloat = 34, plus: CGFloat = 32

    var body: some View {
        if let dock, let controller, let ws = dock.active?.workspace {
            HStack(spacing: 5) {
                GeometryReader { geo in
                    // Chrome's rule: tabs share the strip; past the point where a title fits they shrink
                    // to the icon (the title is the tooltip), the active one keeping its ✕.
                    let n = CGFloat(max(1, dock.tabs.count))
                    let width = min(Self.full, max(Self.icon, (geo.size.width - (n - 1) * Self.gap) / n))
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Self.gap) {
                                ForEach(dock.tabs, id: \.id) { tab in
                                    DockTab(tab: tab, active: tab === dock.active, width: width,
                                            select: { controller.activateTab(tab, in: ws) },
                                            close: { controller.closeTab(tab) })
                                        .id(tab.id)
                                }
                            }
                        }
                        .onChange(of: dock.active?.id, initial: true) { _, id in
                            if let id { proxy.scrollTo(id) }
                        }
                    }
                }
                Menu {
                    Button("New Personal Tab") { controller.openInBrowser(nil, in: ws) }
                    Button("New Agent Tab") {
                        let tab = controller.attachBrowser(to: ws, profile: .agent, url: nil)
                        tab.view.focusAddress()
                    }
                    Button("Project Usage") { controller.openUsage(in: ws) }
                    if let project = controller.model.project(ws.projectID), let page = dock.active?.url, !(dock.active?.isUsage ?? false) {
                        Divider()
                        Button("Use This Page as Project Home") { project.home = page; controller.scheduleSave() }
                    }
                    Button("Open Markdown…") { controller.pickMarkdown(in: ws) }
                } label: {
                    Image(systemName: "plus").frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("New tab or Markdown document")
                .help("New browser tab, project usage or Markdown document")
            }.buttonStyle(.plain).font(.system(size: 12)).padding(.horizontal, 8)
        }
    }
}

/// One tab: icon, title and its own ✕ (Chrome). Narrow tabs keep the icon; the title is the tooltip.
private struct DockTab: View {
    let tab: BrowserPanel
    let active: Bool
    let width: CGFloat
    let select: () -> Void
    let close: () -> Void
    @State private var hover = false

    private var title: String { tab.title.isEmpty ? tab.url?.host ?? (tab.isUsage ? "Usage" : "New tab") : tab.title }
    private var symbol: String {
        tab.isUsage ? "gauge.with.dots.needle.50percent" : tab.markdown != nil ? "doc.text" : tab.profile == .agent ? "cpu" : "globe"
    }
    private var compact: Bool { width < 80 }
    private var showsClose: Bool { active || hover }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            if !compact {
                Text(title).lineLimit(1).truncationMode(.middle)
                if tab.markdown?.dirty == true { Text("•") }
                Spacer(minLength: 0)
            }
            if showsClose && (!compact || active) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                        .frame(width: 16, height: 16).contentShape(Rectangle())
                }
                .help("Close tab").accessibilityLabel("Close \(title)")
            }
        }
        .padding(.horizontal, 7).frame(width: width, height: 24)
        .background(.primary.opacity(active ? 0.13 : hover ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hover = $0 }
        .help(tab.url?.absoluteString ?? title)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
