import AppKit
import LmuxHooks
import SwiftUI
@testable import LmuxUI

@MainActor
func runProjectConfiguration() async -> Int32 {
    let c = makeController(), r = Report()
    r.section = "Project Configuration"
    do {
        let fm = FileManager.default
        let root = paths.stateDir.appendingPathComponent("Nuboo")
        let other = paths.stateDir.appendingPathComponent("Other")
        for dir in [root,other] { try fm.createDirectory(at:dir,withIntermediateDirectories:true) }
        let project = c.addProject(path:root.path,openTerminal:false)
        let second = c.addProject(path:other.path,openTerminal:false)
        r.check("context menu",c.projectMenu(project,full:true).contains { $0?.title == "Project Configuration…" })
        try "Validate the project before publishing.\n".write(to:root.appendingPathComponent("AGENTS.md"),atomically:true,encoding:.utf8)
        let m = ProjectConfigurationModel(c,project)
        if !m.ready { try await m.adapter.install(); m.ready = true }
        try await m.reload()
        let agents = ["codexcli","claudecode","geminicli"]
        let imported = try await m.adapter.run(.init(action:"import",project:project.path,from:["codexcli"]))
        r.check("native import",imported.items?.first?.kind == "rules")
        let items = [
            ConfigurationItem(name:"project",kind:"rules",text:"---\nroot: true\n---\nValidate the project before publishing.\n",targets:agents),
            ConfigurationItem(name:"review-notes",kind:"skills",text:"---\nname: review-notes\ndescription: Review project notes\n---\nRead the project notes on request.\n",targets:agents),
            ConfigurationItem(name:"permissions",kind:"permissions",text:#"{"permission":{"bash":{"git push":"deny"}}}"#,targets:agents),
            ConfigurationItem(name:"docs",kind:"mcp",text:#"{"type":"http","url":"http://localhost:31337/mcp"}"#,targets:agents)]
        func sync(_ p:Project, _ rows:[ConfigurationItem]) async throws {
            var request = ConfigurationRequest(action:"preview",project:p.path,items:rows,targets:agents,observers:["geminicli"])
            let plan = try await m.adapter.run(request)
            r.check("preview leaves the folder untouched",!RulesyncAdapter.active(p.path) && plan.token != nil)
            request.revision = plan.revision
            request.confirm = plan.token
            _ = try await m.adapter.run(request)
        }
        try await sync(project,items)
        try await sync(second,[ConfigurationItem(name:"notes",kind:"rules",text:"---\nroot: true\n---\nOther project",targets:agents)])
        try await m.reload()
        r.check("saved with no drift",m.snapshot.changed == false && m.snapshot.agents?.allSatisfy { $0.drift.isEmpty } == true)
        let start = ContinuousClock.now
        var current = true
        for _ in 0..<20 {
            if !(await m.adapter.matchesSnapshot(project.path)) { current = false }
        }
        print("Native preflight mean · \(start.duration(to:.now) / 20)")
        r.check("preflight without Node",current)
        let nested = root.appendingPathComponent(".claude/skills/new.txt")
        try Data("added".utf8).write(to:nested)
        let added = await m.adapter.matchesSnapshot(project.path)
        r.check("new skill asset invalidates cache",!added)
        try fm.removeItem(at:nested)
        _ = try await m.adapter.run(.init(action:"status",project:project.path,launch:true))
        let existing = root.appendingPathComponent("AGENTS.md")
        let contents = try Data(contentsOf:existing)
        try Data("changed".utf8).write(to:existing)
        let edited = await m.adapter.matchesSnapshot(project.path)
        r.check("external edit invalidates cache",!edited)
        try contents.write(to:existing)
        var launched = false
        c.prepareProject(project) { launched = $0 }
        r.check("preflight continues unchanged launch",await waitFor(4) { launched })
        let launchedWS = c.newWorkspace(cwd:project.path,command:"echo fs-config-ready",project:project)
        let terminal = launchedWS.panes[0]
        r.check("shared configuration launches through native pane",await waitFor(5) {
            !terminal.surface.inputHeld && screenText(terminal).contains("fs-config-ready")
        })
        r.check("native observer enabled",m.observers == ["geminicli"])
        let group = terminal.surface.foregroundPID
        for cli in ["gemini","opencode","mcode","copilot","cursor-agent","qwen","agy","kimi"] {
            var all = group > 0
            for state in ["idle","working","blocked","working","done","clear"] {
                var event = HookEvent(paneID:terminal.id,name:"FSProgramStatus")
                event.agentType = cli
                event.notificationType = state
                event.claudePGID = group
                event.paneToken = c.token(for:terminal)
                c.handleSocketHook(event)
                all = all && terminal.agentName == (state == "clear" ? nil:cli) && terminal.claudeSessionID == nil
                if state == "blocked" { all = all && terminal.needsInput }
                if state == "done" { all = all && terminal.agent.state == .done }
            }
            r.check("activity lifecycle " + cli, all)
        }
        c.closeWorkspace(launchedWS)
        if let path = env["FS_CONFIG_SHOTS"] {
            let originalName = project.name
            defer { project.name = originalName }
            project.name = "Atlas"
            let holder = NSWindow(contentRect:NSRect(x:-10000,y:-10000,width:950,height:765),styleMask:[.borderless],backing:.buffered,defer:false)
            let v = NSHostingView(rootView:ProjectConfigurationView(model:m))
            holder.contentView = v
            await sleepMs(700)
            for section in ["rules","skills","mcp"] {
                holder.appearance = NSAppearance(named:section == "skills" ? .darkAqua:.aqua)
                m.section = section
                m.inventoryOpen = section == "skills"
                await sleepMs(350)
                v.layoutSubtreeIfNeeded()
                if let rep = v.bitmapImageRepForCachingDisplay(in:v.bounds) {
                    v.cacheDisplay(in:v.bounds,to:rep)
                    try rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:path+"/config-"+section+".png"))
                }
            }
            holder.contentView = nil
        }
        m.preview(global:("review-notes",true))
        r.check("global scope previews both projects",await waitFor(25) { !m.busy } && m.plans.count == 2,m.message)
        m.apply()
        let skill = other.appendingPathComponent(".claude/skills/review-notes/SKILL.md")
        r.check("enable in second project",await waitFor(25) { !m.busy } && fm.fileExists(atPath:skill.path),m.message)
        m.preview(global:("review-notes",false))
        _ = await waitFor(25) { !m.busy }
        m.apply()
        r.check("global off removes managed output",await waitFor(25) { !m.busy } && !fm.fileExists(atPath:skill.path),m.message)
        r.check("second project retains its own instructions",try String(contentsOf:other.appendingPathComponent("AGENTS.md"),encoding:.utf8).contains("Other project"))
    } catch { r.check("native integration",false,error.localizedDescription) }
    return finish(r,c)
}
