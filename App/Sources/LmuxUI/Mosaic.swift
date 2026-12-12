import AppKit
import LmuxTokens
import SwiftUI

private typealias T = LmuxTokens

/// FS Terminal: the mosaic. A project's terminals (its sidebar rows) on screen together, one tile
/// per CLI: a second Codex joins the Codex tile as a tab, shells share one tile. Only a way of
/// drawing the workspaces: nothing about them is stored differently, and the single view (one
/// terminal, as lmux shows it) is one click or ⇧⌘↩ away.
struct MosaicTile {
    /// Project + CLI: which member a tile shows is remembered by it.
    let key: String
    /// The binary ("claude", "codex"), or "shell".
    let cli: String
    let members: [Workspace]
    let shown: Workspace

    var name: String { cli == "shell" ? "Terminal" : AgentCLI.named(cli)?.name ?? cli.capitalized }
    var isAgent: Bool { cli != "shell" }
}

extension LmuxController {
    /// The CLI a workspace's tile groups it by: the agent one of its panes runs, else the agent it
    /// was opened with (the project's + menu: right away, before the process is up), else "shell".
    func tileCLI(_ ws: Workspace) -> String {
        for p in ws.panes {
            if let a = agentCLI(p) { return AgentCLI.named(a)?.command ?? a }
        }
        for p in ws.panes {
            if let first = p.launchCommand?.split(separator: " ").first,
               let cli = AgentCLI.named((String(first) as NSString).lastPathComponent) { return cli.command }
        }
        return "shell"
    }

    /// The selected workspace's mosaic: its project's terminals, one tile per CLI in sidebar order.
    /// nil: the single view (turned off, or the project has one terminal).
    func mosaicTiles(for sel: Workspace) -> [MosaicTile]? {
        guard model.mosaic else { return nil }
        let members = model.workspaces.filter { $0.projectID == sel.projectID }
        guard members.count > 1 else { return nil }
        var order: [String] = []
        var groups: [String: [Workspace]] = [:]
        for w in members {
            let k = tileCLI(w)
            model.tileKeys[w.id] = k
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(w)
        }
        return order.map { k in
            let ms = groups[k] ?? []
            let key = (sel.projectID ?? "-") + "/" + k
            if ms.contains(where: { $0 === sel }) { model.tileShown[key] = sel.id }
            return MosaicTile(key: key, cli: k, members: ms, shown: ms.first { $0.id == model.tileShown[key] } ?? ms[0])
        }
    }

    /// On screen: the selected workspace, or another tile of its mosaic.
    func onScreen(_ ws: Workspace?) -> Bool {
        guard let ws else { return false }
        return ws === model.selected || model.mosaicShown.contains(ws.id)
    }

    /// The browser docked right of the mosaic: the selected terminal's, else another tile's.
    func mosaicBrowserOwner() -> Workspace? {
        if let s = model.selected, s.browser?.maximized == false { return s }
        return model.workspaces.first { model.mosaicShown.contains($0.id) && $0.browser?.maximized == false }
    }

    /// The toolbar's Mosaic / Single buttons, ⇧⌘↩ on a terminal without a split, View → Mosaic.
    public func setMosaic(_ on: Bool) {
        guard model.mosaic != on else { return }
        model.mosaic = on
        defaults.set(on, forKey: "mosaicView")
        rebuildContent()
        focusCurrent()
    }

    /// Light up the selected tile (the rest of the mosaic stays as it is).
    func refreshMosaicChrome() {
        guard let m = mosaicView else { return }
        for t in m.tiles { t.selected = t.shownID == model.selectedID }
    }

    /// A pane started or stopped running an agent: its terminal moves to the tile of its CLI.
    func mosaicAgentChanged(_ p: Pane) {
        guard let ws = p.workspace, model.mosaicShown.contains(ws.id) || model.tileKeys[ws.id] != nil,
              ws.projectID == model.selected?.projectID, model.tileKeys[ws.id] != tileCLI(ws) else { return }
        rebuildContent()
        focusCurrent()
    }

