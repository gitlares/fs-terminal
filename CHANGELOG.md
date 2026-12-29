# Changelog

Every FS Terminal release, newest first. Updates install from **FS Terminal → Check for
Updates…**; downloads are on the [releases page](https://github.com/gitlares/fs-terminal/releases).

## 0.1.0-beta.31 — 2026-12-29

- Press **⌘N** to start a separate terminal in your project. **⌘T** no longer opens a terminal tab. Split panes and browser tabs still work as before.
- When you reopen a project, each hidden terminal tab becomes a separate terminal. The visible pane stays in its original split.
- **Fork Session** opens the fork in a separate terminal. Existing scripts that use `new-tab` also get a separate terminal.
- FS Terminal now waits until drawing finishes to read the cursor, reducing the risk of a freeze during rapid updates.

## 0.1.0-beta.30 — 2026-12-22

- Press **⌘O** to search all saved projects by name or path. Use the arrow keys and Return to open a project, or click its row.
- **Projects → Switch Project** lists every project alphabetically and marks the current one. Choosing an open project brings its window forward.
- To choose a folder for a new project, use **Projects → New Project…** (**⇧⌘N**).

## 0.1.0-beta.29 — 2026-12-22

- Open **Projects** in the sidebar or press **⇧⌘O** to choose a project. An open project comes to the front. A different project opens in its own window.
- FS Terminal reopens only the last project you used. On first launch, choose **Create Project** to get started.
- To bring an older ungrouped terminal into a project, open that project and choose **Projects → Restore Ungrouped Terminal** in the sidebar.

## 0.1.0-beta.28 — 2026-12-17

- Terminal padding now defaults to 6 points horizontally and 4 vertically, down from 14 and 10. Custom padding settings still take precedence.
- The gap between tiles shrinks from 5 points to 2. When you drag a terminal, the insertion line stays centered in the gap.

## 0.1.0-beta.27 — 2026-12-16

- **FS_AGENTS.md: one file every agent inherits.** In **Agent Instructions…**, the *All projects* tab edits `~/.fsterminal/FS_AGENTS.md`. Claude Code imports it with one `@` line in its `CLAUDE.md`; Codex, Gemini, Qwen and OpenCode get a managed block that is rewritten on every save, and what you wrote outside it is never touched. *What an agent reads* shows the files a chosen agent reads for itself. Agents already open read the change on their next session.
- **Browser tabs:** each tab has its own ✕ (the bottom bar's is gone), many tabs shrink to their icon with the title on hover, and the Artifacts button moved to the titlebar's right group.
- **An artifact shows no address bar or navigation**, only the page.
- **ssh works again.** The shell's `ssh` wrapper called a `ghostty` program the app did not include, so `ssh host` failed. It now falls back to `xterm-256color` for that connection.
- **Notifications:** permission is requested at launch and the chosen sound plays. **Settings → Notifications** shows the status and has a test button.
- A document button on each project row opens Agent Instructions.

## 0.1.0-beta.26 — 2026-12-15

- **A rail of projects when the sidebar is hidden.** Hiding the sidebar (⌃⌘S) now leaves a narrow strip with one icon per project. The active project is outlined, and a dot shows an agent that is working (green) or waiting for you (orange). Hover an icon to list that project's terminals and click one to switch to it; click the icon to jump to the project.

## 0.1.0-beta.25 — 2026-12-14

- **One shared file for every agent.** Project Configuration is replaced by **Agent Instructions…**, which shares `AGENTS.md`: agents that read it use it as it is, and Claude Code, Gemini CLI and Qwen Code get a one-line `@AGENTS.md` file. No copies, no sync state, no prompt on every launch. A file with instructions keeps them, links are never written through, and each change is shown before it is written.
- **Removed:** the Rulesync engine and its Node.js setup, skills, MCP, hooks and permission sync, the `project_rules_sync` tool, and project hooks for agents other than Claude Code and Codex. Existing `.rulesync/` folders are untouched. The app is smaller.

## 0.1.0-beta.24 — 2026-12-14

- **ssh to a server without Ghostty's terminfo works.** `htop`, `nano` and other ncurses tools no longer stop with "cannot initialize terminal type": the connection falls back to `xterm-256color`. Nothing is installed on the server, and a `shell-integration-features` value in your Ghostty config wins.
- **Project Configuration opens projects with symlinked skills.** A link inside a skills folder (a skill that lives elsewhere in the repo) is left alone and listed as "Linked, not managed" instead of blocking the whole preview. FS Terminal never writes through a link.
- **⌘↩ no longer leaves full screen.** Ghostty binds it to full screen; it now goes to the terminal instead. **View → Enter Full Screen** (⌃⌘F) is unchanged, and you can bind ⌘↩ again in your Ghostty config.
- Drag a terminal onto the left or right half of another tile to insert beside it. The other terminals keep their relative order. The title menu no longer offers a swap action.

## 0.1.0-beta.23 — 2026-12-12

- Collapsed projects can now release idle Codex and MCode launch screens and their recognized MCP helpers. Submitted prompts, pending approvals and background jobs keep terminals awake.

## 0.1.0-beta.22 — 2026-12-12

- Collapsed projects load their terminals on demand. Idle shells and safely resumable chats can sleep after two minutes. Change the delay in Settings → General. Active jobs stay open.

## 0.1.0-beta.21 — 2026-12-12

- Codex sessions started or resumed from the project menu now use a separate server for each terminal when MCP is enabled. This keeps terminal supervision connected to the correct project. Use `fsterm codex` from a shell.
- Terminal messages and pending replies stay in the sender’s original project. Opening a terminal from the CLI without a folder follows the calling terminal’s project even when another project is on screen.
- Drag a terminal between two others to insert it. A single line marks the insertion point. The title menu also offers two, three or four columns.
- Fixed ⌥Tab and ⇧⌥Tab when the terminal receives the key directly. Both shortcuts stay in the active project in Mosaic and Single views. Use ⌘P to switch across projects.

## 0.1.0-beta.20 — 2026-12-12

- Mosaic shows wider drop zones for full rows and columns, highlights the destination before you drop and lets you return a pinned terminal to the grid from its title menu.
- Project Usage now describes the default CLI login consistently. The panel skips MiniMax account checks.
- The updated demo shows how to swap terminals and dock a full row or column. The guide covers History, Agent Hooks, Project Home and keyboard shortcuts.
- History rows remember each project's name instead of looking it up on every redraw, so hovering and scrolling a long history costs less.

## 0.1.0-beta.19 — 2026-12-12

- **A single top bar.** The window's title strip now runs edge to edge with one hairline under it, and the sidebar opens and closes with a short slide and fade (off with Reduce Motion).
- **Project Usage, redesigned.** Totals, sessions with each agent's logo and context bar, and account limits as rings with the agent's icon inside. A gauge button in the top bar opens it, and **Project Usage** now lives under **View**. MiniMax no longer shows an error card: its quota needs an API key, which FS Terminal does not ask for.
- **Move terminals in Mosaic.** A visible grip on every tile, a picture of the tile that follows the cursor while you drag, and **Swap With** in the header's right-click menu. **⌥Tab** and **⇧⌥Tab** rotate through the tiles on screen, in the order you laid them out.
- **History shows the agent and the project** on every row.
- **The browser opens on the project's page.** The first local site a project visits becomes its page, or choose **Use This Page as Project Home** in the panel's **+** menu.
- **Agent Hooks in the app menu.** Every agent is listed the same way, marked when its hooks are in place and offered for install when not.

## 0.1.0-beta.18 — 2026-12-12

- **See which agents are really restricted.** Project Configuration marks each selected agent **Restriction enforced**, **Pending sync** or **Instruction only**. Antigravity CLI and GitHub Copilot cannot enforce project permissions, so they show as instruction only. Banners warn about unsynced changes and offer **Preview & Sync…**.
- **Let an agent write your rules, with your approval.** **Draft with Agent** sends the task to an agent already open in the project. Agents request a sync with the new `project_rules_sync` tool; you review the exact changes and nothing is written until you approve. You can also tell the other open agents to re-read the rules.
- **Project menu with icons.** The **+** menu shows each agent's logo and is shorter: New Terminal, New Browser, your agents and Run Command. Usage, Configuration and an **Organize** submenu live in the right-click menu.
- Markdown rules now say plainly that they only ask the model and block nothing.
- `lmux list` and `fsterm new-terminal` always say "terminal" in their output.

## 0.1.0-beta.17 — 2026-12-12

- Mosaic stacks two terminals when the window is too narrow for side-by-side use. Pinned layouts stay in place.
- Use **Projects → New Project…** to open a folder and **New Terminal** to start a session. The CLI now accepts `fsterm new-terminal`.
- Removed the first-launch import prompt, configuration detection and third-party terminal importer. Existing projects and saved settings are preserved.

## 0.1.0-beta.16 — 2026-12-12

- **One tile per terminal.** Keep two Codex sessions or several shells side by side in Mosaic. Move, expand or close each independently. The sidebar still groups sessions by agent.
- **Agent communication stays within the project.** Agents can list only their own project’s terminals. Reading, messaging and waiting for another terminal require **Settings → General → Agents can talk to each other**, which is off by default. An ungrouped terminal sees only itself.
- **Find a terminal by its sidebar name.** Use the name directly or filter `terminals_list` by `name`. Matching ignores case and accents. If two names match in the same project, use the terminal ID.

## 0.1.0-beta.15 — 2026-12-12

- **Project Usage** opens beside your terminal. Right-click a project or use the side panel’s **+** menu. Switch from **Project** to **All** for a global view. See reported tokens for open Claude Code and Codex sessions, plus the last context size and account snapshot when Codex records them.
- **Gemini CLI and Kimi Code.** See the latest saved session for the project, separately from the open-session total. Kimi also reports context size when available.
- **See account limits.** Check remaining allowance and time until reset for Claude Code, Codex, Gemini CLI, Kimi Code and MiniMax. Available windows depend on the plan and authentication method. Account limits span projects. Missing data is marked unavailable and partial counts carry a **+**.
- **Refresh while visible.** Project Usage shows the last reading from memory, then refreshes in the background for open agents only. Checks repeat every two minutes while visible and stop when you switch away or close the tab. Failed checks keep the last successful result.

## 0.1.0-beta.14 — 2026-12-12

- **Arrange your mosaic.** Drag a terminal title onto another to swap positions. Drop it on an edge to fill a row or column. Each project remembers its layout. Double-click a title to reset it.
- **Configure a project once.** Right-click the project and choose Project Configuration to import rules, skills and MCP servers. Review changes per CLI, spot edits made elsewhere and restore the last sync. The optional Rulesync adapter requires Node.js 22.22+ and npm.
- **Choose where skills run.** Enable skills for individual agents, one project or all managed projects. Native skill discovery keeps instructions available on demand.
- **Track more agents.** Enable activity hooks for Gemini, OpenCode, Copilot, Cursor, Antigravity and Qwen. Kimi and MiniMax have manual profile templates. Permission events depend on CLI support.
- **Find the right session faster.** Project groups are easier to scan, Claude and Codex can show model names, and custom titles take priority. Close confirmations appear in the center. The browser toolbar is simpler and Claude Artifacts appears with a connected Claude session.

## 0.1.0-beta.13 — 2026-12-12

- **Switch terminals with ⌘P.** Press Return to go back to the previous terminal, or search by project, CLI, title or number. The switcher includes background tabs and split panes.
- **Project tabs.** Keep the same browser and Markdown tabs as you switch terminals. Claude can open an agent tab and Codex can continue on the same page. Personal web tabs still require explicit sharing and stay read-only for agents.
- **Markdown preview and editing.** Choose Browser → Open Markdown… to open local UTF-8 files up to 2 MiB. Share a draft for reading or editing, then save it yourself with ⌘S. FS Terminal checks for external changes before saving.
- **CLI logos** identify agents in the sidebar and mosaic. Split panes keep their own tab bars, and jumping to a hidden tab restores keyboard focus.

## 0.1.0-beta.12 — 2026-12-12

- **The sidebar groups a project's terminals by agent**, like the mosaic: a row says which agent
  it is ("Claude Code", with its session's title under it), and several of the same agent nest
  under one row ("Codex  2") that folds them.
- **Resize the mosaic's tiles:** drag the gap between two tiles (or two rows); a double-click
  evens them out. Each project keeps its sizes, across relaunches too.
- The mosaic's gutters take the terminal's color, a shade darker, instead of the window's gray,
  and every tile has a hairline edge.

## 0.1.0-beta.11 — 2026-12-12

- **Mosaic view.** All the terminals of a project on screen at once, as tiles that arrange
  themselves. Terminals of the same CLI share a tile, with tabs ("Codex · 2"), and each tile
  shows its agent's state.
- **Mosaic / Single** at the right of the titlebar, with the browser button. `⇧⌘↩` (or a tile's
  expand button) shows one terminal alone and brings the mosaic back. Also in View → Mosaic View.
- The tab strip lost its four buttons (new tab, split right, split down, browser): new terminals
  come from the project's + menu, the browser from the titlebar or `⇧⌘B`. `⌘D` and `⇧⌘D` still
  split, from the keyboard or the File menu.
- Closing a terminal moves to the next one of the same project.

## 0.1.0-beta.10 — 2026-12-11

- **Help → FS Terminal Website** and **Help → What's New** (this changelog).
- A new [website](https://gitlares.github.io/fs-terminal/) and this changelog.

## 0.1.0-beta.9 — 2026-12-11

- **Agents talk to each other, end to end.** `terminal_ask` sends a request to the agent in
  another terminal (by name: `codex`, `claude`) and returns its answer in one call. Tested with
  Claude Code and Codex: about 2 seconds for a short question.
- A message with several lines arrives as one prompt, and the answer is the agent's real reply
  (Codex's from its own session file, even when its hooks aren't trusted).
- **Safe by default:** nothing is typed while that agent is working or waiting for you (a
  question, a permission or a folder-trust prompt); the asking agent is told to wait or ask you.
- `terminal_wait` waits for the turn the message started, not for a state change the typing caused.

## 0.1.0-beta.8 — 2026-12-11

- `terminal_read` (MCP) and `fsterm read ID`: what another terminal shows, so an agent can check
  what another one did. Needs Settings → Agents can talk to each other.

## 0.1.0-beta.7 — 2026-12-11

- **Settings → Agents can talk to each other** (off by default) and the MCP tools
  `terminals_list`, `terminal_send` and `terminal_wait`.

## 0.1.0-beta.6 — 2026-12-11

- **Your Claude artifacts, listed natively:** the Artifacts button shows your claude.ai artifacts
  with search, read from your own claude.ai gallery when you're signed in in the side browser.
  No cookie or token is read.
- **Artifacts open alone:** an artifact fills the side browser, without claude.ai's bars.

## 0.1.0-beta.5 — 2026-12-11

- **Agents come back even without hooks:** FS Terminal notes which agent CLI runs in each
  terminal (also one typed by hand) and starts it again there on relaunch.

## 0.1.0-beta.4 — 2026-12-11

- **Agent catalog in a project's + menu:** Claude Code, Codex, Antigravity, Gemini, GitHub
  Copilot, Cursor Agent, OpenCode, Qwen Code, Kimi Code and MiniMax Code start in the project's
  folder. **Install Agent** runs the vendor's official install command after you confirm it.

## 0.1.0-beta.3 — 2026-12-11

- **Fix:** "Check for Updates…" stays in the FS Terminal menu.
- The product site moved to `docs/`; lmux's website and translated READMEs were removed.

## 0.1.0-beta.2 — 2026-12-11

- **Artifacts button** in the title bar.
- **Agents come back** when you reopen the app, in their folder; Claude Code and Codex resume
  their conversation.
- Everything says **FS Terminal**; terminal settings live in `~/.config/fs-terminal/config`.
- A new browser starts blank and loads nothing until you type.

## 0.1.0-beta — 2026-12-11

First beta of FS Terminal, a fork of [lmux](https://github.com/sooftware/lmux) by Soohwan Kim.

- **Projects:** local folders that group terminals and agents in the sidebar.
- **Side browser (WebKit):** ⇧⌘B or the globe in a pane's header; ⌘-clicked links open there.
- **Claude artifacts** open in the side browser, signed in as you.
- **Browser tools for agents:** `fsterm browser …` and an MCP server for Claude Code, Codex and
  Gemini. Agents get their own browser, never your sign-ins.
- **Light:** a 20 MB app; hidden browsers hibernate after 5 minutes.
- **Updates with Sparkle.**
