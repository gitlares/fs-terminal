# Project Usage

Choose **View → Project Usage**, click the gauge in the top bar or right-click a project and select **Project Usage**. The side panel shares one tab across terminals in that project. Choose **Project** for this folder or **All** for every open agent, including ungrouped terminals. Each scope checks only the providers represented by open agent terminals. Multiple terminals share one check per provider. Refresh runs both local and account checks. The tab is excluded from saved layouts and browser automation.

## What is counted

- The combined total covers linked, open sessions in the selected scope. Each transcript path counts once. Refresh after opening or closing agents. This is neither a billing report nor a historical project total.
- The reader checks at most the last 2 MiB of each recognized local transcript, one file at a time. Claude Code totals include input, output, cache reads and cache writes, counting each message ID once. Codex provides cumulative totals and, when available, last context size. A **+** marks a partial count. Missing data appears as **Unavailable**.
- When Gemini or Kimi is open, the tab separately shows the newest saved session for that CLI at the project root. The CLI may be running a different session. The reader uses the default profile, skips nested working directories and never sums these readings into the live total. Large line-based files show a partial count. Oversized legacy Gemini JSON is skipped. When a quota check fails, a fallback button copies the native usage command to run in the relevant CLI.
- A Codex snapshot belongs to the account used by that session. The percentage is the remaining share of the reported window. An elapsed reset is flagged when the view renders. Refresh for newer events.
- Claude Code and Codex checks run the selected CLI under the macOS user’s default login. This may differ from a shell with its own profile, credentials or custom environment. The CLI may contact its provider. These allowances are shared across projects and are never added to token totals.
- The last project readings stay in memory only. The visible tab refreshes on opening, on scope changes, manually and two minutes after each completed pass. Closing the tab or navigating away cancels its task. A failure preserves the last valid quota and marks it as last known. No model prompt, new hooks, login flow, persistent service or saved account data. Claude and Codex checks use a temporary directory, a 10-second read deadline and a 2 MiB response budget. Switching away cancels the read. The provider manages authentication. Missing binaries, unsupported profiles, network errors or absent counters can all produce **Unavailable**.

## Where the numbers come from

Each reported window has its own percentage and time until reset. A provider may offer a short window, a per-model quota or an overall weekly or monthly limit. Missing windows and reset dates are never inferred. The provider owns the quota. FS Terminal has no CodexBar dependency. Its [Gemini](https://github.com/steipete/CodexBar/blob/main/docs/gemini.md), [Kimi](https://github.com/steipete/CodexBar/blob/main/docs/kimi.md) and [MiniMax](https://github.com/steipete/CodexBar/blob/main/docs/minimax.md) notes informed the Swift readers. These endpoints can change independently of the apps.

Opening the panel may contact the providers for open agents in the current scope. The project determines which providers to check. Account checks use the default profile, which can differ from per-terminal login overrides. Gemini and Kimi use the default CLI’s unexpired access token read-only. For a modern Kimi Code login the request also includes the CLI’s existing device ID. Run your CLI to renew an expired login. The panel skips MiniMax account checks because they require a separate Coding Plan key. FS Terminal never asks for a pasted secret, refreshes CLI credentials, imports cookies or stores a response in the project. Direct requests use fixed HTTPS hosts, reject redirects and cap each response at 512 KiB with an eight-second resource timeout. If the account or plan is unsupported, the panel shows Unavailable.

## Compatibility

| CLI | Source or next verification | Status |
| --- | --- | --- |
| Codex | Local token_count events and an explicit app-server account/rateLimits/read request. | Tested with 0.177.3 |
| Claude Code | Local assistant usage and an explicit get_usage stream control request. | Tested with 2.1.296 |
| Antigravity | [Version-specific JSON usage command](https://github.com/zzunkie/yardlet/blob/main/Sources/NativeHarnessClient/Account/AntigravityUsage.swift). Verify that querying usage consumes no model turn. | Reference reviewed |
| Gemini CLI | Registry and chat logs. Google Code Assist OAuth via loadCodeAssist and retrieveUserQuota. Lowest remaining fraction per model. | Local JSONL verified with 0.71.1. Quota fixtures only. API keys and Vertex AI unsupported. |
| OpenCode | Identify the connected provider and account before considering provider-specific allowances. | Pending |
| MiniMax Code | No account check in Project Usage. | Quota fixtures only. Account limits are not shown: the quota endpoint needs a Coding Plan API key, and FS Terminal does not ask for keys. No local session total. |
| Copilot CLI | Distinguish included requests from any extra paid usage. | Pending |
| Cursor Agent | Distinguish authentication status from plan allowance. | Pending |
| Qwen Code | Check subscription and API-key modes separately. | Pending |
| Kimi Code | [Wire log](https://moonshotai.github.io/kimi-cli/en/configuration/data-locations.html) and Kimi Code usage API. Five-hour, weekly and monthly pools or older counts. | 1.52.0 log and quota fixtures only. Default kimi.com endpoint. No International or browser login. |

## Adding a reader

Prefer native session events. For live checks, add a bounded adapter to UsageProbe and expose the actual profile scope. Never infer account limits from token counts.

Record the tested CLI versions, authentication modes and a redacted fixture. Cover multiple windows, shared accounts, account switches, exhausted quotas, missing fields, offline and unsupported versions, timeouts and stale data. Verify that closing the panel leaves no child process and that local reads require no CLI launch. Show **Unavailable** when a provider does not expose limits. Never substitute zero or a made-up reset time.