    /// A tile's content: its workspace's panes (or the zoomed one), or its browser when that fills it.
    func workspaceBody(_ ws: Workspace) -> NSView {
        if let b = ws.browser, b.maximized { return wiredBrowserView(ws, b) }
        return ws.zoomedPane?.view ?? buildView(ws.root)
    }

    func wiredBrowserView(_ ws: Workspace, _ b: BrowserPanel) -> BrowserView {
        let bv = b.view
        bv.onClose = { [weak self, weak ws] in if let self, let ws { self.closeBrowser(ws) } }
        bv.onToggleMaximize = { [weak self, weak ws] in if let self, let ws { self.toggleBrowserMaximized(ws) } }
        bv.refresh()
        return bv
    }
}

/// The tiles, laid out in a grid that fits their count: 2 side by side, 2×2, 3×2, 3×3, 4 across
/// past that. A short last row stretches across.
final class MosaicView: NSView {
    private(set) var tiles: [MosaicTileView] = []
    static let gap: CGFloat = 4

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = T.Colors.windowBackground.nsColor.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }

    func add(_ tile: MosaicTileView) {
        tiles.append(tile)
        addSubview(tile)
    }

    static func columns(_ n: Int) -> Int { n <= 1 ? 1 : n <= 4 ? 2 : n <= 9 ? 3 : 4 }

    override func layout() {
        super.layout()
        let n = tiles.count
        guard n > 0 else { return }
        let cols = Self.columns(n), rows = (n + cols - 1) / cols, g = Self.gap
        let h = (bounds.height - g * CGFloat(rows + 1)) / CGFloat(rows)
        for (i, t) in tiles.enumerated() {
            let r = i / cols, c = i % cols
            let inRow = r == rows - 1 ? n - r * cols : cols
            let w = (bounds.width - g * CGFloat(inRow + 1)) / CGFloat(inRow)
            t.frame = NSRect(x: g + CGFloat(c) * (w + g), y: g + CGFloat(r) * (h + g), width: max(0, w), height: max(0, h)).integral
        }
    }
}

/// One tile: its header (CLI, the terminals of that CLI as tabs, state, expand, close) over the
/// shown terminal. The selected tile has the accent ring.
final class MosaicTileView: NSView {
    static let headerHeight: CGFloat = 26
    let shownID: String
    let header: NSHostingView<MosaicTileHeader>
    let body: NSView
    private let ring = MosaicRingView()

    var selected = false {
        didSet {
            guard selected != oldValue else { return }
            ring.isHidden = !selected
            header.rootView = header.rootView.with(selected: selected)
        }
    }

    override var isFlipped: Bool { true }

    init(tile: MosaicTile, body: NSView, selected: Bool, controller: LmuxController) {
        shownID = tile.shown.id
        self.body = body
        self.selected = selected
        let bg = tile.shown.primary?.surface.terminalBackground ?? T.Colors.windowBackground.nsColor
        header = NSHostingView(rootView: MosaicTileHeader(tile: tile, selected: selected, background: bg, controller: controller))
        super.init(frame: .zero)
        header.sizingOptions = []
        header.safeAreaRegions = []
        header.adoptAppearance(on: bg)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.masksToBounds = true
        layer?.backgroundColor = bg.cgColor
        ring.isHidden = !selected
        for v in [body, header, ring] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let h = Self.headerHeight
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: h)
        body.frame = NSRect(x: 0, y: h, width: bounds.width, height: max(0, bounds.height - h))
        ring.frame = bounds
    }
}

