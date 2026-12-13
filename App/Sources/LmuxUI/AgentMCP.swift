import Foundation

// FS Terminal: the browser tools (`fsterm mcp`) registered with every agent CLI found on this Mac,
// through each agent's own command (`claude mcp add -s user`, `codex mcp add`, `gemini mcp add -s
// user`): no agent's config file is edited by hand. On by default; Settings → General turns it
// off, which removes them again. Runs only when something changed (first launch, the app moved,
// the switch flipped), in the background, so a normal launch starts nothing.

extension LmuxController {
    /// The `fsterm` inside this bundle (nil in a dev run without one).
    var fstermBinary: String? {
        guard let p = paths.binDir?.appendingPathComponent("fsterm").path,
              FileManager.default.isExecutableFile(atPath: p) else { return nil }
        return p
    }

    /// Only rewrite app launches and resumes. Leave arbitrary shell input untouched.
    static func codexMCPInput(_ input: String) -> String {
        let line = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ClaudeCommand.hasControlCharacter(line),
              let words = ClaudeCommand.shellWords(line), words.first == "codex",
              words.count == 1 || words[1] == "resume" || words[1].hasPrefix("-"),
              !words.contains(where: { $0 == "--remote" || $0.hasPrefix("--remote=") }) else { return input }
        return " fsterm " + line + (input.hasSuffix("\n") ? "\n" : "")
    }

    static let mcpScript = """
    export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$HOME/.bun/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
    add="$1"; done=""
    if command -v claude >/dev/null 2>&1; then
      claude mcp remove -s user fsterm >/dev/null 2>&1
      [ "$add" = 1 ] && claude mcp add -s user fsterm -- "$FSTERM_BIN" mcp >/dev/null 2>&1 && done="$done,Claude Code"
    fi
    if command -v codex >/dev/null 2>&1; then
      codex mcp remove fsterm >/dev/null 2>&1
      [ "$add" = 1 ] && codex mcp add fsterm -- "$FSTERM_BIN" mcp >/dev/null 2>&1 && done="$done,Codex"
    fi
    if command -v gemini >/dev/null 2>&1; then
      gemini mcp remove -s user fsterm >/dev/null 2>&1
      [ "$add" = 1 ] && gemini mcp add -s user fsterm "$FSTERM_BIN" mcp >/dev/null 2>&1 && done="$done,Gemini"
    fi
    printf '%s' "${done#,}"
    """

    /// Register (or remove) the browser MCP so it matches the setting. `force`: run even if the
    /// last run already did this (the Settings switch).
    func syncAgentMCP(force: Bool = false, done: (() -> Void)? = nil) {
        guard !headless, let bin = fstermBinary else { done?(); return }
        let on = settings.agentBrowserMCP
        let want = on ? bin : ""
        guard force || settings.mcpRegisteredPath != want else { done?(); return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", Self.mcpScript, "zsh", on ? "1" : "0"]
        var env = ProcessInfo.processInfo.environment
        env["FSTERM_BIN"] = bin
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        p.terminationHandler = { [weak self] proc in
            let agents = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let ok = proc.terminationStatus == 0
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if ok {
                        self.settings.mcpRegisteredPath = want
                        self.settings.mcpAgents = on ? agents : ""
                    }
                    done?()
                }
            }
        }
        do { try p.run() } catch { done?() }
    }
}
