import AppKit
@testable import LmuxUI

@MainActor func gallery(_ dir: URL) async -> Int32 {
    let c = makeReadmeController(size: NSSize(width: 1220, height: 720))
    defer { c.shutdown() }
    do {
        let original = c.model.workspaces[0]
        func project(_ name: String) throws -> Project {
            let d = paths.stateDir.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            return c.addProject(path: d.path, openTerminal: false)
        }
        func terminal(_ project: Project, _ name: String, _ agent: String, _ message: String = "") throws -> Workspace {
            let file = paths.stateDir.appendingPathComponent(UUID().uuidString)
            let script = "#!/bin/sh\nprintf '\\033[2J\\033[H'\ncat <<'EOF'\n" + message.replacingOccurrences(of: "~[", with: "\u{1b}[") + "\nEOF\nexec /bin/cat\n"
            try script.write(to: file, atomically: true, encoding: .utf8)
            chmod(file.path, 0o700)
            let ws = c.newWorkspace(cwd: project.path, program: file.path, project: project)
            let pane = ws.panes[0]
            if ["claude", "codex"].contains(agent) {
                pane.agentKind = agent == "claude" ? .claude : .codex
                pane.claudeSessionID = UUID().uuidString
                pane.sessionModel = name
            } else { ws.customTitle = name; pane.launchCommand = agent }
            return ws
        }
        let api = try project("Atlas")
        let a = try terminal(api, "Claude Sonnet", "claude", """
        ~[1;33m✳ Claude Code~[0m  ~[2m/  Dashboard~[0m

        ~[1m❯ Add a weekly sales chart.~[0m
          Keep the axes readable on mobile.

        ~[32m●~[0m Read ~[1mSalesChart.tsx~[0m
        ~[32m●~[0m Update ~[1mSalesChart.tsx~[0m  ~[32m+14~[0m ~[31m−3~[0m

          ~[2m42~[0m  ~[32m+ <Trend data={sales}~[0m
          ~[2m43~[0m  ~[32m+   ticks={compact ? 3 : 7}~[0m
          ~[2m44~[0m  ~[32m+ />~[0m

          ~[32m✓~[0m Preview ready
        """)
        let b = try terminal(api, "GPT-5.4", "codex", """
        ~[1;36mOpenAI Codex~[0m  ~[2m/  Data pipeline~[0m

        ~[1m› Check the weekly totals.~[0m

        ~[36m•~[0m Compared 7 days of sales
          with the orders export.

          ~[36m▂▂▃▄▅▅▃▅▆▅▇▇▅▆▇█~[0m   ~[32m+18.4%~[0m

          Orders        ~[1m1,284~[0m
          Revenue     ~[1m$84,210~[0m

        ~[36m•~[0m All seven days match.
        """)
        _ = try terminal(api, "Gemini CLI", "gemini", """
        ~[1;34m✦ Gemini CLI~[0m  ~[2m/  Accessibility~[0m

        ~[1m> Review the new chart.~[0m

        ~[34m✦~[0m Checked ~[1mSalesChart.tsx~[0m

          ~[32m✓~[0m Keyboard navigation
          ~[32m✓~[0m Color contrast
          ~[32m✓~[0m Screen reader labels
          ~[32m✓~[0m Reduced motion

          ~[32m4 checks passed~[0m
        """)
        _ = try terminal(api, "Test suite", "", """
        ~[1;35matlas~[0m ~[36mmain~[0m ~[1m❯ npm test~[0m

         ~[35mRUN~[0m   ~[2mvitest  /  dashboard~[0m

         ~[32m✓~[0m  totals.test.ts      ~[2m12ms~[0m
         ~[32m✓~[0m  trends.test.ts      ~[2m24ms~[0m
         ~[32m✓~[0m  chart.test.tsx      ~[2m46ms~[0m

         Test Files   ~[32m3 passed~[0m
              Tests   ~[32m28 passed~[0m
           Duration   ~[1m0.42s~[0m

        ~[1;35matlas~[0m ~[36mmain~[0m ~[1m❯~[0m
        """)
        let studio = try project("Studio")
        _ = try terminal(studio, "Design tokens", "mcode")
        _ = try terminal(studio, "Local server", "")
        let docs = try project("Docs")
        _ = try terminal(docs, "Release notes", "codex")
        _ = try terminal(docs, "Preview", "")
        c.select(a)
        c.closeWorkspace(original)
        c.setMosaic(true)
        c.rebuildContent()
        for (appearance, mode) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            NSApp.appearance = NSAppearance(named: appearance)
            await sleepMs(1200)
            c.refreshPaneChrome()
            c.root.updateHeader()
            await sleepMs(500)
            try c.snapshotPNG(to: dir.appendingPathComponent("atlas-\(mode).png"), scale: 2)
        }

        // The pointer and drop highlight are composited above the live terminal IOSurfaces.
        func frame(_ name:String, _ grid:MosaicView, _ point:NSPoint, _ source:MosaicTileView? = nil) throws {
            guard let image = c.snapshotImage(scale:2), let ctx = CGContext(data:nil,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.scaleBy(x:2,y:2)
            ctx.draw(image,in:c.window.contentView!.bounds)
            if let source {
                let guides = MosaicDropGuides(frame: grid.bounds)
                let drop = grid.drop(at: point, from: source)
                guides.update(move: drop?.move, preview: drop?.rect)
                let rect = grid.convert(grid.bounds, to: nil)
                ctx.saveGState()
                ctx.translateBy(x: rect.minX, y: rect.maxY)
                ctx.scaleBy(x: 1, y: -1)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
                grid.effectiveAppearance.performAsCurrentDrawingAppearance { guides.draw(grid.bounds) }
                NSGraphicsContext.restoreGraphicsState()
                ctx.restoreGState()
            }
            let p = grid.convert(point,to:nil)
            let cursor = source == nil ? NSCursor.arrow:NSCursor.closedHand
            if let icon = cursor.image.cgImage(forProposedRect:nil,context:nil,hints:nil) {
                let k:CGFloat = 1.45
                ctx.draw(icon,in:CGRect(x:p.x-k*cursor.hotSpot.x,y:p.y-k*(cursor.image.size.height-cursor.hotSpot.y),
                                        width:k*cursor.image.size.width,height:k*cursor.image.size.height))
            }
            let rep = NSBitmapImageRep(cgImage:ctx.makeImage()!)
            try rep.representation(using:.png,properties:[:])?.write(to:dir.appendingPathComponent(name+".png"))
        }
        var index = 0
        func drag(_ cli:String, _ target:(MosaicView) -> NSPoint) async throws {
            guard let grid = c.mosaicView, let tile = grid.tiles.first(where:{$0.cli==cli}) else { throw CocoaError(.fileReadUnknown) }
            let start = NSPoint(x:tile.frame.minX+60,y:tile.frame.minY+13)
            let end = target(grid)
            try frame("step\(index)-start",grid,start)
            grid.beginDrag(tile, grab: tile.convert(start, from: grid))
            for i in 1...10 {
                let f = 0.5 - 0.5*cos(Double(i)*Double.pi/10)
                let point = NSPoint(x:start.x+(end.x-start.x)*f,y:start.y+(end.y-start.y)*f)
                grid.moveGhost(to: point)
                try frame("step\(index)-\(i)",grid,point,tile)
            }
            grid.endDrag(animated: false)
            await click(grid,at:start,dragTo:end)
            await sleepMs(650)
            guard let next = c.mosaicView, next !== grid else { throw CocoaError(.fileReadUnknown) }
            try frame("step\(index)-end",next,end)
            index += 1
        }
        try await drag("gemini") { m in
            let rect = m.tiles[1].frame
            return NSPoint(x:rect.midX,y:rect.midY)
        }
        try await drag("codex") { NSPoint(x:$0.bounds.midX,y:12) }
        c.select(b)
        await sleepMs(400)
        try await drag("claude") { NSPoint(x:12,y:$0.bounds.midY) }
        c.moveMosaicTile(a.id,.reset)
        await sleepMs(500)
        try c.snapshotPNG(to:dir.appendingPathComponent("reset.png"),scale:2)
        c.setMosaic(false)
        c.select(b)
        let id = UUID().uuidString
        let gemini = paths.stateDir.appendingPathComponent(".gemini/tmp/atlas")
        try FileManager.default.createDirectory(at: gemini.appendingPathComponent("chats"), withIntermediateDirectories: true)
        try JSONEncoder().encode(["projects": [api.path: "atlas"]]).write(to: paths.stateDir.appendingPathComponent(".gemini/projects.json"))
        try Data(api.path.utf8).write(to: gemini.appendingPathComponent(".project_root"))
        try Data(#"{"type":"gemini","tokens":{"total":14812}}"#.utf8).write(to: gemini.appendingPathComponent("chats/session-demo.jsonl"))
        let base = paths.stateDir.appendingPathComponent("sessions/2026/12/12")
        let claude = paths.stateDir.appendingPathComponent("projects/Atlas")
        for folder in [base, claude] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let log = base.appendingPathComponent("rollout-2026-12-12-\(id).jsonl")
        let chat = claude.appendingPathComponent("\(id).jsonl")
        let now = Date()
        let reset = Int(now.timeIntervalSince1970)
        let event = """
        {"timestamp":"\(now.ISO8601Format())","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":81400},"last_token_usage":{"total_tokens":19520},"model_context_window":258400},"rate_limits":{"primary":{"used_percent":24,"window_minutes":300,"resets_at":\(reset + 8220)},"secondary":{"used_percent":48,"window_minutes":10080,"resets_at":\(reset + 285120)}}}}
        """
        try Data(event.utf8).write(to: log)
        try Data(#"{"type":"assistant","message":{"id":"demo","usage":{"input_tokens":34216,"output_tokens":1532}}}"#.utf8).write(to: chat)
        b.panes[0].transcriptPath = log.path
        a.panes[0].transcriptPath = chat.path
        func measure(_ phase: String) {
            var info = rusage_info_v2()
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(getpid(), RUSAGE_INFO_V2, $0)
                }
            }
            if status == 0 { print("Usage footprint", phase, info.ri_phys_footprint) }
        }
        await sleepMs(800)
        measure("before")
        c.openUsage(in: b)
        await sleepMs(800)
        measure("open")
        c.closeBrowser(b)
        await sleepMs(800)
        measure("closed")
        for _ in 0..<10 {
            c.openUsage(in: b)
            await sleepMs(180)
            c.closeBrowser(b)
            await sleepMs(180)
        }
        await sleepMs(800)
        measure("after ten cycles")
        var cache = UsageSnapshot()
        cache.update(.claude, limits: [UsageWindow("5 hours", 32, Double(reset + 11100))!,
                                      UsageWindow("Weekly", 56, Double(reset + 382500))!], now: now)
        cache.update(.codex, limits: [UsageWindow("5 hours", 24, Double(reset + 8220))!,
                                     UsageWindow("Weekly", 48, Double(reset + 285120))!], now: now)
        cache.update(.gemini, limits: [UsageWindow("Gemini Flash", 9, Double(reset + 7200))!], now: now)
        b.dock.usageCache = cache
        c.openUsage(in: b)
        for (appearance, mode) in [(NSAppearance.Name.darkAqua, "dark"), (.aqua, "light")] {
            NSApp.appearance = NSAppearance(named: appearance)
            await sleepMs(1000)
            try c.snapshotPNG(to: dir.appendingPathComponent("usage-\(mode).png"), scale: 2)
        }
        for n in 1...9 {
            let t = c.attachBrowser(to: b, profile: .personal, url: URL(string: "https://example.com/page\(n)")!)
            t.title = "Page number \(n) title"
        }
        await sleepMs(800)
        try c.snapshotPNG(to: dir.appendingPathComponent("tabs-many-light.png"), scale: 2)
        return 0
    } catch { print(error); return 1 }
}
