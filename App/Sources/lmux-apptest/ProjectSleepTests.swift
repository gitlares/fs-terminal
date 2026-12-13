import Foundation
import LmuxTerminal
@testable import LmuxUI

@MainActor
func runProjectSleep(restore: Bool) async -> Int32 {
    guard (env["LMUX_PANE_COMMAND"] ?? "").hasSuffix("pane-shell") else { return 2 }
    let c = makeController(), r = Report()
    r.section = "project sleep"
    if restore {
        guard let project = c.model.projects.first, let ws = c.model.workspaces.first(where: { $0.projectID == project.id }),
              let p = ws.focusedPane else { return 2 }
        r.check("cold launch skips every renderer, token and PTY in the collapsed project",
                !project.expanded && ws.panes.allSatisfy { $0.sleeping && $0.surface.surface == nil && c.token(for: $0) == nil })
        r.check("dormant title and tabs survive restart", ws.customTitle == "Sleep test" && ws.panes.count == 2)
        c.toggleProject(project)
        r.check("opening the project restores both shells", await waitFor(6) {
            ws.panes.allSatisfy { !$0.sleeping && $0.surface.foregroundPID > 0 && c.token(for: $0) != nil }
        })
        r.check("output survives a restart while asleep", await waitFor(4) { p.surface.readText(viewportOnly: false).contains("SLEEP-MARK") })
        return finish(r,c)
    }

    let original = c.model.selected!
    let project = c.addProject(path: paths.stateDir.path, openTerminal: false)
    let ws = c.newWorkspace(project: project)
    ws.customTitle = "Sleep test"
    let p = ws.panes[0]
    guard let other = c.newTab(p, command: nil, select: false) else { return 2 }
    r.check("default is two minutes", c.settings.projectSleepMinutes == 2)
    r.check("real shells ready", await waitFor(8) {
        ws.panes.allSatisfy { $0.surface.readText().contains("%") && !$0.surface.needsConfirmQuit }
    })
    p.surface.sendText("echo SLEEP-MARK\r")
    other.surface.sendText("sleep 60 &\r")
    _ = await waitFor(4) { p.surface.readText().contains("SLEEP-MARK\n") && other.surface.readText().contains("[1]") }
    let token = c.token(for: p), pid = p.surface.foregroundPID
    var stats = proc_taskinfo()
    let bytes = Int32(MemoryLayout<proc_taskinfo>.size)
    let measured = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &stats, bytes) == bytes
    r.check("idle prompt eligible", c.safeToSleep(p, pid: pid), "pid=\(pid) cwd=\(p.cwd ?? "") shell=\(c.savesScrollback(p))")
    r.check("shell with a background job stays awake", !c.safeToSleep(other, pid: other.surface.foregroundPID))
    r.check("done screen waiting on agents still counts as active",
            LmuxController.hasBackgroundWork("Waiting for 2 background agents to finish")
            && LmuxController.hasBackgroundWork("Pursuing goal (43m)"))
    var pending: (([String:Any]) -> Void)? = c.scopedReply(from: other, to: p) { _ in }
    r.check("outstanding replies protect both peers", !c.safeToSleep(p, pid: pid) && !other.pendingReplies.allObjects.isEmpty)
    pending?(["ok":true])
    pending = nil
    c.select(original)
    c.toggleProject(project)
    c.checkProjectSleep(now: 1)
    c.checkProjectSleep(now: 120)
    r.check("no early eviction", !p.sleeping)
    c.checkProjectSleep(now: 122)
    r.check("idle pane freed, live sibling untouched", p.sleeping && p.surface.surface == nil && !other.sleeping && other.surface.foregroundPID > 0)
    r.check("old token revoked, sleeping pane cannot receive input", c.pane(token: token) == nil && c.send(text:"ignored", toPane:p.id) != .sent)
    r.check("original shell exited", await waitFor(4) { !ClaudeProcess.groupAlive(pid) })
    if measured && !ClaudeProcess.groupAlive(pid) {
        print("INFO  [project sleep] idle shell RSS before exit: \(stats.pti_resident_size / 1024) KiB, original process gone")
    }
    c.toggleProject(project)
    r.check("wake gets a fresh token and process", await waitFor(6) {
        !p.sleeping && c.token(for:p) != token && p.surface.foregroundPID > 0 && p.surface.foregroundPID != pid
    })
    r.check("same pane ID and output", await waitFor(4) { c.pane(id:p.id) === p && p.surface.readText(viewportOnly:false).contains("SLEEP-MARK") })
    p.surface.sendText("unsent")
    r.check("draft prevents sleep", !c.safeToSleep(p, pid:p.surface.foregroundPID))
    p.surface.sendText("\u{15}echo SLEEP-MARK\r")
    other.surface.sendText("kill $!\r")
    _ = await waitFor(5) { ws.panes.allSatisfy { c.safeToSleep($0, pid: $0.surface.foregroundPID) } }
    let agentWS = c.newWorkspace(project: project)
    let agent = agentWS.panes[0]
    let script = paths.stateDir.appendingPathComponent("claude")
    let sid = UUID().uuidString.lowercased()
    let dir = paths.stateDir.appendingPathComponent("projects/fixture")
    let transcript = dir.appendingPathComponent(sid + ".jsonl")
    do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: transcript)
        try Data("#!/bin/sh\necho READY-$2\nread answer\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath:script.path)
    } catch { return 2 }
    let command = script.path + " --resume " + sid
    agent.surface.sendText(command + "\r")
    r.check("test agent started", await waitFor(5) { agent.surface.readText().contains("READY-" + sid) })
    agent.claudeSessionID = sid
    agent.resumeCommand = command
    agent.agent.report(.done, focused: false)
    let agentPID = agent.surface.foregroundPID
    r.check("missing transcript blocks sleep", !c.safeToSleep(agent, pid:agentPID))
    agent.transcriptPath = transcript.path
    r.check("completed resumable agent eligible", c.safeToSleep(agent, pid:agentPID))
    agent.agent.report(.working, focused:false)
    r.check("running agents protected", !c.safeToSleep(agent, pid:agentPID))
    agent.agent.report(.blocked(.permission), focused:false)
    r.check("permission request protected", !c.safeToSleep(agent, pid:agentPID))
    agent.agent.report(.done, focused:false)
    c.toggleProject(project)
    c.settings.projectSleepMinutes = 0
    c.checkProjectSleep(now: 200)
    c.checkProjectSleep(now: 500)
    r.check("Never keeps live processes", !p.sleeping && !other.sleeping)
    c.settings.projectSleepMinutes = 1
    c.checkProjectSleep(now: 550)
    c.checkProjectSleep(now: 612)
    r.check("finished jobs become eligible on subsequent checks", p.sleeping && other.sleeping)
    r.check("completed agent sleeps and exits", await waitFor(3) { agent.sleeping && !ClaudeProcess.groupAlive(agentPID) })
    c.toggleProject(project)
    r.check("wake resumes the same chat", await waitFor(5) { agent.surface.readText().contains("READY-" + sid) })
    c.closeWorkspace(agentWS)
    c.closeWorkspace(original)
    c.toggleProject(project)
    r.check("last project can close without creating a new shell", c.model.selected == nil && c.model.workspaces.count == 1)
    return finish(r,c)
}
