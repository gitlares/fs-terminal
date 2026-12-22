import AppKit
import LmuxTokens
import SwiftUI

private typealias T = LmuxTokens

/// One tile per workspace. Agent identity affects only the header.
struct MosaicTile {
    let cli: String
    let shown: Workspace
    let ordinal: Int?

    @MainActor var name: String {
        let title = shown.sidebarTitle(nestedAt: nil)
        if let ordinal, shown.customTitle == nil, shown.primary?.titleState.isManual != true {
            return "\(title) · \(ordinal)"
        }
        return title
    }
}

extension LmuxController {
    /// The CLI a workspace's tile (and sidebar group) is: `Workspace.cliKey`, after looking at
    /// the foreground process of panes whose agent doesn't report itself (a Gemini typed in a shell).
    @discardableResult
    func tileCLI(_ ws: Workspace) -> String {
        var seen: String?
        for p in ws.panes where p.agentName == nil {
            if let a = agentCLI(p) { seen = AgentCLI.named(a)?.command ?? a; break }
        }
        if ws.detectedCLI != seen { ws.detectedCLI = seen }
        return ws.cliKey
    }

    /// The selected workspace's mosaic: its project's terminals, one tile per terminal.
    /// nil: the single view (turned off, or the project has one terminal).
    func mosaicTiles(for sel: Workspace) -> [MosaicTile]? {
        let members = model.workspaces.filter { $0.projectID == sel.projectID }
        for w in members { model.tileKeys[w.id] = tileCLI(w) }
        guard model.mosaic, members.count > 1 else { return nil }
        let counts = members.reduce(into: [String:Int]()) { $0[$1.cliKey, default: 0] += 1 }
        var indices: [String:Int] = [:]
        let tiles = members.map { ws in
            let cli = ws.cliKey
            indices[cli, default: 0] += 1
            return MosaicTile(cli: cli, shown: ws, ordinal: counts[cli] == 1 ? nil : indices[cli])
        }
        let project = sel.projectID ?? "-"
        guard var placement = model.mosaicPlacements[project] else { return tiles }
        if placement.byWorkspace != true {
            placement.migrate(tiles)
            model.mosaicPlacements[project] = placement
            saveMosaicSizes()
        }
        if let resolved = placement.layout?.resolved(order: placement.order, live: tiles.map({ $0.shown.id })) {
            placement.order = resolved.order
            placement.layout = resolved.layout
            model.mosaicPlacements[project] = placement
        }
        return placement.arranged(tiles)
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

    /// Mosaic sizes survive a relaunch (a small JSON in the app's defaults).
    func loadMosaicSizes() {
        if let data = defaults.data(forKey:"mosaicPlacements"),
           let placements = try? JSONDecoder().decode([String:MosaicPlacement].self,from:data) {
            model.mosaicPlacements = placements
        }
        guard let d = defaults.data(forKey: "mosaicSizes"),
              let v = try? JSONDecoder().decode([String: MosaicSizes].self, from: d) else { return }
        model.mosaicSizes = v
    }

    func saveMosaicSizes() {
        // All windows persist the same dictionaries. Keep each copy current before the next write.
        for other in controllers where other !== self {
            other.model.mosaicPlacements = model.mosaicPlacements
            other.model.mosaicSizes = model.mosaicSizes
        }
        if let data = try? JSONEncoder().encode(model.mosaicPlacements) {
            defaults.set(data,forKey:"mosaicPlacements")
        }
        // Evened-out entries are the default: not worth keeping.
        let keep = model.mosaicSizes.filter { $0.value != MosaicSizes() }
        if let d = try? JSONEncoder().encode(keep) { defaults.set(d, forKey: "mosaicSizes") }
    }

    /// Light up the selected tile (the rest of the mosaic stays as it is).
    func refreshMosaicChrome() {
        guard let m = mosaicView else { return }
        for t in m.tiles { t.selected = t.shownID == model.selectedID }
    }

    /// A pane started or stopped running an agent: refresh labels without moving the terminal.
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
        bv.onClose = { [weak self, weak b] in if let b { self?.closeTab(b) } }
        bv.onToggleMaximize = { [weak self, weak b] in if let ws = b?.workspace { self?.toggleBrowserMaximized(ws) } }
        bv.refresh()
        return bv
    }
}

