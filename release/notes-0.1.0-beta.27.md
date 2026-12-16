### Instructions for every agent, tidier browser tabs, ssh fixed

- **FS_AGENTS.md: one file every agent inherits.** In **Agent Instructions…** the new *All projects* tab edits `~/.fsterminal/FS_AGENTS.md`, saved as you type. Claude Code imports it with one `@` line in `~/.claude/CLAUDE.md`; Codex, Gemini, Qwen and OpenCode get a managed block that is rewritten on every save. Anything you wrote outside the block stays. *What an agent reads* shows the files a chosen agent reads for itself (Codex, for example). Agents already running pick the change up on their next session.
- **Browser tabs.** Each tab has its own ✕, like Chrome, and the bottom bar no longer has one. With many tabs they shrink to their icon; hover for the title. The Artifacts button moved to the right group of the titlebar.
- **An artifact shows no address bar** or navigation, only the artifact.
- **ssh works again.** The `ssh` wrapper looked for a `ghostty` program the app did not ship, so `ssh host` failed with "no such file or directory". It now falls back to `xterm-256color` for that connection, as intended.
- **Notifications.** The app asks for permission at launch and plays the sound you chose. **Settings → Notifications** shows the status and has a test button.
- A document icon on a project row opens its Agent Instructions.

Signed with Developer ID. This beta is not notarized.
