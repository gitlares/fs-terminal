### One shared file for every agent

Project Configuration is gone. In its place, **Agent Instructions…** (right-click a project) does one thing: share `AGENTS.md` with every agent in the project.

- Codex, Antigravity, GitHub Copilot, Cursor, OpenCode, Kimi and MiniMax read `AGENTS.md` as it is.
- Claude Code, Gemini CLI and Qwen Code get a one-line file (`CLAUDE.md`, `GEMINI.md`, `QWEN.md`) that says `@AGENTS.md`. Nothing is copied, so editing `AGENTS.md` is enough.
- A file that already has instructions keeps them: the line goes on top. Links and oversized files are left alone. Every change is shown before **Sync** writes it.
- **Link new agents automatically** creates a missing file when an agent starts in the project.
- No more "sync before opening" prompt on every launch: the window reads the files on disk, so there is no state to go stale.

**Removed:** the Rulesync engine (and its Node.js setup), skills, MCP, hooks and permission sync, the `project_rules_sync` tool, and the per-project hooks for Gemini, Kimi and the other agents. **Agent Hooks** now lists Claude Code and Codex. Existing `.rulesync/` folders are left untouched.

Signed with Developer ID. This beta is not notarized.
