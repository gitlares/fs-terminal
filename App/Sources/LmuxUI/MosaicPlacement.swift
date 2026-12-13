import AppKit
import SwiftUI

enum MosaicEdge: String, Codable, CaseIterable {
    case top, bottom, left, right

    var vertical: Bool { self == .left || self == .right }
    var first: Bool { self == .left || self == .top }
    var title: String {
        switch self {
        case .top: "Full Width at Top"
        case .bottom: "Full Width at Bottom"
        case .left: "Full Height on Left"
        case .right: "Full Height on Right"
        }
    }
}

enum MosaicMove: Equatable {
    case swap(String)
    case insert(band: Int, slot: Int?)
    case columns(Int)
    case dock(MosaicEdge)
    case unpin
    case reset
}

/// Each band holds a row of terminals, or a column when transposed.
struct MosaicArrangement: Codable, Equatable {
    var vertical: Bool
    var counts: [Int]

    var sizeKey: String {
        (vertical ? "columns-" : "rows-") + counts.map(String.init).joined(separator: "-")
    }

    // Retain each surviving terminal's band. New terminals join the shortest band.
    func resolved(order: [String], live: [String]) -> (order: [String], layout: Self)? {
        guard !counts.isEmpty, counts.allSatisfy({ $0 > 0 && $0 <= order.count }),
              counts.reduce(0,+) == order.count else { return nil }
        var remaining = Set(live)
        var offset = 0
        var groups = counts.map { count -> [String] in
            defer { offset += count }
            return order[offset..<(offset + count)].filter { remaining.remove($0) != nil }
        }
        groups.removeAll(where: { $0.isEmpty })
        guard !groups.isEmpty else { return nil }
        for id in live where remaining.contains(id) {
            if let index = groups.indices.min(by: { groups[$0].count < groups[$1].count }) {
                groups[index].append(id)
            }
        }
        return (groups.flatMap { $0 }, Self(vertical: vertical, counts: groups.map(\.count)))
    }
}

/// Persist workspace IDs independently of the agent running in each terminal.
struct MosaicPlacement: Codable, Equatable {
    var order: [String] = []
    var pinned: String?
    var edge: MosaicEdge?

    var byWorkspace: Bool? = true
    var layout: MosaicArrangement?

    /// Layouts saved before per-terminal tiles used CLI names. Keep each
    /// original slot for the first matching terminal and append the others.
    mutating func migrate(_ tiles: [MosaicTile]) {
        let first = Dictionary(tiles.map { ($0.cli, $0.shown.id) }, uniquingKeysWith: { old, _ in old })
        order = order.compactMap { first[$0] }
        pinned = pinned.flatMap { first[$0] }
        if pinned == nil { edge = nil }
        byWorkspace = true
    }

    func arranged(_ tiles: [MosaicTile]) -> [MosaicTile] {
        var remaining = tiles
        var result: [MosaicTile] = []
        for id in order {
            if let index = remaining.firstIndex(where: { $0.shown.id == id }) {
                result.append(remaining.remove(at: index))
            }
        }
        result += remaining
        if let edge, let index = result.firstIndex(where: { $0.shown.id == pinned }) {
            let item = result.remove(at:index)
            result.insert(item, at:edge.first ? 0:result.count)
        }
        return result
    }
}

extension LmuxController {
    func clearMosaicLayout(_ project: String) {
        model.mosaicPlacements[project] = nil
        model.mosaicSizes = model.mosaicSizes.filter { !$0.key.hasPrefix(project + "/") }
        saveMosaicSizes()
    }

    func moveMosaicTile(_ id: String, _ move: MosaicMove) {
        guard let view = mosaicView, let selected = model.selected else { return }
        let project = selected.projectID ?? "-"
        var current = model.mosaicPlacements[project] ?? MosaicPlacement()
        var order = view.tiles.map(\.shownID)
        guard let source = order.firstIndex(of:id) else { return }
        switch move {
        case .reset:
            clearMosaicLayout(project)
        case .columns(let count):
            guard (1...order.count).contains(count) else { return }
            let counts = (0..<count).map { order.count / count + ($0 < order.count % count ? 1 : 0) }
            current.layout = MosaicArrangement(vertical: true, counts: counts)
            current.pinned = nil
            current.edge = nil
        case .insert(let band, let slot):
            guard let result = view.inserting(source: source, band: band, slot: slot) else { return }
            order = result.order
            current.layout = result.layout
            current.pinned = nil
            current.edge = nil
        case .unpin:
            guard current.pinned == id else { return }
            current.pinned = nil
            current.edge = nil
        case .swap(let target):
            guard let destination = order.firstIndex(of:target), destination != source else { return }
            order.swapAt(source,destination)
            if view.edge == nil { current.layout = view.customLayout }
            if current.pinned == id { current.pinned = target }
            else if current.pinned == target { current.pinned = id }
        case .dock(let edge):
            guard order.count > 1 else { return }
            current.layout = nil
            current.pinned = id
            current.edge = edge
        }
        if move != .reset {
            current.order = order
            model.mosaicPlacements[project] = current
            saveMosaicSizes()
        }
        rebuildContent()
        focusCurrent()
    }
}

