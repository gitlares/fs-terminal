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
    case dock(MosaicEdge)
    case reset
}

/// CLI identity survives tab changes and shell restarts. The sidebar keeps its own order.
struct MosaicPlacement: Codable, Equatable {
    var order: [String] = []
    var pinned: String?
    var edge: MosaicEdge?

    func arranged(_ tiles: [MosaicTile]) -> [MosaicTile] {
        var remaining = tiles
        var result: [MosaicTile] = []
        for cli in order {
            if let index = remaining.firstIndex(where: { $0.cli == cli }) {
                result.append(remaining.remove(at: index))
            }
        }
        result += remaining
        if let edge, let index = result.firstIndex(where: { $0.cli == pinned }) {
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

    func moveMosaicTile(_ cli: String, _ move: MosaicMove) {
        guard let view = mosaicView, let selected = model.selected else { return }
        let project = selected.projectID ?? "-"
        var current = model.mosaicPlacements[project] ?? MosaicPlacement()
        var order = view.tiles.map(\.cli)
        guard let source = order.firstIndex(of:cli) else { return }
        switch move {
        case .reset:
            clearMosaicLayout(project)
        case .swap(let target):
            guard let destination = order.firstIndex(of:target), destination != source else { return }
            order.swapAt(source,destination)
            if current.pinned == cli { current.pinned = target }
            else if current.pinned == target { current.pinned = cli }
        case .dock(let edge):
            guard order.count > 1 else { return }
            current.pinned = cli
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

/// Only the title and empty header space are handles. Tab, expand and close clicks stay native.
struct MosaicHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> MosaicHandleView { MosaicHandleView() }
    func updateNSView(_ view: MosaicHandleView, context: Context) {}
}

final class MosaicHandleView: NSView {
    private var start: NSPoint?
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
        toolTip = "Drag to swap, drop at an edge to fill a row or column. Double-click to reset."
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { grid?.onMove?(tile?.cli ?? "",.reset); return }
        start = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let grid, let tile else { return }
        let p = event.locationInWindow
        if !moving {
            guard hypot(p.x-start.x,p.y-start.y) >= 5 else { return }
            moving = true
            NSCursor.closedHand.push()
            cancelMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] key in
                guard key.keyCode == 53 else { return key }
                self?.finish()
                return nil
            }
        }
        grid.previewDrop(at:grid.convert(p,from:nil),from:tile)
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil, let grid, let tile else { finish(); return }
        let dragged = moving
        let target = grid.drop(at:grid.convert(event.locationInWindow,from:nil),from:tile)
        finish()
        if !dragged { tile.header.rootView.controller.select(tile.header.rootView.tile.shown) }
        else if let target { grid.onMove?(tile.cli,target.move) }
    }

    private func finish() {
        if let cancelMonitor { NSEvent.removeMonitor(cancelMonitor); self.cancelMonitor = nil }
        if moving { NSCursor.pop(); grid?.hideDrop() }
        moving = false
        start = nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let grid, grid.tiles.count > 1 else { return nil }
        let menu = NSMenu()
        for edge in MosaicEdge.allCases {
            let item = menu.addItem(withTitle:edge.title,action:#selector(choose(_:)),keyEquivalent:"")
            item.representedObject = edge.rawValue
            item.target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle:"Reset Mosaic",action:#selector(choose(_:)),keyEquivalent:"").target = self
        return menu
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard let tile else { return }
        let edge = (item.representedObject as? String).flatMap(MosaicEdge.init(rawValue:))
        grid?.onMove?(tile.cli,edge.map(MosaicMove.dock) ?? .reset)
    }
}
