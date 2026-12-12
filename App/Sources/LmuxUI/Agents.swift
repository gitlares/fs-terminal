import AppKit

// FS Terminal: the agent CLIs a project's + menu offers. Installed ones start in a new terminal
// in the project's folder; missing ones can be installed there with their vendor's own
// installer, after the user confirms the exact command. Nothing is bundled or downloaded by the
// app itself: the install runs, visibly, in the user's shell.

/// One agent CLI: the binaries that run it (first found wins) and its official installers.
struct AgentCLI {
    let name: String
    let binaries: [String]
    /// Vendor-documented install command for macOS.
    let install: String
    /// A Homebrew alternative, used instead of `install` when brew is present.
    var brew: String? = nil
    /// `install` runs npm, so it needs Node.js.
    var needsNode: Bool = false

    var command: String { binaries[0] }

    static let catalog: [AgentCLI] = [
        AgentCLI(name: "Claude Code", binaries: ["claude"],
                 install: "curl -fsSL https://claude.ai/install.sh | bash"),
        AgentCLI(name: "Codex", binaries: ["codex"],
                 install: "npm install -g @openai/codex", brew: "brew install --cask codex", needsNode: true),
        AgentCLI(name: "Antigravity CLI", binaries: ["agy"],
                 install: "curl -fsSL https://antigravity.google/cli/install.sh | bash"),
        AgentCLI(name: "Gemini CLI", binaries: ["gemini"],
                 install: "npm install -g @google/gemini-cli", brew: "brew install gemini-cli", needsNode: true),
        AgentCLI(name: "GitHub Copilot", binaries: ["copilot"],
                 install: "npm install -g @github/copilot", needsNode: true),
        AgentCLI(name: "Cursor Agent", binaries: ["cursor-agent", "agent"],
                 install: "curl https://cursor.com/install -fsS | bash"),
        AgentCLI(name: "OpenCode", binaries: ["opencode"],
                 install: "curl -fsSL https://opencode.ai/install | bash"),
        AgentCLI(name: "Qwen Code", binaries: ["qwen"],
                 install: "npm install -g @qwen-code/qwen-code@latest", brew: "brew install qwen-code", needsNode: true),
        AgentCLI(name: "Kimi Code", binaries: ["kimi"],
                 install: "curl -fsSL https://code.kimi.com/kimi-code/install.sh | bash"),
        AgentCLI(name: "MiniMax Code", binaries: ["mcode"],
                 install: "curl -fsSL https://filecdn.minimax.chat/public/install.sh | bash"),
    ]

    static func named(_ command: String) -> AgentCLI? {
        catalog.first { $0.binaries.contains(command) }
    }
}

/// An entry of a project's menu: an action, or a submenu of actions.
struct ProjectMenuItem {
    let title: String
    /// An agent CLI whose logo leads the entry, or an SF Symbol name for other actions.
    var cli: String? = nil
    var symbol: String? = nil
    var run: (() -> Void)? = nil
    var children: [ProjectMenuItem] = []
}

extension LmuxController {
    /// The commands found on the user's shell PATH (agents, brew, npm), nil until checked.
    /// Checked in the background when the app starts and, at most every 20 s, when a project
    /// row is hovered (so a CLI installed meanwhile shows up).
    public func refreshInstalledAgents(force: Bool = false) {
        if !force, let t = model.agentsCheckedAt, Date().timeIntervalSince(t) < 20 { return }
        model.agentsCheckedAt = Date()
        let names = Set(AgentCLI.catalog.flatMap(\.binaries) + ["brew", "npm"])
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        DispatchQueue.global(qos: .utility).async {
            let found = Self.commandsOnPath(names, shell: shell)
            NSLog("lmux: agent CLIs on PATH: %@", found.sorted().joined(separator: " "))
            DispatchQueue.main.async { MainActor.assumeIsolated { self.model.installedCommands = found } }
        }
    }

