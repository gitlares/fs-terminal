- Codex sessions started or resumed from the project menu now use a separate server for each terminal when MCP is enabled. This keeps terminal supervision connected to the correct project. Use `fsterm codex` from a shell.
- Terminal messages and pending replies stay in the sender’s original project. Opening a terminal from the CLI without a folder follows the calling terminal’s project even when another project is on screen.
- Drag a terminal between two others to insert it. A single line marks the insertion point. The title menu also offers two, three or four columns.
- Fixed ⌥Tab and ⇧⌥Tab when the terminal receives the key directly. Both shortcuts stay in the active project in Mosaic and Single views. Use ⌘P to switch across projects.

**After updating**, reopen any Codex session still using the shared server from the project menu, or run `fsterm codex resume` in that project's shell. Use a Codex CLI that supports `--no-daemon`. FS Terminal asks agents to report blocked requests and leave permission prompts to you. It cannot disable desktop tools provided by other apps.

[Watch the demo](https://gitlares.github.io/fs-terminal/#demo) · [Agents working together](https://github.com/gitlares/fs-terminal#agents-working-together)

Signed with Developer ID. This beta is not notarized.