/// Only the title and empty header space are handles. Expand and close clicks stay native.
struct MosaicHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> MosaicHandleView {
        let view = MosaicHandleView()
        view.toolTip = "Drag between terminals to insert, or onto one to swap. Right-click for columns."
        return view
    }
    func updateNSView(_ view: MosaicHandleView, context: Context) {}
}

final class MosaicHandleView: NSView {
    private var start: NSPoint?
    private var grab = NSPoint.zero
    private var moving = false
    private var cancelMonitor: Any?
    private weak var grid: MosaicView?
    private weak var tile: MosaicTileView?

    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.openHand) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { finish(); return }
        var node = superview
        while let current = node {
            if let candidate = current as? MosaicTileView { tile = candidate }
            if let candidate = current as? MosaicView { grid = candidate; break }
            node = current.superview
        }
        toolTip = "Drag between terminals to insert, onto a terminal to swap, or to an outer edge to dock. Right-click for columns."
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { grid?.onMove?(tile?.shownID ?? "",.reset); return }
        start = event.locationInWindow
        grab = tile?.convert(event.locationInWindow, from: nil) ?? .zero
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let grid, let tile else { return }
        let p = event.locationInWindow
        if !moving {
            guard hypot(p.x-start.x,p.y-start.y) >= 5 else { return }
            moving = true
            NSCursor.closedHand.push()
            grid.beginDrag(tile, grab: grab)
            cancelMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] key in
                guard key.keyCode == 53 else { return key }
                self?.finish()
                return nil
            }
        }
        let point = grid.convert(p,from:nil)
        grid.moveGhost(to:point)
        grid.previewDrop(at:point,from:tile)
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil, let grid, let tile else { finish(); return }
        let dragged = moving
        let target = grid.drop(at:grid.convert(event.locationInWindow,from:nil),from:tile)
        finish()
        if !dragged { tile.header.rootView.controller.select(tile.header.rootView.tile.shown) }
        else if let target { grid.onMove?(tile.shownID,target.move) }
    }

    private func finish() {
        if let cancelMonitor { NSEvent.removeMonitor(cancelMonitor); self.cancelMonitor = nil }
        if moving { NSCursor.pop(); grid?.endDrag() }
        moving = false
        start = nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let grid, grid.tiles.count > 1 else { return nil }
        let menu = NSMenu()
        if let edge = grid.edge, let tile, tile === (edge.first ? grid.tiles.first : grid.tiles.last) {
            menu.addItem(withTitle: "Return to Grid", action: #selector(unpin(_:)), keyEquivalent: "").target = self
            menu.addItem(.separator())
        }
        for count in 2...min(4, grid.tiles.count) {
            let item = menu.addItem(withTitle: "\(count) Columns", action: #selector(columns(_:)), keyEquivalent: "")
            item.tag = count
            item.target = self
        }
        menu.addItem(.separator())
        for edge in MosaicEdge.allCases {
            let item = menu.addItem(withTitle:edge.title,action:#selector(choose(_:)),keyEquivalent:"")
            item.representedObject = edge.rawValue
            item.target = self
        }
        let others = grid.tiles.filter { $0 !== tile }
        if !others.isEmpty {
            menu.addItem(.separator())
            let swap = NSMenuItem(title:"Swap With",action:nil,keyEquivalent:"")
            let sub = NSMenu()
            for other in others {
                let item = sub.addItem(withTitle:other.header.rootView.tile.name,action:#selector(swapWith(_:)),keyEquivalent:"")
                item.representedObject = other.shownID
                item.target = self
            }
            swap.submenu = sub
            menu.addItem(swap)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle:"Reset Mosaic",action:#selector(choose(_:)),keyEquivalent:"").target = self
        return menu
    }

    @objc private func columns(_ item: NSMenuItem) {
        guard let tile else { return }
        grid?.onMove?(tile.shownID, .columns(item.tag))
    }

    @objc private func unpin(_ item: NSMenuItem) {
        guard let tile else { return }
        grid?.onMove?(tile.shownID, .unpin)
    }

    @objc private func swapWith(_ item: NSMenuItem) {
        guard let tile, let target = item.representedObject as? String else { return }
        grid?.onMove?(tile.shownID,.swap(target))
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard let tile else { return }
        let edge = (item.representedObject as? String).flatMap(MosaicEdge.init(rawValue:))
        grid?.onMove?(tile.shownID,edge.map(MosaicMove.dock) ?? .reset)
    }
}

/// One non-interactive overlay for the duration of a drag. Only redraw on a change of target.
final class MosaicDropGuides: NSView {
    private(set) var move: MosaicMove?
    private var preview: NSRect?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(move: MosaicMove?, preview: NSRect?) {
        guard self.move != move || self.preview != preview else { return }
        self.move = move
        self.preview = preview
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let preview, let move else { return }
        let accent = NSColor.controlAccentColor
        if case .insert = move {
            let line = NSBezierPath(roundedRect: preview, xRadius: 2, yRadius: 2)
            accent.setFill()
            line.fill()
            return
        }
        let outline = NSBezierPath(roundedRect: preview.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
        accent.withAlphaComponent(0.08).setFill()
        outline.fill()
        accent.setStroke()
        outline.lineWidth = 2
        outline.stroke()
    }
}
