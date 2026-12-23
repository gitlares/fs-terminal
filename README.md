<p align="center">
  <img src="assets/fs-terminal-icon-1024.png" alt="FS Terminal" width="128">
</p>

<h1 align="center">FS Terminal</h1>

<p align="center">
  Run Claude Code, Codex, Gemini and other CLIs side by side on macOS.<br>
  Arrange terminals, share a browser and manage agent settings by project.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-2E3440?logo=apple&logoColor=white" alt="macOS 14+">
  <img src="https://img.shields.io/badge/built%20on-libghostty-5E81AC" alt="built on libghostty">
  <img src="https://img.shields.io/badge/fork%20of-lmux-88C0D0" alt="fork of lmux">
  <img src="https://img.shields.io/badge/license-MIT-A3BE8C" alt="MIT">
</p>

<p align="center">
  <a href="https://gitlares.github.io/fs-terminal/"><b>Website</b></a> ·
  <a href="https://github.com/gitlares/fs-terminal/releases"><b>Download</b></a> ·
  <a href="CHANGELOG.md"><b>What's new</b></a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/atlas-dark.png">
  <img src="docs/atlas-light.png" alt="Atlas with Claude Code, Codex, Gemini and a test runner in four tiles" width="1220">
</picture>

<p align="center">
  <a href="https://gitlares.github.io/fs-terminal/#demo">Watch the 19-second demo</a> ·
  <a href="docs/atlas-dark.png">Dark</a> · <a href="docs/atlas-light.png">Light</a> ·
  <a href="#agent-instructions">Share instructions with your agents</a>
</p>

---

## Get started

