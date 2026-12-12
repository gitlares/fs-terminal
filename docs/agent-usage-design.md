# Account limits in Project Configuration

**Design proposal.** The beta.14 Agents list shows installation and sync state. Account quotas are planned.

Expand **Agents** in the existing project window. Each CLI row should show its account alias, remaining allowance, next reset and time of last successful read. Expand the row to see all windows the provider actually reports. Keep the three editing sections intact.

## What belongs where

- The project selects which agent sessions to display. Keep credentials, account IDs, allowances and caches out of the project folder and its backups.
- The provider account owns the quota. When two folders use the same account, label it **Shared account** and use the same snapshot. Separate different accounts and any model-specific limits the provider exposes. Never assume two profiles with the same display name are identical.
- A session owns its context usage. Show token counts and context separately from subscription limits. Neither token counts nor local costs establish how much quota remains.

## Adding a CLI

Record one row below for each CLI. Add a small Swift reader behind one interface that takes the CLI version and a reference to its active profile. Return any reported windows with scope, unit, used or remaining value, optional reset time and observation time. Preserve count-based allowances. Only calculate a percentage if the provider supplies a percentage or the total and current count.

Prefer existing native events. Otherwise refresh on opening Agents or explicit refresh, coalescing requests per verified account. Keep a short in-memory cache. Expire it on account change and mark old data stale on failure. Use a bounded, cancellable subprocess only when needed. Never send a model prompt, open a login flow, collect tokens or run a resident sidecar for a quota read.

| CLI | Candidate source or next verification | Status |
| --- | --- | --- |
| Codex | [Account RPC](https://github.com/zzunkie/yardlet/blob/main/Sources/NativeHarnessClient/Adapters/Codex/CodexProtocol.swift) and rate-limit events. Validate separate limit buckets and reset times. | Reference reviewed |
| Claude Code | [Structured usage control request](https://github.com/zzunkie/yardlet/blob/main/Sources/NativeHarnessClient/Account/ClaudeUsageProbe.swift) and rate-limit events. Check supported versions and offline behavior. | Reference reviewed |
| Antigravity | [Version-specific JSON usage command](https://github.com/zzunkie/yardlet/blob/main/Sources/NativeHarnessClient/Account/AntigravityUsage.swift). Verify that querying usage consumes no model turn. | Reference reviewed |
| Gemini CLI | Check for structured per-model quotas and reset times. | Pending |
| OpenCode | Identify the connected provider and account before considering provider-specific allowances. | Pending |
| MiniMax Code | Verify whether the installed profile exposes a read-only allowance query. | Pending |
| Copilot CLI | Distinguish included requests from any extra paid usage. | Pending |
| Cursor Agent | Distinguish authentication status from plan allowance. | Pending |
| Qwen Code | Check subscription and API-key modes separately. | Pending |
| Kimi Code | Check for account-scoped usage independent of the project context counter. | Pending |

## Release criteria for each reader

Record the tested CLI versions, authentication modes and a redacted fixture. Cover multiple windows, shared accounts, account switches, exhausted quotas, missing fields, offline and unsupported versions, timeouts and stale data. Verify that closing the panel leaves no child process and that a cached read requires no launch. Show **Unavailable** when a provider does not expose limits. Never substitute zero or a made-up reset time.