/// The selected tile's ring, drawn over the terminal and never in the way of a click.
final class MosaicRingView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.borderWidth = 1.5
        layer?.cornerRadius = 7
        layer?.borderColor = NSColor.controlAccentColor.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct MosaicTileHeader: View {
    let tile: MosaicTile
    var selected: Bool
    let background: NSColor
    let controller: LmuxController

    func with(selected: Bool) -> MosaicTileHeader {
        var c = self
        c.selected = selected
        return c
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: tile.isAgent ? "sparkle" : "terminal")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(tile.members.count > 1 ? "\(tile.name) · \(tile.members.count)" : tile.name)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(selected ? .primary : .secondary)
                .lineLimit(1)
                .fixedSize()
            if tile.members.count > 1 {
                HStack(spacing: 2) {
                    ForEach(Array(tile.members.enumerated()), id: \.element.id) { i, w in
                        MosaicTab(title: tabTitle(w, i), on: w === tile.shown, alert: w !== tile.shown && w.display.priority >= 3) {
                            controller.select(w)
                        }
                    }
                }
                .layoutPriority(-1)
            }
            Spacer(minLength: 4)
            MosaicStatePill(display: tile.shown.display)
            MosaicHeaderButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Show only this terminal (⇧⌘↩)") {
                controller.select(tile.shown)
                controller.setMosaic(false)
            }
            MosaicHeaderButton(symbol: "xmark", help: "Close this terminal") {
                controller.requestCloseWorkspaces([tile.shown])
            }
        }
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: background))
        .overlay(alignment: .bottom) { Rectangle().fill(.primary.opacity(0.08)).frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture { controller.select(tile.shown) }
    }

    /// A tab names its terminal by what it's on (the agent's session title, the shell's folder).
    private func tabTitle(_ w: Workspace, _ i: Int) -> String {
        let t = w.title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t != tile.name else { return "\(i + 1)" }
        return t.count > 22 ? String(t.prefix(21)) + "…" : t
    }
}

private struct MosaicTab: View {
    let title: String
    let on: Bool
    let alert: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if alert { Circle().fill(Color.accentColor).frame(width: 5, height: 5) }
                Text(title).font(.system(size: 11)).lineLimit(1)
            }
            .padding(.horizontal, 7)
            .frame(height: 18)
            .foregroundStyle(on ? .primary : .secondary)
            .background(RoundedRectangle(cornerRadius: 5).fill(.primary.opacity(on ? 0.12 : hover ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(title)
    }
}

/// The shown terminal's agent state, in words (idle says nothing).
private struct MosaicStatePill: View {
    let display: AgentDisplay

    var body: some View {
        if let l = look {
            Text(l.0)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(l.1)
                .padding(.horizontal, 7)
                .frame(height: 17)
                .background(Capsule().fill(l.1.opacity(0.16)))
                .fixedSize()
        }
    }

    private var look: (String, Color)? {
        switch display {
        case .idle: return nil
        case .running: return ("Working", .orange)
        case .needsInput: return ("Needs you", .blue)
        case .done: return ("Done", .green)
        case .failed: return ("Failed", .red)
        }
    }
}

private struct MosaicHeaderButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .medium))
                .frame(width: 18, height: 18)
                .foregroundStyle(hover ? .primary : .secondary)
                .background(RoundedRectangle(cornerRadius: 5).fill(.primary.opacity(hover ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The titlebar's right end: Mosaic / Single and the browser. They replace the four buttons
/// every tab strip carried (new tab, split right, split down, browser).
struct ViewCluster: View {
    let model: AppModel
    let controller: LmuxController

    var body: some View {
        HStack(spacing: 2) {
            HStack(spacing: 0) {
                ViewModeButton(symbol: "square.grid.2x2", on: model.mosaic,
                               help: "Mosaic: every terminal of the project (⇧⌘↩)") { controller.setMosaic(true) }
                ViewModeButton(symbol: "square", on: !model.mosaic,
                               help: "Single: only the selected terminal (⇧⌘↩)") { controller.setMosaic(false) }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: T.Radius.control + 2).fill(T.Colors.controlHover.color))
            IconButton(symbol: "globe", help: "Browser (⇧⌘B)") { controller.toggleBrowser() }
        }
        .frame(height: T.Layout.titlebarButtonSize)
    }

    static let width: CGFloat = 2 * 26 + 4 + 2 + T.Layout.titlebarButtonSize
}

private struct ViewModeButton: View {
    let symbol: String
    let on: Bool
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .regular))
                .frame(width: 26, height: T.Layout.titlebarButtonSize - 4)
                .foregroundStyle((on || hover ? T.Colors.titlebarIconHover : T.Colors.titlebarIcon).color)
                .background(RoundedRectangle(cornerRadius: T.Radius.control).fill(on ? Color.primary.opacity(0.12) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
