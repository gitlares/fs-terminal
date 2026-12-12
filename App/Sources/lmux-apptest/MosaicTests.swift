import AppKit
@testable import LmuxUI

@MainActor
func runMosaicTests() async -> Int32 {
    let c = makeController(), r = Report()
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
    r.check("drop target highlighted",first.subviews.count == count+1)
    let esc = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
        windowNumber:c.window.windowNumber,context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53)!
    NSApp.sendEvent(esc)
    await mouseUp(first,at:center)
    r.check("Escape cancels drag",first.subviews.count == count && c.mosaicView === first && first.tiles.map(\.cli) == order)
    await click(first,at:origin,dragTo:NSPoint(x:-40,y:100))
    r.check("outside drop ignored",c.mosaicView === first)
    await click(first,at:origin,dragTo:center)
    await settle()
    r.check("header drag swaps groups",c.mosaicView?.tiles.map(\.cli) == [order[1],order[0],order[2],order[3]])
    for edge in MosaicEdge.allCases {
        guard let m = c.mosaicView, let source = m.tiles.first(where: { $0.cli == "codex" }) else { break }
        let p = NSPoint(x:edge.vertical ? (edge.first ? 15:m.bounds.width-15):m.bounds.midX,
                        y:edge.vertical ? m.bounds.midY:(edge.first ? 15:m.bounds.height-15))
        await click(m,at:start(source),dragTo:p)
        await settle()
        guard let new = c.mosaicView, let pinned = new.tiles.first(where: { $0.cli == "codex" }) else { break }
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
    let extra = c.newWorkspace(project:project,relaunch:"mcode")
    await settle()
    r.check("new group fits",c.mosaicView?.tiles.count == 5 && c.mosaicView?.tiles.last?.cli == "codex")
    c.closeWorkspace(extra)
    let duplicate = c.newWorkspace(project:project,relaunch:"codex")
    await settle()
    r.check("same agent stays tabbed",c.mosaicView?.tiles.count == 4 && c.mosaicView?.tiles.last?.shownID == duplicate.id)
    c.closeWorkspace(duplicate)
    c.closeWorkspace(workspaces[0])
    await settle()
    r.check("closed pinned group frees space",c.mosaicView?.edge == nil && c.mosaicView?.tiles.count == 3)
    let reopened = c.newWorkspace(project:project,relaunch:"codex")
    await settle()
    r.check("reopened group recovers position",c.mosaicView?.edge == .right && c.mosaicView?.tiles.last?.shownID == reopened.id)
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
