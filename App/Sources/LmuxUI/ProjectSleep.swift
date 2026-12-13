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

    /// Match only the stdio invocation. A database GUI, node script or other
    /// command with the same executable is still a job.
    static func isSleepHelper(_ argv: [String]) -> Bool {
        guard let path = argv.first else { return false }
        let args = Array(argv.dropFirst())
        switch (path as NSString).lastPathComponent {
        case "fsterm", "lmux", "lmux-cli", "SkyComputerUseClient": return args == ["mcp"]
        case "SequelPG": return args == ["--mcp-stdio"]
        case "codebase-memory-mcp": return args.isEmpty
        case "node_repl":
            return path.hasSuffix("/Contents/Resources/cua_node/bin/node_repl")
                && (args.isEmpty || args == ["--require-browser-access"])
        default: return false
        }
    }

    /// Codex can resume a chat without sending SessionStart until the first prompt.
    /// Check the exact rollout held open by this process, never a directory match.
    static func hasOpenRollout(_ pid: pid_t, session: String) -> Bool {
        guard ClaudeCommand.isSessionID(session) else { return false }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: 512)
        let stride = MemoryLayout<proc_fdinfo>.stride
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride))
        guard bytes > 0 else { return false }
        for file in files.prefix(Int(bytes) / stride) where file.proc_fdtype == PROX_FDTYPE_VNODE {
            var vnode = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout.size(ofValue: vnode))
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &vnode, size) == size else { continue }
            let path = withUnsafeBytes(of: &vnode.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if path.hasSuffix("-" + session + ".jsonl"), TranscriptPath.isCodexTranscript(path),
               FileManager.default.isReadableFile(atPath: path) { return true }
        }
        return false
    }

    /// Only pristine launch screens may restart without a completed turn.
    /// An arbitrary saved shell command must never be automatically replayed here.
    static func pristineLaunch(_ command: String, argv: [String], screen: String, pid: pid_t) -> Bool {
        guard let exe = argv.first, !hasBackgroundWork(screen) else { return false }
        let name = (exe as NSString).lastPathComponent
        let lower = screen.lowercased()
        if command == "mcode" {
            return name == "minimax-code" && argv.count == 1 && lower.contains("ready")
                && lower.contains("ask mcode") && lower.contains("tips for getting started")
        }
        guard name == "codex", lower.contains("? for shortcuts") || lower.contains("ask codex"),
              Self.replayableLaunch(command) == command else { return false }
        // Strip only the switches added by fsterm codex, never a prompt or --last.
        var args = argv.dropFirst()
        if args.first == "--no-daemon" { args = args.dropFirst() }
        while args.first == "-c", let value = args.dropFirst().first, ["command", "args", "env_vars"].contains(where: { value.hasPrefix("mcp_servers.fsterm." + $0 + "=") }) {
            args = args.dropFirst(2)
        }
        if command == "codex" { return args.isEmpty }
        guard args.count == 2, args.first == "resume", let session = args.last,
              command == "codex resume " + session else { return false }
        return hasOpenRollout(pid, session: session)
    }

    /// CPU totals use Mach ticks. Background housekeeping is normal, sustained
    /// activity or a replacement helper resets the entire quiet interval.
    static func helpersQuiet(_ before: [pid_t:UInt64], _ after: [pid_t:UInt64]) -> Bool {
        guard before.keys == after.keys else { return false }
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return after.allSatisfy { pid, ticks in
            guard let old = before[pid], ticks >= old else { return false }
            return Double(ticks - old) * Double(scale.numer) / Double(scale.denom) < 200_000_000
        }
    }

    /// Reject other jobs on the tty (including stopped jobs) and children without a tty.
    /// Only the shell/login chain and known idle stdio helpers may accompany the foreground job.
    static func isolatedJob(_ pid: pid_t, agent: Bool, cpu: inout [pid_t:UInt64]) -> Bool {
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
            var stats = proc_taskinfo()
            let bytes = Int32(MemoryLayout.size(ofValue: stats))
            guard agent, let argv = ClaudeProcess.arguments(child), isSleepHelper(argv),
                  processes(PROC_PPID_ONLY, UInt32(child))?.isEmpty == true,
                  proc_pidinfo(child, PROC_PIDTASKINFO, 0, &stats, bytes) == bytes,
                  stats.pti_numrunning == 0 else { return false }
            cpu[child] = stats.pti_total_user + stats.pti_total_system
            allowed.insert(child)
        }
        return Set(tty).isSubset(of: allowed)
    }

    func safeToSleep(_ p: Pane, pid: pid_t, observe: ([pid_t:UInt64]) -> Void = { _ in }) -> Bool {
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
        let untouched = !p.surface.hadUserInput && p.agent.state == .idle && p.codexTurnStartedAt == nil
            && p.promptAt == nil && !p.hooksHeard && (p.codexReport == nil || p.codexReport == .idle)
        if let session = p.claudeSessionID {
            guard p.agent.state == .done, p.lastSentAt.map({ $0 <= p.stateChangedAt }) ?? true,
                  let transcript = p.transcriptPath, transcript.hasSuffix(session + ".jsonl"),
                  p.runsCodex ? TranscriptPath.isCodexTranscript(transcript) : TranscriptPath.isClaudeTranscript(transcript),
                  FileManager.default.isReadableFile(atPath: transcript),
                  Self.resumeCommand(session, saved: p.resumeCommand, agent: p.agentKind) != nil,
                  p.runsCodex ? Self.agentCommand(of: job) == "codex" : ClaudeProcess.isClaude(job),
                  let screen = p.surface.activeScreenText(), !Self.hasBackgroundWork(screen) else { return false }
        } else if let launch = p.launchCommand {
            guard untouched, let argv = ClaudeProcess.arguments(job), let screen = p.surface.activeScreenText(),
                  Self.pristineLaunch(launch, argv: argv, screen: screen, pid: job) else { return false }
        } else {
            guard p.runningAgent == nil, p.codexReport == nil,
                  p.agent.state == .idle, savesScrollback(p) else { return false }
        }
        var cpu = [pid_t:UInt64]()
        guard Self.isolatedJob(job, agent: p.runsClaude || p.launchCommand != nil, cpu: &cpu) else { return false }
        observe(cpu)
        return true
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
                var cpu = [pid_t:UInt64]()
                guard safeToSleep(p, pid: pid, observe: { cpu = $0 }) else { p.idleSample = nil; retry = true; continue }
                let hash = p.surface.activeTextHash()
                guard let sample = p.idleSample, sample.project == project.id, sample.pid == pid, sample.hash == hash,
                      Self.helpersQuiet(sample.cpu, cpu) else {
                    p.idleSample = (project.id, pid, hash, now, cpu)
                    retry = true
                    continue
                }
                p.idleSample?.cpu = cpu
                guard now - sample.since >= delay else { retry = true; continue }
                if !saved { guard saveNow() else { return true }; saved = true }
                var finalCPU = [pid_t:UInt64]()
                guard (p.launchCommand != nil || saveSleepingOutput(p)),
                      safeToSleep(p, pid: pid, observe: { finalCPU = $0 }),
                      Self.helpersQuiet(cpu, finalCPU), p.surface.activeTextHash() == hash else {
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
