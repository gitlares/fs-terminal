<p align="center">
  <img src="assets/fs-terminal-icon-1024.png" alt="FS Terminal" width="128">
</p>

<h1 align="center">FS Terminal</h1>

<p align="center">
  A fast, simple, native macOS terminal for agent CLIs, organized by project,<br>
  with shared browser tabs, Markdown editing and a keyboard shortcut to any terminal.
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

---

## Thank you, lmux

FS Terminal is a fork of **[lmux](https://github.com/sooftware/lmux)** by **[Soohwan Kim (@sooftware)](https://github.com/sooftware)**.
Everything that makes this terminal fast and light is his work: plain Swift on
[libghostty](https://github.com/ghostty-org/ghostty), agent awareness through hooks that only
listen, session History, rewind, restore after relaunch, and a relentless focus on memory and
idle CPU. FS Terminal builds on this foundation while keeping the same focus on low resource use.

If you want the original, go use lmux. It is excellent. Its README is kept here as
[README.lmux.md](README.lmux.md), and the MIT license and copyright notice are unchanged in
[LICENSE](LICENSE).

## What FS Terminal adds

### Projects

A project is a local folder you pick (**Workspace → New Project…**, `⇧⌘N`, or the folder button
in the title bar). No Git or provider is required. It groups workspaces in the sidebar:

```
Nuboo
├── Codex - Backend
├── Claude - Frontend
├── MiniMax - Audit
├── Terminal
└── Browser
Marketing
├── Claude
└── Browser
```

- Every terminal and agent created in a project starts in its folder. `⌘N` on a project's row
  stays in that project.
- A project's `+` menu offers New Terminal, every agent CLI you have installed (Claude Code, Codex,
  Antigravity, Gemini, GitHub Copilot, Cursor Agent, OpenCode, Qwen Code, Kimi Code, MiniMax Code),
  **Run Command…** (any CLI) and New Browser. **Install Agent** lists the missing ones: FS Terminal
  shows the vendor's official install command, and after you confirm runs it in a new terminal in
  the project's folder, then starts the agent (sign-in happens there, with the agent). Nothing is
  bundled or downloaded by the app itself. Agents are plain processes in a normal pane, so agent
  states, notifications and History work for all of them. To add your own commands to the menu:
  `defaults write dev.fsterminal.app agents -array "npm run dev" aider`
- Rename, reorder (Move Up / Down), collapse and remove projects from the header's context menu.
  Drag workspaces within a project, or right-click a row → **Move to …**.
- **Agents come back when you reopen the app.** Claude Code and Codex resume their session (from
  their hooks). Any other agent or command you opened a terminal for (Gemini, MiniMax, a dev
  server) starts again in its folder.
- **Removing a project never touches its files.** You choose whether its workspaces close or stay
  ungrouped.
- Only the metadata is saved (name, path, expanded) in `layout.json`. No conversations are
  stored, and there is no sync with ChatGPT or Claude Projects.

### Switch terminals with ⌘P

Press **⌘P** and **Return** to go back to the previous terminal. Type a project, CLI,
session title or list number to jump directly to a match. Use ↑ and ↓ to move through
the results and Esc to cancel. The switcher includes split panes and background tabs.
It reveals a collapsed project and puts the keyboard in the chosen terminal.

The sidebar and mosaic show the CLI logo next to its name. A shell uses a terminal symbol.

### Mosaic view

A project's terminals on screen together, as tiles that arrange themselves: 2 side by side,
2×2, 3×2 and so on. No splitting by hand.

- **One tile per CLI.** A second Codex joins the Codex tile as a tab ("Codex · 2"); shells share
  a Terminal tile. Each tile's header shows the agent's state (Working, Needs you, Done).
- **Click a tile to work in it.** Its expand button, or `⇧⌘↩`, shows that terminal alone; the
  same keys bring the mosaic back. The titlebar's Mosaic / Single buttons do the same, and the
  choice is remembered.
- **New terminals come from the project's + menu** (an agent, or a shell) and land in their tile.
- A browser opened with the globe sits right of the whole mosaic.

### Project tabs and Markdown

The right panel belongs to the project. Switch between Claude, Codex and other terminals
to keep the same selected tab, page and draft. Ungrouped workspaces have separate panels.
The plus opens a personal page. The CPU button opens an agent-controlled page.
Ask the next agent to use `browser_list` and reuse the tab ID with `browser_snapshot`
and `browser_click`. Opening another page creates a new tab. Agent tabs use the shared
agent cookie store. Project filtering routes requests from recognized panes, and does
not isolate processes running as the same macOS user.

Use **Browser → Open Markdown…**, the document button, or a local Markdown link in the terminal.
Switch between preview and plain text with the pencil and eye. Save with the toolbar or ⌘S
in the editor. The native preview handles headings, bullets, fenced code and inline formatting.
UTF-8 .md and .markdown files up to 2 MiB are supported. The key button grants agents
read access to the current draft or permission to replace it with `browser_type`.
Draft changes stay in memory until saved. Sharing permissions reset on relaunch.
Files outside the project and terminal folders need to be reopened manually.

### Built-in browser (WKWebView)

macOS's own WebKit. No Chromium, no Electron.

- `⇧⌘B`, or the globe at the right of the titlebar, docks a browser beside the project's terminals, sharing
  the same draggable divider as splits. The expand button makes it fill the workspace. `⌘L` jumps
  to the address bar. A new browser starts blank with the address bar ready (nothing loads until
  you type).
- **Links open here by default.** ⌘-click a web link in a terminal and it opens in the side
  browser; ⌥⌘-click opens your default browser. Settings → General → "Open links in the side
  browser" flips the default.
- Back, forward, reload, address bar (`localhost:3000`, URLs or a search), open in your default
  browser, and a screenshot (copied to the clipboard and saved to Downloads).
- Cookies and logins persist. HTTPS, `localhost`, and local HTML files inside the project's
  folders all load. A file outside them asks first.
- **WebKit only starts when you open a browser.** A browser restored after relaunch is just a URL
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
- **The Artifacts button** (the grid in the titlebar) lists your Claude artifacts natively, with
  search. When you're signed in to claude.ai in the side browser, the list is your claude.ai
  gallery as that browser shows it: FS Terminal opens the gallery with the same session in a
  hidden web view, reads the artifact links (address and title) and closes it, at most every 10
  minutes or with ↻. Artifacts you opened here are listed too; signed out, it offers claude.ai's
  sign-in. FS Terminal never reads Claude's cookies or tokens and calls no claude.ai API.
- **An artifact opens alone:** in the side browser the artifact fills the panel, without
  claude.ai's bars, still signed in as you (Settings → My Claude artifacts turns both off).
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
- Cookies, tokens and passwords are never exposed. Agent page scripts run in an isolated
  JavaScript world, and evaluate only runs in agent browsers.

### Agents working together

With **Settings → Agents can talk to each other** on (off by default), an agent can hand work to
an agent in another terminal and get its answer back, through the same MCP server as the browser
tools:

| MCP tool | What it does |
|---|---|
| `terminal_ask` | Sends a request to another agent (by id or by name: `codex`, `claude`) and returns its answer, in one call |
| `terminals_list` | Terminals with their project, agent, state and folder |
| `terminal_send` + `terminal_wait` | The same in two steps, to hand work to several agents in parallel |
| `terminal_read` | What another terminal shows, to check what it did |

The message goes in as one prompt, even with several lines, and the answer is that agent's real
reply: from Claude Code's hooks, or from Codex's own session file, without depending on its
hooks. A message is never typed while that agent is working, or while it waits for you (a
question, a permission or a folder-trust prompt): the asking agent is told to wait or to ask
you. Listing works either way; the rest needs the switch.

### Updates

Release builds check for updates with [Sparkle](https://sparkle-project.org): an EdDSA-signed
[`appcast.xml`](appcast.xml) on `main`, checked once a day on Sparkle's schedule, or from
**FS Terminal → Check for Updates…**. A build without `SPARKLE_PUBLIC_KEY` never starts the
updater. Releases are made with `release/fsterm-release.sh VERSION BUILD --publish`, then
`appcast.xml` is committed and pushed.
Every release is listed in [CHANGELOG.md](CHANGELOG.md); **Help → What's New** opens it.

## Performance

Measured headless on the same Mac with `scripts/fsterm-bench.sh` (one pane per workspace,
isolated shells; RSS includes WebKit's processes). The two apps were measured at different
moments, so treat this as indicative:

| | lmux (original) | FS Terminal |
|---|---|---|
| App size on disk | 25.2 MB | **20 MB** (no bundled Korean font, `-Osize`, Sparkle trimmed to 2.2 MB) |
| 1 workspace: RAM / idle CPU / startup | 98 MB / 0.5 % / 1.2 s (cold) | 61 MB / 0.4 % / 1.0 s |
| 10 workspaces | 83 MB / 0.55 % / 0.47 s | 95 MB / 0.45 % / 0.59 s (10 in a project) |
| 20 workspaces | 104 MB / 0.6 % / 0.61 s | 111 MB / 0.6 % / 0.67 s (20 in a project) |
| Browser open on localhost | — | 128 MB total (+~65 MB WebKit), 0.4 % idle CPU |
| 10 s after closing it | — | 86 MB (WebContent and Networking processes gone) |
| Hidden 5 min (hibernated) | — | its WebKit processes gone, URL kept |

Without a browser open, FS Terminal stays at lmux's numbers: projects are a few strings per
workspace.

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
- 0.1 beta is signed with a Developer ID but not notarized yet: the first time, open it from
  System Settings → Privacy & Security → Open Anyway. Updates after that install normally.
- The internal module names, environment variables (`LMUX_*`) and the bundled `lmux` CLI keep
  lmux's names to make merging upstream easier. `fsterm` is the same binary.

## License

MIT, same as lmux. Copyright © 2026 Soohwan Kim, and FS Terminal contributors for the changes.
See [LICENSE](LICENSE) and [App/THIRD_PARTY_NOTICES.md](App/THIRD_PARTY_NOTICES.md) (Ghostty,
D2Coding, Sparkle and Lobe Icons).