    /// The user's PATH as their login shell sets it (agents installed by npm, brew or a vendor
    /// script live in folders a GUI app's own PATH lacks), plus the usual install folders.
    nonisolated static func commandsOnPath(_ names: Set<String>, shell: String) -> Set<String> {
        let home = NSHomeDirectory()
        var dirs = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.opencode/bin",
                    "\(home)/.bun/bin", "\(home)/.npm-global/bin", "\(home)/.volta/bin"]
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("fsterm-path-\(getpid())")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: shell)
        p.arguments = ["-ilc", "printf '%s' \"$PATH\" > '\(out.path)'"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil {
            let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: kill)
            p.waitUntilExit()
            kill.cancel()
        }
        if let path = try? String(contentsOf: out, encoding: .utf8) {
            dirs = path.split(separator: ":").map(String.init) + dirs
        }
        try? FileManager.default.removeItem(at: out)
        let fm = FileManager.default
        return names.filter { name in dirs.contains { fm.isExecutableFile(atPath: "\($0)/\(name)") } }
    }

    /// Agents for the + menu: the catalog's installed ones, then custom ones from
    /// `defaults write dev.fsterminal.app agents -array …` (any command line).
    func agentMenuItems(in project: Project) -> [ProjectMenuItem] {
        let custom = (UserDefaults.standard.stringArray(forKey: "agents") ?? [])
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && AgentCLI.named($0) == nil }
        guard let found = model.installedCommands else {
            // Not checked yet: the classic three plus any custom ones.
            return (["claude", "codex", "gemini"] + custom).map { cmd in
                ProjectMenuItem(title: "New \(AgentCLI.named(cmd)?.name ?? cmd)", cli: cmd,
                                run: { [weak self] in self?.newTerminal(in: project, command: cmd) })
            }
        }
        var items: [ProjectMenuItem] = []
        var missing: [ProjectMenuItem] = []
        for agent in AgentCLI.catalog {
            if let bin = agent.binaries.first(where: found.contains) {
                items.append(ProjectMenuItem(title: "New \(agent.name)", cli: bin,
                                             run: { [weak self] in self?.newTerminal(in: project, command: bin) }))
            } else {
                missing.append(ProjectMenuItem(title: "\(agent.name)…", cli: agent.command,
                                               run: { [weak self] in self?.confirmInstall(agent, in: project) }))
            }
        }
        for cmd in custom {
            items.append(ProjectMenuItem(title: "New \(cmd)", cli: cmd, run: { [weak self] in self?.newTerminal(in: project, command: cmd) }))
        }
        if !missing.isEmpty { items.append(ProjectMenuItem(title: "Install Agent", symbol: "arrow.down.circle", children: missing)) }
        return items
    }

    /// Shows the exact installer before running it in a new terminal in the project's folder,
    /// then starts the agent there. A relaunch later runs only the agent.
    func confirmInstall(_ agent: AgentCLI, in project: Project) {
        guard !headless else { return }
        let found = model.installedCommands ?? []
        let useBrew = agent.brew != nil && found.contains("brew")
        let install = useBrew ? agent.brew! : agent.install
        let alert = NSAlert()
        if agent.needsNode && !useBrew && !found.contains("npm") {
            alert.messageText = "\(agent.name) needs Node.js"
            alert.informativeText = "Its installer uses npm. Install Node.js (nodejs.org, or Homebrew), then try again.\n\n\(install)"
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Open nodejs.org")
            if alert.runModal() == .alertSecondButtonReturn, let url = URL(string: "https://nodejs.org/en/download") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        alert.messageText = "Install \(agent.name)?"
        alert.informativeText = "FS Terminal opens a terminal in \(project.name) and runs its official installer:\n\n\(install)\n\nThen it starts \(agent.command). Signing in happens in that terminal, with the agent itself."
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        // A new login shell after the install picks up the PATH the installer may have added.
        let run = "\(install) && \"$SHELL\" -lic \(agent.command)"
        project.expanded = true
        newWorkspace(cwd: project.path, command: run, project: project, relaunch: agent.command)
        model.agentsCheckedAt = nil
    }

    /// The agent CLI to start again in `pane` on relaunch when no session was captured (an agent
    /// typed by hand, or one whose hooks didn't run): read from the pane's foreground process,
    /// remembered while the pane is gone at quit, forgotten once the pane is back at its shell.
    func agentToRelaunch(_ pane: Pane) -> String? {
        if pane.claudeSessionID != nil { return nil }
        let fg = pane.surface.foregroundPID
        if fg > 0, let pid = ClaudeProcess.representative(ofGroup: fg) {
            pane.runningAgent = Self.agentCommand(of: pid)
        }
        return pane.runningAgent
    }

    /// The catalog binary a process runs: `codex`, or `node …/bin/gemini` for npm-installed CLIs.
    static func agentCommand(of pid: pid_t) -> String? {
        guard let argv = ClaudeProcess.commandLine(pid)?.argv, let first = argv.first else { return nil }
        let names = Set(AgentCLI.catalog.flatMap(\.binaries))
        func base(_ s: String) -> String { (s as NSString).lastPathComponent }
        if names.contains(base(first)) { return base(first) }
        if ["node", "bun", "deno"].contains(base(first)), argv.count > 1, names.contains(base(argv[1])) {
            return base(argv[1])
        }
        return nil
    }
}
