import AppKit
@testable import LmuxUI

@MainActor
func runMosaicTests() async -> Int32 {
    let c = makeController(), r = Report()
    // Concurrent test runs must never share saved placements or divider widths.
    let suite = "dev.fsterminal.tests.mosaic.\(UUID().uuidString)"
    c.defaults = UserDefaults(suiteName: suite)!
    defer { c.defaults.removePersistentDomain(forName: suite) }
    c.model.mosaicSizes = [:]
    c.model.mosaicPlacements = [:]
    r.section = "Mosaic"
    let project = c.addProject(path:paths.stateDir.path,openTerminal:false)
    c.setMosaic(true)
    let names = ["codex","claude","gemini","opencode"]
    let workspaces = names.map { c.newWorkspace(project:project,relaunch:$0) }
    let sidebar = c.model.workspaces.map(\.id)
    func settle() async {
        await sleepMs(150)
        c.window.contentView?.layoutSubtreeIfNeeded()
    }
    await settle()
    guard let first = c.mosaicView, first.tiles.count == 4 else {
        r.check("four tiles",false)
        return finish(r,c)
    }
    func start(_ tile:MosaicTileView) -> NSPoint {
        NSPoint(x:tile.frame.minX+37,y:tile.frame.minY+13)
    }
    let order = first.tiles.map(\.cli)
    let dest = first.tiles[1].frame
    let origin = start(first.tiles[0])
    r.check("header receives mouse", first.hitTest(first.convert(origin,to:first.superview)) is MosaicHandleView,
            String(describing:first.hitTest(first.convert(origin,to:first.superview))))
    let center = NSPoint(x:dest.midX,y:dest.midY)
    let count = first.subviews.count
    await dragBegin(first,from:origin,to:center)
    func capture(_ view: MosaicView, _ name: String) {
        guard let path = env["FS_MOSAIC_SHOTS"], let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path + "/" + name + ".png"))
    }
    let guides = first.subviews.compactMap { $0 as? MosaicDropGuides }.first
    r.check("drop target highlighted", guides?.move == .swap(first.tiles[1].shownID))
    capture(first, "swap")
    for (side, zone) in first.dropZones() {
        let point = NSPoint(x: zone.midX, y: zone.midY)
        r.check("wide target for \(side)", (side.vertical ? zone.width : zone.height) > 70)
        await mouseUp(first, at: point, type: .leftMouseDragged)
        r.check("guide matches drop on \(side)", guides?.move == .dock(side) &&
                first.drop(at: point, from: first.tiles[0])?.move == .dock(side))
        capture(first, "drag-" + side.rawValue)
    }
    await mouseUp(first, at: center, type: .leftMouseDragged)
    r.check("moving back restores swap", guides?.move == .swap(first.tiles[1].shownID))
    r.check("divider is not a dead zone", first.drop(at: NSPoint(x:dest.minX-1, y:dest.midY), from:first.tiles[0])?.move == .swap(first.tiles[1].shownID))
    let esc = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
        windowNumber:c.window.windowNumber,context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53)!
    NSApp.sendEvent(esc)
    await mouseUp(first,at:center)
    await settle()
    r.check("Escape cancels drag",first.subviews.count == count && c.mosaicView === first && first.tiles.map(\.cli) == order)
    await click(first,at:origin,dragTo:NSPoint(x:-40,y:100))
    r.check("outside drop ignored",c.mosaicView === first)
    await click(first,at:origin,dragTo:center)
    await settle()
    r.check("header drag swaps terminals",c.mosaicView?.tiles.map(\.cli) == [order[1],order[0],order[2],order[3]])
    for edge in MosaicEdge.allCases {
        guard let m = c.mosaicView, let source = m.tiles.first(where: { $0.cli == "codex" }) else { break }
        let p = NSPoint(x:edge.vertical ? (edge.first ? 15:m.bounds.width-15):m.bounds.midX,
                        y:edge.vertical ? m.bounds.midY:(edge.first ? 15:m.bounds.height-15))
        let preview = m.drop(at:p,from:source)?.rect
        await click(m,at:start(source),dragTo:p)
        await settle()
        guard let new = c.mosaicView, let pinned = new.tiles.first(where: { $0.cli == "codex" }) else { break }
        r.check("preview matches final frame \(edge)", preview == pinned.frame)
        let span = edge.vertical ? pinned.frame.height:pinned.frame.width
        let expected = (edge.vertical ? new.bounds.height:new.bounds.width)-2*MosaicView.gap
        r.check("dock \(edge)",new.edge == edge && abs(span-expected)<1 && (edge.first ? new.tiles.first:new.tiles.last) === pinned)
        r.check("other three adapt \(edge)",new.tiles.filter { $0 !== pinned }.allSatisfy {
            !pinned.frame.intersects($0.frame) && (edge.vertical ? abs($0.frame.width-pinned.frame.width)<2 : abs($0.frame.height-pinned.frame.height)<2)
        })
        if let path = env["FS_MOSAIC_SHOTS"], let rep = new.bitmapImageRepForCachingDisplay(in:new.bounds) {
            new.cacheDisplay(in:new.bounds,to:rep)
            try? rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:path+"/mosaic-\(edge.rawValue).png"))
        }
    }
    r.check("sidebar and sessions preserved",sidebar == c.model.workspaces.map(\.id) && workspaces.allSatisfy { $0.panes[0].surface.window === c.window })
    if let grid = c.mosaicView, grid.edge == .right, let pinned = grid.tiles.last {
        let x = pinned.frame.minX-2
        let width = pinned.frame.width
        await click(grid,at:NSPoint(x:x,y:100),dragTo:NSPoint(x:x-40,y:100))
        await settle()
        r.check("side divider resizes",pinned.frame.width > width+25)
    }
    let sizes = c.model.mosaicSizes
    c.model.mosaicPlacements = [:]
    c.model.mosaicSizes = [:]
    c.loadMosaicSizes()
    r.check("restore project layout and sizes",c.model.mosaicPlacements[project.id]?.edge == .right && c.model.mosaicSizes == sizes)
    if let grid = c.mosaicView, let tile = grid.tiles.last {
        let order = grid.tiles.map(\.shownID)
        let handle = grid.hitTest(grid.convert(start(tile), to: grid.superview)) as? MosaicHandleView
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: grid.convert(start(tile), to: nil),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: c.window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        if let menu = handle?.menu(for: event), let item = menu.item(withTitle: "Return to Grid") {
            menu.performActionForItem(at: menu.index(of: item))
        }
        await settle()
        r.check("return to grid keeps order and custom sizes", c.mosaicView?.edge == nil &&
                c.mosaicView?.tiles.map(\.shownID) == order && c.model.mosaicSizes == sizes)
        if let free = c.mosaicView, let source = free.tiles.last {
            let expected = free.drop(at: NSPoint(x: free.bounds.maxX-12, y: free.bounds.midY), from: source)?.rect
            c.moveMosaicTile(source.shownID, .dock(.right))
            await settle()
            r.check("preview respects saved divider", c.mosaicView?.tiles.last?.frame == expected)
        }
    }
    let extra = c.newWorkspace(project:project,relaunch:"mcode")
    await settle()
    r.check("new terminal fits",c.mosaicView?.tiles.count == 5 && c.mosaicView?.tiles.last?.cli == "codex")
    c.closeWorkspace(extra)
    let duplicate = c.newWorkspace(project:project,relaunch:"codex")
    await settle()
    let original = workspaces[0]
    let ids = c.mosaicView?.tiles.map(\.shownID) ?? []
    r.check("two Codex terminals have separate tiles",ids.count == 5 && ids.contains(duplicate.id) && ids.last == original.id)
    r.check("both Codex terminals are visible", [duplicate,original].allSatisfy { $0.panes[0].surface.window === c.window })
    r.check("sidebar keeps one Codex group", c.model.cliGroups([duplicate,original]).count == 1)
    c.renameWorkspace(duplicate, to: "Review")
    c.select(original)
    await settle()
    r.check("focus does not move or hide duplicate", c.mosaicView?.tiles.map(\.shownID) == ids)
    r.check("custom title in header", c.mosaicView?.tiles.first { $0.shownID == duplicate.id }?.header.rootView.tile.name == "Review")
    if let grid = c.mosaicView, let source = grid.tiles.first(where: { $0.shownID == duplicate.id }),
       let target = grid.tiles.first(where: { $0.shownID == original.id }) {
        await click(grid, at: start(source), dragTo: NSPoint(x: target.frame.midX, y: target.frame.midY))
        await settle()
    }
    r.check("drag swaps same-agent tiles independently", c.mosaicView?.tiles.last?.shownID == duplicate.id && c.model.mosaicPlacements[project.id]?.pinned == duplicate.id)
    c.moveMosaicTile(original.id, .dock(.right))
    c.model.mosaicPlacements = [:]
    c.loadMosaicSizes()
    c.rebuildContent()
    await settle()
    r.check("restore the exact pinned Codex terminal",c.mosaicView?.tiles.last?.shownID == original.id)
    let legacy = Data(#"{"order":["claude","codex"],"pinned":"codex","edge":"right"}"#.utf8)
    c.model.mosaicPlacements[project.id] = try? JSONDecoder().decode(MosaicPlacement.self, from: legacy)
    c.rebuildContent()
    await settle()
    r.check("old layout migrates without grouping",c.mosaicView?.tiles.count == 5 && c.mosaicView?.edge == .right &&
        c.mosaicView?.tiles.first?.cli == "claude" && c.model.mosaicPlacements[project.id]?.byWorkspace == true)
    c.moveMosaicTile(original.id, .dock(.right))
    c.closeWorkspace(duplicate)
    await settle()
    r.check("closing one duplicate preserves the other",c.mosaicView?.tiles.last?.shownID == original.id && c.mosaicView?.tiles.count == 4)
    c.closeWorkspace(workspaces[0])
    await settle()
    r.check("closed pinned terminal frees space",c.mosaicView?.edge == nil && c.mosaicView?.tiles.count == 3)
    let reopened = c.newWorkspace(project:project,relaunch:"codex")
    await settle()
    r.check("new Codex does not inherit closed terminal pin",c.mosaicView?.edge == nil && c.mosaicView?.tiles.count == 4)
    let shells = [c.newWorkspace(project:project), c.newWorkspace(project:project)]
    await settle()
    r.check("shells also get separate tiles", c.mosaicView?.tiles.count == 6 && shells.allSatisfy { c.model.mosaicShown.contains($0.id) })
    c.moveMosaicTile(reopened.id, .dock(.right))
    let other = c.addProject(path:paths.stateDir.deletingLastPathComponent().path,openTerminal:false)
    c.newWorkspace(project:other,relaunch:"codex")
    c.newWorkspace(project:other,relaunch:"claude")
    await settle()
    r.check("other project independent",c.mosaicView?.edge == nil)
    c.select(reopened)
    await settle()
    if let grid = c.mosaicView, let tile = grid.tiles.first {
        let event = NSEvent.mouseEvent(with:.leftMouseDown,location:grid.convert(start(tile),to:nil),modifierFlags:[],
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:c.window.windowNumber,context:nil,eventNumber:0,clickCount:2,pressure:1)!
        c.window.sendEvent(event)
        await settle()
    }
    r.check("double click resets project",c.mosaicView?.edge == nil && c.model.mosaicPlacements[project.id] == nil && c.model.mosaicSizes.isEmpty)
    return finish(r,c)
}