[Download FS Terminal 0.1.0-beta.30 for Apple silicon](https://github.com/gitlares/fs-terminal/releases/download/v0.1.0-beta.30/FS-Terminal-0.1.0-beta.30.dmg) · macOS 14 or later

1. Open the DMG and drag **FS Terminal** to Applications. This beta is signed with Developer ID
   and is not notarized. If macOS blocks the first launch, verify the download before choosing
   **Open Anyway** under **System Settings → Privacy & Security**.
2. Click **Create Project…** and pick a folder. Git is optional.
3. Use **+** beside the project to start a shell or an agent. Add another terminal to try
   [Mosaic](#mosaic-view). Sign in to each agent through its own CLI.
4. Check **FS Terminal → Agent Hooks** for installed integrations. Claude Code and Codex hooks
   apply to your macOS user.

Already installed? Choose **FS Terminal → Check for Updates…**.

## Find your way around

| Action | Default shortcut or menu |
|---|---|
| Switch projects | `⇧⌘O` or **Projects** in the sidebar |
| Find a saved project by name or path | `⌘O` |
| Choose a folder for a new project | `⇧⌘N` |
| Start a terminal | `⌘N` or `fsterm new-terminal` |
| Switch to an open terminal | `⌘P` |
| Cycle through terminals in this project | `⌥Tab` / `⇧⌥Tab` |
| Open a tab or split right / down | `⌘T` · `⌘D` / `⇧⌘D` |
| Search closed sessions | `⇧⌘H` |
| Toggle the project browser | `⇧⌘B` |
| Check tokens and account limits | **View → Project Usage** |
| Share one set of instructions with every agent | Right-click a project → **Agent Instructions…** |

## Working with projects

### Projects

Each project has its own window. FS Terminal reopens the last project you used.
Press **⌘O** to find a saved project by name or path. **Projects → Switch Project**
lists all projects alphabetically and marks the current one. Selecting an open project
brings its window forward. You can also switch from **Projects** in the sidebar.
To recover a terminal saved without a project in an earlier version, open the destination
project and choose **Restore Ungrouped Terminal** in the sidebar’s **Projects** menu.

Open two Codex sessions and give them distinct names, such
as **Backend** and **Review**. Each gets a separate tile. Both can use the project's
[shared panel](#project-tabs-and-markdown).

- Every terminal and agent created in a project starts in its folder. `⌘N` on a project's row
  stays in that project.
- A project's `+` menu offers New Terminal, every agent CLI you have installed (Claude Code, Codex,
  Antigravity, Gemini, GitHub Copilot, Cursor Agent, OpenCode, Qwen Code, Kimi Code, MiniMax Code),
  **Run Command…** (any CLI) and New Browser. **Install Agent** lists the missing ones: FS Terminal
  shows the vendor's official install command, and after you confirm runs it in a new terminal in
  the project's folder, then starts the agent (sign-in happens there, with the agent). Nothing is
  bundled for the agent itself. Activity signals depend on the CLI. Session history and resume
  are available for Claude and Codex. To add your own commands to the menu:
  `defaults write dev.fsterminal.app agents -array "npm run dev" aider`
- Right-click the project header to rename or remove the project. Click the header to collapse it.
  Drag terminals to reorder them within the project.
- **Agents come back when you reopen their project.** Claude Code and Codex resume their session (from
  their hooks). Any other agent or command you opened a terminal for (Gemini, MiniMax, a dev
  server) starts again in its folder.
- **Removing a project never touches its files.** Removing it closes its terminals.
- Project folders and layouts are local to this Mac. History uses local session records.
  FS Terminal does not sync folders with ChatGPT Projects or Claude Projects.

### Memory use in collapsed projects

Collapse a project to let its idle terminals sleep. After two quiet minutes FS Terminal
can close a shell at its prompt or a completed Claude Code or Codex session with a
readable transcript and a resume command. Untouched Codex and MCode prompts can also
sleep. For a resumed Codex chat without a first turn, FS Terminal verifies that Codex
has the matching session file open. Recognized idle MCP helpers can sleep with their
agent. The project header shows a dot while terminals are live and a lightning bolt
for reported work or input requests.

Running commands, background jobs, pending approvals, unsent input and conversations
waiting for replies keep their terminals awake. If FS Terminal cannot verify that a
process can be safely restarted, it leaves it running. Expand the project to wake its terminals.

A shell starts fresh in its folder. In-memory variables and shell functions are lost.
Saved output follows the scrollback setting. In **Settings → General**, change the
delay or choose **Never** to keep terminals running.

### Agent Instructions

Every agent in a project can follow the same instructions, kept in one file: `AGENTS.md`.

Right-click a project and choose **Agent Instructions…**. The window lists each agent and how it
gets the file:

- **Codex, Antigravity, GitHub Copilot, Cursor, OpenCode, Kimi and MiniMax** read `AGENTS.md` as it is.
- **Claude Code, Gemini CLI and Qwen Code** read their own file (`CLAUDE.md`, `GEMINI.md`,
  `QWEN.md`). **Sync** gives that file one line, `@AGENTS.md`, which each CLI expands. Nothing is
  copied, so editing `AGENTS.md` is enough: there is nothing to sync again.

The **All projects** tab edits `FS_AGENTS.md`, one file in `~/.fsterminal` that every agent inherits
before its own instructions. Claude Code imports it with a single `@` line in `~/.claude/CLAUDE.md`;
Codex, Gemini, Qwen and OpenCode get a block with its text, rewritten each time you save (what you
wrote outside the block is never touched). Agents already open read the change on their next
session. **What an agent reads** shows the files a chosen agent uses for itself.

A file that already has instructions keeps them: the line goes on top and the rest stays. A link
to another file, or a file too large to read, is left alone. Nothing is written until you press
**Sync**, and the window shows each change first. Turn on **Link new agents automatically** and an
agent that starts in the project gets its missing file; a file with content is never edited
without you.

This is an instruction, not a lock: an agent can ignore it, and FS Terminal does not enforce
permissions. What the window shows comes from the files on disk, so it never goes out of date.

Projects that used the earlier Project Configuration keep their `.rulesync/` folder untouched;
FS Terminal no longer reads it.

### Switch terminals with ⌘P

Press **⌘P** and **Return** to go back to the previous terminal. Type a project, CLI,
session title or list number to jump directly to a match. Use ↑ and ↓ to move through
the results and Esc to cancel. The switcher includes split panes and background tabs.
It reveals a collapsed project and puts the keyboard in the chosen terminal.

The sidebar lists the current project’s terminals. Claude Code and Codex rows show the
latest model reported in the session when available. Double-click a row or right-click →
**Rename Terminal…** to set a name. Clear the name to restore automatic naming.

### History and open terminals

Use `⌥Tab` and `⇧⌥Tab` to cycle within the active project in either view. Mosaic follows the
tile order. Single view follows the project’s terminal list. Use `⇧⌘O` to switch projects.

To resume a closed
Claude Code or Codex chat, press `⇧⌘H` (**View → Search History**). Each result shows the agent
icon, chat title and project when available. Search for a phrase, select a result and press
Return to reopen that session.

### Project Usage

Click the gauge in the top bar, choose **View → Project Usage** or use the side panel’s **+** menu.
Switch between **Project** and **All** to see one folder or all open agents. Each scope checks only
the agents present, once per provider. The native tab reads open Codex and Claude Code sessions on demand. A **+** after a token count
marks incomplete coverage. Codex can also report its last context size and an account snapshot.

Opening the tab refreshes shared account limits and time until reset in the background. Claude Code and Codex
use their own CLIs. Gemini CLI and Kimi Code require a current default OAuth login. MiniMax
does not report account limits: its quota needs an API key, which FS Terminal does not ask for. Short windows, model quotas and overall weekly or monthly limits show separate countdowns when the provider reports them. No extra app or daemon is required.

Gemini and Kimi show the latest saved session for this folder separately from the total.
Other CLIs show **Unavailable**. The tab shows the last project reading from memory while it refreshes.
Checks repeat every two minutes while visible and stop on closing or switching away.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/usage-dark.png">
  <img src="docs/usage-light.png" alt="Project Usage with sample tokens, Codex context and Claude Code account limits" width="1220">
</picture>

[Dark](docs/usage-dark.png) · [Light](docs/usage-light.png) · [CLI support and privacy](docs/agent-usage-design.md)

### Mosaic view

Watch how to give Codex a full row and Claude a full column, then open Usage.
These captures use the native app with scripted sample sessions.

![Arranging four terminals in FS Terminal](docs/mosaic.gif)

[Replay the demo with playback controls](https://gitlares.github.io/fs-terminal/#demo)

- **One tile per terminal.** Open multiple sessions of the same agent or several shells side by side.
  Each can be moved, expanded and closed independently. Each tile's header shows the agent's state (Working, Needs you, Done).
- **Drag the grip or title.** A thin line between two terminals marks where a new tile
  will fit. For example, drag a third terminal between two side-by-side tiles to make
  three columns. Drop on the left or right half of a tile to insert beside it.
  The other terminals keep their relative order. Press Escape to cancel.
- **Right-click a title** and choose **2 Columns**, **3 Columns** or **4 Columns**.
  The choices depend on how many terminals are open.
- **Drop at an outer edge** to fill a row or column. Right-click the pinned title and
  choose **Return to Grid** to release it.
- **Drag dividers** to resize. Double-click a divider for equal sizes or a title to restore
  the automatic layout. Each project remembers its layout independently of the sidebar.
- **Click a tile to work in it.** Its expand button, or `⇧⌘↩`, shows that terminal alone; the
  same keys bring the mosaic back. The titlebar's Mosaic / Single buttons do the same, and the
  choice is remembered.
- **New terminals come from the project's + menu** (an agent, or a shell) and land in their tile.
- A browser opened with the globe sits right of the whole mosaic.

### Project tabs and Markdown

The right panel belongs to the project. Switch between Claude, Codex and other terminals
to keep the same selected tab, page and draft.
Use **+** for **New Personal Tab**, **New Agent Tab**, **Project Usage** or **Open Markdown…**.
Ask the next agent to use `browser_list` and reuse the tab ID with `browser_snapshot`
and `browser_click`. Opening another page creates a new tab. Agent tabs use the shared
agent cookie store. Project filtering routes requests from recognized panes, and does
not isolate processes running as the same macOS user.

Use **Browser → Open Markdown…**, the **+** menu, or a local Markdown link in the terminal.
Switch between preview and plain text with the pencil and eye. Save with the toolbar or ⌘S
in the editor. The native preview handles headings, bullets, fenced code and inline formatting.
UTF-8 .md and .markdown files up to 2 MiB are supported. The key button grants agents
read access to the current draft or permission to replace it with `browser_type`.
Draft changes stay in memory until saved. Sharing permissions reset on relaunch.
Files outside the project and terminal folders need to be reopened manually.

### Built-in browser (WKWebView)

macOS's own WebKit. No Chromium, no Electron.

- `⇧⌘B`, or the globe at the right of the titlebar, docks a browser beside the project's terminals, sharing
  the same draggable divider as splits. The expand button makes it fill the terminal. `⌘L` jumps
  to the address bar.
- **Project Home.** The first local HTTP site becomes the starting page for that project.
  For example, visiting `http://localhost:3000/orders` saves `http://localhost:3000/`.
  For a specific route, open the page and choose **+ → Use This Page as Project Home**.
  Choose **New Personal Tab** for a blank tab.
- **Links open here by default.** ⌘-click a web link in a terminal and it opens in the side
  browser; ⌥⌘-click opens your default browser. Settings → General → "Open links in the side
  browser" flips the default.
- Back, forward, reload, address bar (`localhost:3000`, URLs or a search), and **…** for opening in
  your default browser or copying a screenshot and saving it to Downloads.
- Cookies and logins persist. HTTPS, `localhost`, and local HTML files inside the project's
  folders all load. A file outside them asks first.
- **Empty tabs defer WebKit until navigation or a page action.** A browser restored after relaunch is just a URL
  until you look at it, and closing one releases its WebKit processes.
- **Hidden browsers hibernate.** A browser out of sight for 5 minutes gives its WebKit back
  (about 65 MB) and keeps only its URL; it reloads when you look at it or an agent drives it.
  Unsent form text is lost. Settings → General turns this off.

### Claude Artifacts

Official artifacts open as the real thing, from claude.ai. There is no clone and nothing is
re-rendered locally.

- **Artifacts Claude Code opens land in the side browser.** FS Terminal sets `$BROWSER` in its
  panes to `fsterm-open`, which Claude Code (and most CLIs) use to open pages: web pages go to
  the browser beside that pane, signed in as you. Sign-in and OAuth pages still go to your
  default browser, and so does everything when the app isn't running.
- ⌘-click an artifact link (`https://claude.ai/artifact/…`) in any terminal to open it there too.
- **The Artifacts button** appears when the selected project has a connected Claude session.
  The searchable list
  belongs to your Claude account and is shared across projects. When you're signed in to claude.ai in the side browser, the list is your claude.ai
  gallery as that browser shows it: FS Terminal opens the gallery with the same session in a
  hidden web view, reads the artifact links (address and title) and closes it, at most every 10
  minutes or with ↻. Artifacts you opened here are listed too; signed out, it offers claude.ai's
  sign-in. FS Terminal never reads Claude's cookies or tokens and calls no claude.ai API.
- **An artifact opens alone:** in the side browser the artifact fills the panel, without
  claude.ai's bars or an address bar, still signed in as you (Settings → My Claude artifacts turns both off).
- You sign in to claude.ai inside the browser yourself, once. FS Terminal never reads, imports or
  copies cookies from other browsers, and uses no private APIs. The user agent is WebKit's own
  plus `FSTerminal/0.1`, with no impersonation.
- If something doesn't work in WebKit, the Safari button opens the same page in your default
  browser.

### A browser your agents can use

The same functions are exposed as a CLI and as an MCP server. Both are thin clients of the app's
local control socket (a Unix domain socket, private to your user), so there is no second browser
and no AI model inside.

```sh
fsterm browser open localhost:3000        # an agent browser in this project
fsterm browser snapshot                   # text outline, interactive elements numbered [n]
fsterm browser click 3
fsterm browser type 5 "hello" --submit
fsterm browser screenshot --out shot.png
fsterm browser console                    # console.* and uncaught errors
fsterm browser eval "document.title"
fsterm browser close
```

MCP (stdio) works with any agent that speaks MCP. **Settings → General → Browser tools for agents
(MCP)** is on by default: FS Terminal registers `fsterm mcp` with every agent CLI it finds
(Claude Code, Codex, Gemini) using each one's own `mcp add` command, and removes it again when you
turn the switch off. Other agents can add `fsterm mcp` themselves or use the CLI above. Its tools are `browser_open`, `browser_navigate`,
`browser_snapshot`, `browser_screenshot` (returned as an image), `browser_click`,
`browser_type`, `browser_scroll`, `browser_evaluate`, `browser_console`, `browser_close` and
`browser_list`.

Isolation:

- Browsers agents open use **their own cookie store**, separate from yours.
- **Your personal browser (where you're signed in to Claude) is off-limits to agents by
  default.** The key button in its toolbar shares it read-only (snapshot, screenshot, scroll)
  until you turn it off or close it. Agents can never type, click, navigate or run JavaScript in
  it.
- Review visible content before sharing a tab. Snapshots and screenshots can include
  sensitive information on the page. JavaScript evaluation is limited to agent tabs.

### Agents working together

Enable **Settings → General → Agents can talk to each other** to let agents in the same project
exchange messages using FS Terminal’s MCP server. This is off by default. An agent can list
only its project’s terminals.

The sender’s project determines which terminals it can reach, even when another project
is on screen. This applies to both MCP and the CLI. Pending replies are withheld if either
terminal is outside the original project when the reply is ready.

With MCP enabled, the project menu launches and resumes Codex with its own server
(`--no-daemon`) so the MCP client receives the identity of that terminal. This requires a
Codex CLI that supports `--no-daemon`. From an existing shell, use `fsterm codex` or
`fsterm codex resume`. Sessions already running on a shared server need to be reopened.

Use `terminal_read` to supervise work and `terminal_wait` for the result. If the connection
fails or the other agent asks for permission, the MCP instructions tell the agent to stop
and notify you. FS Terminal cannot disable desktop tools supplied by another application.

Rename a terminal **Database review** and ask another agent in the same project to
“Ask Database review to check the migration and return its findings.” Use the sidebar name
directly in the `pane` field. Names ignore case and accents. A duplicate name requires the
terminal ID from the project list.

| MCP tool | What it does |
|---|---|
| `terminal_ask` | Sends a request to another agent (by terminal name, ID or agent name) and returns its answer, in one call |
| `terminals_list` | Terminals in the current project, optionally filtered by `name` |
| `terminal_send` + `terminal_wait` | The same in two steps, to hand work to several agents in parallel |
| `terminal_read` | What another terminal shows, to check what it did |

The message goes in as one prompt, even with several lines, and the answer is that agent's real
reply: from Claude Code's hooks, or from Codex's own session file, without depending on its
hooks. A message is never typed while that agent is working, or while it waits for you (a
question, a permission or a folder-trust prompt): the asking agent is told to wait or to ask
you. Listing works with the switch off. Reading or messaging another terminal requires it.

### Updates

Release builds check for updates with [Sparkle](https://sparkle-project.org): an EdDSA-signed
[`appcast.xml`](appcast.xml) on `main`, checked once a day on Sparkle's schedule, or from
**FS Terminal → Check for Updates…**. A build without `SPARKLE_PUBLIC_KEY` never starts the
updater. Releases are made with `release/fsterm-release.sh VERSION BUILD --publish`, then
`appcast.xml` is committed and pushed.
Every release is listed in [CHANGELOG.md](CHANGELOG.md); **Help → What's New** opens it.

## Performance

These historical measurements used an M3 Pro running macOS 27.0.1. Memory use varies by build.

| Headless terminals | lmux | FS Terminal |
|---|---:|---:|
| 1 | 171 MB | 172 MB |
| 8 | 183 MB | 185 MB |

Median of three launches per configuration, measured with the macOS footprint tool
after five seconds. Both builds used a 1000 × 650 window, one idle shell per terminal,
and no browser. These numbers cover the main process, excluding shells, model CLIs
and optional setup tools. Memory varies with the display, window size and active processes.

## Build

```sh
scripts/bootstrap.sh          # libghostty (Zig + Xcode's Metal toolchain)
App/scripts/bundle.sh         # -> App/build/FS Terminal.app
```

For a release with updates, set `SPARKLE_PUBLIC_KEY` (from Sparkle's `generate_keys`) and
optionally `SPARKLE_FEED_URL`, `FSTERM_VERSION` and `FSTERM_BUILD`, or use
`release/fsterm-release.sh`. `FSTERM_KOREAN_FONT=1` bundles D2Coding (8 MB) for Hangul;
without it Hangul uses the system's font.

## Known limitations (0.1 beta)

- Signing in to claude.ai with Google may be refused inside embedded web views (Google's policy).
  Use email or Apple sign-in, or open the page in your default browser.
- Private artifacts, Teams accounts and live updates depend on your claude.ai session in the
  browser and still need checking with a real account.
- The internal module names, environment variables (`LMUX_*`) and the bundled `lmux` CLI keep
  lmux's names to make merging upstream easier. `fsterm` is the same binary.

## Credits

FS Terminal is a fork of **[lmux](https://github.com/sooftware/lmux)** by
**[Soohwan Kim](https://github.com/sooftware)**. Its Swift and [libghostty](https://github.com/ghostty-org/ghostty)
foundation, session hooks, history and restore support made this project possible.
The [original README](README.lmux.md) and copyright notice are preserved.

## License

MIT, same as lmux. Copyright © 2026 Soohwan Kim, and FS Terminal contributors for the changes.
See [LICENSE](LICENSE) and [App/THIRD_PARTY_NOTICES.md](App/THIRD_PARTY_NOTICES.md) (Ghostty,
D2Coding, Sparkle and Lobe Icons).