/// The tiles, laid out in a grid that fits their count: 2 side by side, 2×2, 3×2, 3×3, 4 across
/// past that. A short last row stretches across.
final class MosaicView: NSView {
    private(set) var tiles: [MosaicTileView] = []
    static let gap: CGFloat = 2

    override var isFlipped: Bool { true }

    /// `terminal`: the terminals' background. The gutters are that color, a shade darker, so the
    /// tiles read as one surface (never the window's own light or dark gray).
    init(frame: NSRect, terminal: NSColor) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Self.gutter(for: terminal).cgColor
    }
    required init?(coder: NSCoder) { fatalError() }

    static func isDark(_ c: NSColor) -> Bool { T.appearance(on: c).bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    static func gutter(for terminal: NSColor) -> NSColor {
        (terminal.usingColorSpace(.sRGB) ?? terminal).blended(withFraction: isDark(terminal) ? 0.4 : 0.07, of: .black) ?? terminal
    }

    func add(_ tile: MosaicTileView) {
        tiles.append(tile)
        addSubview(tile)
    }

    static func columns(_ n: Int) -> Int { n <= 1 ? 1 : n <= 4 ? 2 : n <= 9 ? 3 : 4 }

    // MARK: Sizes

    /// How the space is shared, as fractions: each row's height, each row's tiles' widths. Empty
    /// or the wrong shape: equal shares.
    var sizes = MosaicSizes() { didSet { needsLayout = true } }
    /// A gutter drag ended (or a double-click evened them): the sizes to remember.
    var onResize: ((MosaicSizes) -> Void)?

    /// A gutter: between rows `r` and `r + 1`, or in row `r` between tiles `c` and `c + 1`.
    private enum Gutter: Equatable { case row(Int), col(Int, Int) }
    private var gutters: [(Gutter, NSRect)] = []
    private var dragging: Gutter?
    private let grab: CGFloat = 3
    private let minSide: CGFloat = 90

    var edge: MosaicEdge?
    var onMove: ((String,MosaicMove) -> Void)?
    private var guides: MosaicDropGuides?

    var customLayout: MosaicArrangement?

    // Work in the original indices, even when the source precedes the destination.
    func inserting(source: Int, band: Int, slot: Int?) -> (order: [String], layout: MosaicArrangement)? {
        var offset = 0
        var groups = shape.inRow.map { count -> [Int] in
            defer { offset += count }
            return Array(offset..<(offset + count))
        }
        guard tiles.indices.contains(source), (0...groups.count).contains(band) else { return nil }
        if let slot {
            guard groups.indices.contains(band), (0...groups[band].count).contains(slot) else { return nil }
            groups[band].insert(-1, at: slot)
        } else {
            groups.insert([-1], at: band)
        }
        let result = groups.map { $0.filter { $0 != source } }.filter { !$0.isEmpty }
        let indices = result.flatMap { $0 }.map { $0 == -1 ? source : $0 }
        let counts = result.map(\.count)
        guard counts != shape.inRow || indices != Array(tiles.indices) else { return nil }
        return (indices.map { tiles[$0].shownID }, MosaicArrangement(vertical: vertical, counts: counts))
    }

    private func insertion(at p: NSPoint, source: MosaicTileView) -> (move: MosaicMove, rect: NSRect)? {
        guard let index = tiles.firstIndex(where: { $0 === source }) else { return nil }
        // Only widen the hit area across the divider. Never draw the hit area.
        var best: (move: MosaicMove, rect: NSRect)?
        var nearest: CGFloat = 28
        for (gutter, rect) in gutters {
            let band: Int
            let slot: Int?
            let upright: Bool
            switch gutter {
            case .col(let r, let c): band = r; slot = c + 1; upright = !vertical
            case .row(let r): band = r + 1; slot = nil; upright = vertical
            }
            let distance = abs(upright ? p.x-rect.midX : p.y-rect.midY)
            guard distance < nearest,
                  upright ? (rect.minY...rect.maxY).contains(p.y) : (rect.minX...rect.maxX).contains(p.x),
                  inserting(source: index, band: band, slot: slot) != nil else { continue }
            nearest = distance
            // A 3pt line centered on the gutter, whatever its width.
            let line = upright ? NSRect(x: rect.midX - 1.5, y: rect.minY, width: 3, height: rect.height)
                : NSRect(x: rect.minX, y: rect.midY - 1.5, width: rect.width, height: 3)
            best = (.insert(band: band, slot: slot), line)
        }
        return best
    }

    func drop(at p: NSPoint, from source: MosaicTileView) -> (move:MosaicMove, rect:NSRect)? {
        guard bounds.contains(p), tiles.count > 1 else { return nil }
        let margins: [(MosaicEdge, CGFloat)] = [(.left,p.x), (.right,bounds.width-p.x),
                                                (.top,p.y), (.bottom,bounds.height-p.y)]
        if let (side, distance) = margins.min(by: { $0.1 < $1.1 }),
           distance < min(56, (side.vertical ? bounds.width : bounds.height) * 0.09) {
            let bands = Self.bands(tiles.count,side).count
            let extent = side.vertical ? bounds.width:bounds.height
            let available = max(0, extent - Self.gap * CGFloat(bands+1))
            let fractions = dockSizes?(side)?.rows ?? []
            let shares = fractions.count == bands ? fractions : Array(repeating: 1 / CGFloat(bands), count: bands)
            let depth = side.first ? (available * shares[0]).rounded()
                : max(0, available - shares.dropLast().reduce(CGFloat.zero) { $0 + (available * $1).rounded() })
            let offset = side.first ? Self.gap:extent - Self.gap - depth
            var frame = bounds.insetBy(dx:Self.gap,dy:Self.gap)
            if side.vertical { frame.origin.x = offset; frame.size.width = depth }
            else { frame.origin.y = offset; frame.size.height = depth }
            return (.dock(side),frame)
        }
        if let insert = insertion(at: p, source: source) { return insert }
        guard let index = tiles.firstIndex(where: { $0 === source }),
              let target = tiles.firstIndex(where: { $0.frame.contains(p) }), target != index else { return nil }

        // The two halves of a tile select the gap on its left or right.
        // In a column layout the gap spans the entire column.
        let frame = tiles[target].frame
        let after = p.x >= frame.midX
        var offset = 0
        for (row, count) in shape.inRow.enumerated() {
            defer { offset += count }
            guard target < offset + count else { continue }
            let band = vertical && after ? row + 1 : row
            let slot = vertical ? nil : target - offset + (after ? 1 : 0)
            guard inserting(source: index, band: band, slot: slot) != nil else { return nil }
            let x = after ? frame.maxX + Self.gap / 2 : frame.minX - Self.gap / 2
            let line = NSRect(x: x - 1.5, y: vertical ? Self.gap : frame.minY,
                              width: 3, height: vertical ? bounds.height - 2 * Self.gap : frame.height)
            return (.insert(band: band, slot: slot), line)
        }
        return nil
    }

    var dockSizes: ((MosaicEdge) -> MosaicSizes?)?

    func previewDrop(at p:NSPoint, from source:MosaicTileView) {
        let overlay = guides ?? MosaicDropGuides(frame: bounds)
        if guides == nil {
            addSubview(overlay, positioned: .above, relativeTo: nil)
            guides = overlay
        }
        let target = drop(at:p,from:source)
        overlay.update(move: target?.move, preview: target?.rect)
    }

    func hideDrop() { guides?.removeFromSuperview(); guides = nil }

    // The tile being dragged: a shrunken picture of it follows the cursor, the original dims.
    private var ghost: NSView?
    private var ghostGrab = NSPoint.zero
    private weak var dragged: MosaicTileView?
    private static let ghostScale: CGFloat = 0.55

    func beginDrag(_ tile: MosaicTileView, grab: NSPoint) {
        endDrag(animated: false)
        guard let rep = tile.bitmapImageRepForCachingDisplay(in: tile.bounds) else { return }
        tile.cacheDisplay(in: tile.bounds, to: rep)
        let scale = min(Self.ghostScale, 184 / max(1,tile.bounds.width), 112 / max(1,tile.bounds.height))
        let size = NSSize(width: tile.bounds.width * scale, height: tile.bounds.height * scale)
        let card = NSView(frame: NSRect(origin: .zero, size: size))
        card.wantsLayer = true
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.38
        card.layer?.shadowRadius = 16
        card.layer?.shadowOffset = CGSize(width: 0, height: 8)
        let content = CALayer()
        content.frame = card.bounds
        content.contents = rep.cgImage
        content.contentsGravity = .resizeAspectFill
        content.cornerRadius = 8
        content.cornerCurve = .continuous
        content.masksToBounds = true
        content.borderWidth = 1.5
        content.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
        card.layer?.addSublayer(content)
        card.alphaValue = 0.72
        ghostGrab = NSPoint(x: grab.x * scale, y: grab.y * scale)
        addSubview(card, positioned: .above, relativeTo: nil)
        ghost = card
        dragged = tile
        tile.alphaValue = 0.35
    }

    func moveGhost(to p: NSPoint) {
        guard let ghost else { return }
        let y = p.y + 18 + ghost.frame.height <= bounds.height ? p.y + 18 : p.y - 18 - ghost.frame.height
        ghost.frame.origin = NSPoint(x: max(0, min(bounds.width - ghost.frame.width, p.x - ghostGrab.x)), y: y)
    }

    func endDrag(animated: Bool = true) {
        hideDrop()
        dragged?.alphaValue = 1
        dragged = nil
        guard let card = ghost else { return }
        ghost = nil
        if animated && !T.Motion.reduceMotion {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.14
                card.animator().alphaValue = 0
            }, completionHandler: { card.removeFromSuperview() })
        } else {
            card.removeFromSuperview()
        }
    }

    // For side docking the same layout runs with the two axes exchanged.
    static func bands(_ count:Int,_ edge:MosaicEdge?) -> [Int] {
        guard count > 1 else { return [count] }
        let free = count - (edge == nil ? 0:1)
        let across = edge != nil && free == 3 ? 3:columns(free)
        var rows = stride(from:0,to:free,by:across).map { min(across,free-$0) }
        if let edge { rows.insert(1,at:edge.first ? 0:rows.count) }
        return rows
    }

    private var vertical: Bool { customLayout?.vertical ?? (edge?.vertical == true) }
    private var width: CGFloat { vertical ? bounds.height:bounds.width }
    private var height: CGFloat { vertical ? bounds.width:bounds.height }
    private func physical(_ rect:NSRect) -> NSRect {
        vertical ? NSRect(x:rect.minY,y:rect.minX,width:rect.height,height:rect.width):rect
    }
    private var shape: (rows:Int,inRow:[Int]) {
        if let customLayout { return (customLayout.counts.count, customLayout.counts) }
        // Keep both terminals readable when the sidebar leaves too little room for two columns.
        if edge == nil, tiles.count == 2, width < 2 * 120 + 3 * Self.gap,
           height >= 2 * minSide + 3 * Self.gap {
            return (2, [1, 1])
        }
        let bands = Self.bands(tiles.count,edge)
        return (bands.count,bands)
    }

    /// `sizes` in the current shape (equal shares wherever they don't fit it).
    private func fitted() -> MosaicSizes {
        let s = shape
        func even(_ k: Int) -> [CGFloat] { Array(repeating: 1 / CGFloat(k), count: k) }
        var out = MosaicSizes()
        out.rows = sizes.rows.count == s.rows ? sizes.rows : even(s.rows)
        out.cols = s.inRow.enumerated().map { r, k in
            r < sizes.cols.count && sizes.cols[r].count == k ? sizes.cols[r] : even(k)
        }
        return out
    }

    override func layout() {
        super.layout()
        gutters = []
        guard !tiles.isEmpty else { return }
        let s = shape, f = fitted(), g = Self.gap
        let availH = max(0,height - g * CGFloat(s.rows + 1))
        var y = g, i = 0
        for r in 0..<s.rows {
            let h = max(0,r == s.rows-1 ? height-g-y:(availH * f.rows[r]).rounded())
            let availW = max(0,width - g * CGFloat(s.inRow[r] + 1))
            var x = g
            for c in 0..<s.inRow[r] {
                let w = max(0,c == s.inRow[r]-1 ? width-g-x:(availW * f.cols[r][c]).rounded())
                tiles[i].frame = physical(NSRect(x:x,y:y,width:w,height:h))
                x += w
                if c < s.inRow[r]-1 { gutters.append((.col(r,c),physical(NSRect(x:x,y:y,width:g,height:h)))) }
                x += g
                i += 1
            }
            y += h
            if r < s.rows-1 { gutters.append((.row(r),physical(NSRect(x:0,y:y,width:width,height:g)))) }
            y += g
        }
        window?.invalidateCursorRects(for: self)
    }

    private func gutter(at p: NSPoint) -> Gutter? {
        // A column gutter wins where it meets a row gutter (it's the narrower target).
        let hits = gutters.filter { $0.1.insetBy(dx: -grab, dy: -grab).contains(p) }
        return (hits.first { if case .col = $0.0 { return true } else { return false } } ?? hits.first)?.0
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        if bounds.contains(p), gutter(at: p) != nil { return self }
        return super.hitTest(point)
    }

    override func resetCursorRects() {
        for (gt, r) in gutters {
            let horizontal: Bool
            if case .col = gt { horizontal = !vertical } else { horizontal = vertical }
            addCursorRect(r.insetBy(dx:-grab,dy:-grab),cursor:horizontal ? .resizeLeftRight:.resizeUpDown)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let gt = gutter(at: p) else { return }
        if event.clickCount == 2 {
            // Double-click: even shares again.
            sizes = MosaicSizes()
            onResize?(sizes)
            return
        }
        sizes = fitted()
        dragging = gt
    }

    override func mouseDragged(with event: NSEvent) {
        guard let gt = dragging else { return }
        let point = convert(event.locationInWindow, from: nil)
        let p = vertical ? NSPoint(x:point.y,y:point.x):point
        let s = shape, g = Self.gap
        // A window resize during a drag can change the gutter orientation.
        guard gutters.contains(where: { $0.0 == gt }) else { dragging = nil; return }
        var f = fitted()
        switch gt {
        case .row(let r):
            let avail = max(1, height - g * CGFloat(s.rows + 1))
            let start = g + (0..<r).reduce(CGFloat(0)) { $0 + avail * f.rows[$1] + g }
            let pair = avail * (f.rows[r] + f.rows[r + 1])
            let limit = min(minSide,pair / 2)
            let first = min(max(p.y - start, limit),pair - limit)
            let total = f.rows[r] + f.rows[r + 1]
            f.rows[r] = first / avail
            f.rows[r + 1] = total - f.rows[r]
        case .col(let r, let c):
            let avail = max(1, width - g * CGFloat(s.inRow[r] + 1))
            let start = g + (0..<c).reduce(CGFloat(0)) { $0 + avail * f.cols[r][$1] + g }
            let pair = avail * (f.cols[r][c] + f.cols[r][c + 1])
            let limit = min(minSide,pair / 2)
            let first = min(max(p.x - start, limit),pair - limit)
            let total = f.cols[r][c] + f.cols[r][c + 1]
            f.cols[r][c] = first / avail
            f.cols[r][c + 1] = total - f.cols[r][c]
        }
        sizes = f
        layoutSubtreeIfNeeded()
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging != nil else { return }
        dragging = nil
        onResize?(sizes)
    }
}

