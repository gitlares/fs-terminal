import AppKit
import LmuxHooks

extension LmuxController {
    /// A collapsed header can still own the visible mosaic. Never stop a visible project.
    func scheduleProjectSleep() {
        guard persistenceEnabled, sleepCheck == nil, settings.projectSleepMinutes > 0,
              model.projects.contains(where: { !$0.expanded }) else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sleepCheck = nil
                if self.checkProjectSleep() { self.scheduleProjectSleep() }
            }
        }
        sleepCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
    }

    func wakeProject(of ws: Workspace) {
        if let id = ws.projectID { wakeProject(id) }
        else { ws.panes.filter(\.sleeping).forEach(wakePane) }
    }

    func wakeProject(_ id: String) {
        for ws in model.workspaces where ws.projectID == id {
            for p in ws.panes {
                p.idleSample = nil
                if p.sleeping { wakePane(p) }
            }
        }
    }

    private func wakePane(_ p: Pane) {
        guard p.sleeping, pane(id: p.id) === p else { return }
        let resume = Self.resumeCommand(p.claudeSessionID, saved: p.resumeCommand, agent: p.agentKind)
        let input = resume ?? p.launchCommand.flatMap(Self.replayableLaunch).map { " " + $0 + "\n" }
        _ = makePane(id: p.id, cwd: p.cwd, initialInput: input, extraEnvironment: p.resumeEnvironment, waking: p)
        guard !p.sleeping else { return }
        if let session = p.claudeSessionID, resume != nil {
            if p.agent.state == .done { p.restoredDoneSession = session }
            markRelaunching(p, session)
        } else if input == nil {
            restoreScrollback(savedID: p.id, into: p)
        }
        p.surface.setOcclusion(visible: false)
    }

    /// Even a completed turn can have workers or a permission dialog in the terminal.
    static func hasBackgroundWork(_ text: String) -> Bool {
        let s = text.lowercased()
        return showsDialog(s) || ["background agent", "background task", "background shell",
            "background terminal", "pursuing goal", "esc to interrupt", "esc to cancel",
            "waiting for approval", "running in the background"].contains { s.contains($0) }
    }

    /// Reject other jobs on the tty (including stopped jobs) and children without a tty.
    /// Only the shell/login chain and known idle stdio helpers may accompany the foreground job.
    static func isolatedJob(_ pid: pid_t, agent: Bool) -> Bool {
        func processes(_ type: Int32, _ value: UInt32) -> [pid_t]? {
            var ids = [pid_t](repeating: 0, count: 128)
            let capacity = Int32(ids.count * MemoryLayout<pid_t>.size)
            let bytes = proc_listpids(UInt32(type), value, &ids, capacity)
            guard bytes >= 0, bytes < capacity else { return nil }
            return Array(ids.prefix(Int(bytes) / MemoryLayout<pid_t>.size)).filter { $0 > 0 }
        }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.e_tdev != UInt32.max, info.e_tdev != 0, info.e_tpgid > 0,
              let tty = processes(PROC_TTY_ONLY, info.e_tdev), tty.contains(pid) else { return false }
        var allowed: Set<pid_t> = [pid]
        var parent = pid_t(info.pbi_ppid)
        // macOS runs login(1) as root. Verify it is our direct PTY child by
        // ancestry instead of needing privileged access to its process info.
        guard let roots = processes(PROC_PPID_ONLY, UInt32(getpid())) else { return false }
        while tty.contains(parent), allowed.insert(parent).inserted {
            if roots.contains(parent) { break }
            guard let name = ClaudeProcess.name(parent), ClaudeProcess.shells.contains(name),
                  let siblings = processes(PROC_PPID_ONLY, UInt32(parent)), Set(siblings).isSubset(of: allowed),
                  proc_pidinfo(parent, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
            parent = pid_t(info.pbi_ppid)
        }
        guard let children = processes(PROC_PPID_ONLY, UInt32(pid)) else { return false }
        for child in children {
            guard agent, let argv = ClaudeProcess.arguments(child), let exe = argv.first,
                  (["fsterm", "lmux", "lmux-cli"].contains((exe as NSString).lastPathComponent) && argv.dropFirst() == ["mcp"]
                   || (exe as NSString).lastPathComponent == "codebase-memory-mcp"),
                  processes(PROC_PPID_ONLY, UInt32(child))?.isEmpty == true else { return false }
            allowed.insert(child)
        }
        return Set(tty).isSubset(of: allowed)
    }

    func safeToSleep(_ p: Pane, pid: pid_t) -> Bool {
        guard !p.sleeping, !p.busy, !p.failed, !p.customProgram, !p.surface.inputHeld,
              !p.surface.hasPendingInput, p.surface.currentPreedit.isEmpty, !p.surface.hasSelection,
              p.relaunchingSessionID == nil, p.programApp == nil, p.agent.activeSubagents.isEmpty,
              p.agent.usageLimitResets == nil, p.codexHeld.isEmpty, codexPermissionWork[p.id] == nil,
              p.rewindToken == nil, p.pendingRewindNote == nil, !p.rewindMenuLeftOpen,
              !p.needsInput, p.agent.state != .running, p.surface.foregroundPID == pid, pid > 0,
              let cwd = p.cwd, FileManager.default.fileExists(atPath: cwd),
              !waits.values.contains(where: { $0.target == p.id || $0.target == p.workspace?.id || $0.sender == p.id }),
              p.pendingReplies.allObjects.isEmpty,
              let job = ClaudeProcess.representative(ofGroup: pid) else { return false }
        if let session = p.claudeSessionID {
            guard p.agent.state == .done, p.lastSentAt.map({ $0 <= p.stateChangedAt }) ?? true,
                  let transcript = p.transcriptPath, transcript.hasSuffix(session + ".jsonl"),
                  p.runsCodex ? TranscriptPath.isCodexTranscript(transcript) : TranscriptPath.isClaudeTranscript(transcript),
                  FileManager.default.isReadableFile(atPath: transcript),
                  Self.resumeCommand(session, saved: p.resumeCommand, agent: p.agentKind) != nil,
                  p.runsCodex ? Self.agentCommand(of: job) == "codex" : ClaudeProcess.isClaude(job),
                  !Self.hasBackgroundWork(screenTail(p, rows: 16)) else { return false }
        } else {
            guard p.launchCommand == nil, p.runningAgent == nil, p.codexReport == nil,
                  p.agent.state == .idle, savesScrollback(p) else { return false }
        }
        return Self.isolatedJob(job, agent: p.runsClaude)
    }

    /// Require two consistent observations a full idle interval apart. Retry busy panes later.
    @discardableResult
    func checkProjectSleep(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        let delay = TimeInterval(settings.projectSleepMinutes * 60)
        guard persistenceEnabled, delay > 0 else { return false }
        var retry = false
        var saved = false
        for ws in model.workspaces {
            guard let project = model.project(ws.projectID), !project.expanded,
                  project.id != model.selected?.projectID, !onScreen(ws) else { continue }
            for p in ws.panes where !p.sleeping {
                let pid = p.surface.foregroundPID
                guard safeToSleep(p, pid: pid) else { p.idleSample = nil; retry = true; continue }
                let hash = p.surface.activeTextHash()
                guard let sample = p.idleSample, sample.project == project.id, sample.pid == pid, sample.hash == hash else {
                    p.idleSample = (project.id, pid, hash, now)
                    retry = true
                    continue
                }
                guard now - sample.since >= delay else { retry = true; continue }
                if !saved { guard saveNow() else { return true }; saved = true }
                guard saveSleepingOutput(p), safeToSleep(p, pid: pid), p.surface.activeTextHash() == hash else {
                    p.idleSample = nil
                    retry = true
                    continue
                }
                putToSleep(p)
            }
        }
        return retry
    }
}
