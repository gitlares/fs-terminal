<p align="center">
  <img src="assets/fs-terminal-icon-1024.png" alt="FS Terminal" width="128">
</p>

<h1 align="center">FS Terminal</h1>

<p align="center">
  A fast, simple, native macOS terminal for agent CLIs, organized by project,<br>
  with a built-in WebKit browser your agents can drive.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-2E3440?logo=apple&logoColor=white" alt="macOS 14+">
  <img src="https://img.shields.io/badge/built%20on-libghostty-5E81AC" alt="built on libghostty">
  <img src="https://img.shields.io/badge/fork%20of-lmux-88C0D0" alt="fork of lmux">
  <img src="https://img.shields.io/badge/license-MIT-A3BE8C" alt="MIT">
</p>

---

## Thank you, lmux

FS Terminal is a fork of **[lmux](https://github.com/sooftware/lmux)** by **[Soohwan Kim (@sooftware)](https://github.com/sooftware)**.
Everything that makes this terminal fast and light is his work: plain Swift on
[libghostty](https://github.com/ghostty-org/ghostty), agent awareness through hooks that only
listen, session History, rewind, restore after relaunch, and a relentless focus on memory and
idle CPU. FS Terminal adds two features on top and tries hard not to undo any of that.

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
- A project's `+` menu offers New Terminal, Claude Code, Codex, Gemini, **Run Command…** (any
  CLI) and New Browser. Agents are plain processes in a normal pane, so lmux's agent states,
  notifications, History and resume work for all of them. To change the list:
  `defaults write dev.fsterminal.app agents -array claude codex gemini minimax`
- Rename, reorder (Move Up / Down), collapse and remove projects from the header's context menu.
  Drag workspaces within a project, or right-click a row → **Move to …**.
- **Removing a project never touches its files.** You choose whether its workspaces close or stay
  ungrouped.
- Only the metadata is saved (name, path, expanded) in `layout.json`. No conversations are
  stored, and there is no sync with ChatGPT or Claude Projects.

### Built-in browser (WKWebView)

macOS's own WebKit. No Chromium, no Electron.

- `⇧⌘B` docks a browser beside the workspace's panes, sharing the same draggable divider as
  splits. The expand button makes it fill the workspace. `⌘L` jumps to the address bar.
- Back, forward, reload, address bar (`localhost:3000`, URLs or a search), open in your default
  browser, and a screenshot (copied to the clipboard and saved to Downloads).
- Cookies and logins persist. HTTPS, `localhost`, and local HTML files inside the project's
  folders all load. A file outside them asks first.
- **WebKit only starts when you open a browser.** A browser restored after relaunch is just a URL
  until you look at it, and closing one releases its WebKit processes.

### Claude Artifacts

Official artifacts open as the real thing, from claude.ai. There is no clone and nothing is
re-rendered locally.

- ⌘-click an artifact link (`https://claude.ai/code/artifact/…`) in any terminal and it opens in
  the workspace's browser. ⌥⌘-click opens *any* web link there; a plain ⌘-click on other links
  still goes to your default browser.
- **Browser → Claude Artifacts** opens `https://claude.ai/artifacts`, and **Claude Code
  Artifacts** opens `https://claude.ai/code/artifacts`.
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

### Updates

Release builds check for updates with [Sparkle](https://sparkle-project.org) (EdDSA-signed
appcast, at most once a day, on Sparkle's own schedule). A build without `SPARKLE_PUBLIC_KEY`
never starts the updater.

## Performance

Measured headless on the same Mac with `scripts/fsterm-bench.sh` (one pane per workspace,
isolated shells; RSS includes WebKit's processes). The two apps were measured at different
moments, so treat this as indicative:

| | lmux (original) | FS Terminal |
|---|---|---|
| App size on disk | 25.2 MB | 29.2 MB (Sparkle 2.8 MB, icon ~1 MB, code +0.24 MB) |
| 1 workspace: RAM / idle CPU / startup | 98 MB / 0.5 % / 1.2 s (cold) | 61 MB / 0.4 % / 1.0 s |
| 10 workspaces | 83 MB / 0.55 % / 0.47 s | 95 MB / 0.45 % / 0.59 s (10 in a project) |
| 20 workspaces | 104 MB / 0.6 % / 0.61 s | 111 MB / 0.6 % / 0.67 s (20 in a project) |
| Browser open on localhost | — | 128 MB total (+~65 MB WebKit), 0.4 % idle CPU |
| 10 s after closing it | — | 86 MB |

Without a browser open, FS Terminal stays at lmux's numbers: projects are a few strings per
workspace.

## Build

```sh
scripts/bootstrap.sh          # libghostty (Zig + Xcode's Metal toolchain)
App/scripts/bundle.sh         # -> App/build/FS Terminal.app
```

For a release with updates, set `SPARKLE_PUBLIC_KEY` (from Sparkle's `generate_keys`) and
optionally `SPARKLE_FEED_URL`, `FSTERM_VERSION` and `FSTERM_BUILD`.

## Known limitations (0.1)

- Signing in to claude.ai with Google may be refused inside embedded web views (Google's policy).
  Use email or Apple sign-in, or open the page in your default browser.
- Private artifacts, Teams accounts and live updates depend on your claude.ai session in the
  browser and still need checking with a real account.
- One browser per workspace. A second one means another workspace (an agent's `browser_open`
  creates one in the background).
- The internal module names, environment variables (`LMUX_*`) and the bundled `lmux` CLI keep
  lmux's names to make merging upstream easier. `fsterm` is the same binary.

## License

MIT, same as lmux. Copyright © 2026 Soohwan Kim, and FS Terminal contributors for the changes.
See [LICENSE](LICENSE) and [App/THIRD_PARTY_NOTICES.md](App/THIRD_PARTY_NOTICES.md) (Ghostty,
D2Coding, Sparkle).