/// FS Terminal: a mosaic's shares (see `MosaicView.sizes`), remembered per project and tile count.
struct MosaicSizes: Codable, Equatable {
    var rows: [CGFloat] = []
    var cols: [[CGFloat]] = []
}

/// A terminal with a draggable header and an accent ring when selected.
final class MosaicTileView: NSView {
    static let headerHeight: CGFloat = 26
    var cli: String { header.rootView.tile.cli }
    let shownID: String
    let header: NSHostingView<MosaicTileHeader>
    let body: NSView
    private let ring = MosaicRingView()

    var selected = false {
        didSet {
            guard selected != oldValue else { return }
            ring.selected = selected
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
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.backgroundColor = bg.cgColor
        ring.edge = (MosaicView.isDark(bg) ? NSColor.white.withAlphaComponent(0.07) : NSColor.black.withAlphaComponent(0.08)).cgColor
        ring.selected = selected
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

/// A tile's edge, drawn over the terminal and never in the way of a click: a hairline that
/// barely shows, the accent on the selected tile.
final class MosaicRingView: NSView {
    var edge: CGColor = NSColor.clear.cgColor { didSet { update() } }
    var selected = false { didSet { update() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
    }
    required init?(coder: NSCoder) { fatalError() }

    private func update() {
        layer?.borderWidth = selected ? 1.5 : 1
        layer?.borderColor = selected ? NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor : edge
    }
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
            HStack(spacing:6) {
                // The whole title area drags the tile; the grip says so.
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                AgentLogo(cli: tile.cli)
                Text(tile.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(tile.name)
            }.frame(maxHeight:.infinity).overlay { MosaicHandle() }
            HStack(spacing:6) {
                Spacer(minLength: 4)
                MosaicStatePill(display: tile.shown.display)
            }.frame(maxHeight:.infinity).overlay { MosaicHandle() }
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
            if model.hasActiveClaude {
                ArtifactsMenuButton(model: model, controller: controller).id(model.selected?.projectID ?? model.selectedID)
            }
            HStack(spacing: 0) {
                ViewModeButton(symbol: "square.grid.2x2", on: model.mosaic,
                               help: "Mosaic: every terminal of the project (⇧⌘↩)") { controller.setMosaic(true) }
                ViewModeButton(symbol: "square", on: !model.mosaic,
                               help: "Single: only the selected terminal (⇧⌘↩)") { controller.setMosaic(false) }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: T.Radius.control + 2).fill(T.Colors.controlHover.color))
            IconButton(symbol: "gauge.with.dots.needle.50percent", help: "Usage and limits of this project") {
                if let ws = controller.model.selected { controller.openUsage(in: ws) }
            }
            IconButton(symbol: "globe", help: "Browser (⇧⌘B)") { controller.toggleBrowser() }
        }
        .frame(width: Self.width, height: T.Layout.titlebarButtonSize, alignment: .trailing)
    }

    /// Room for the Artifacts button too (Claude only); the rest stays at the right edge without it.
    static let width: CGFloat = 2 * 26 + 4 + 2 + T.Layout.titlebarButtonSize + 2 + T.Layout.titlebarButtonSize + 2 + T.Layout.titlebarButtonSize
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
