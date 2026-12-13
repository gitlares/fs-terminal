# Project Configuration

Right-click the project header and choose **Project Configuration…**. A local folder works without Git. Open **Agents** to see installed CLIs, native files, local additions and changes since the last sync. The file count expands to show paths and known MCP server names. Installation reflects the app's executable search path.

1. Use **Set Up Rulesync** once. It needs Node.js 22.22+ and npm. Choose the agents for this folder.
2. Use **Import Native…** for an existing project. Review duplicates and unsupported features. Resolve conflicting root instructions before applying.
3. Select an item and choose its recipients. **All agents** follows the project's enabled agents. **Off** keeps the source for later use.
4. Choose **Preview & Enable…** or **Preview & Sync…**. Check the file list, proposed content and warnings. Confirm to write. Restart running agent sessions after changes. Use **Restore…** to preview undoing the latest sync.

## Which agents are actually restricted

Each selected agent in **Agents** carries a mark:

- **Restriction enforced** (green): the project's Permissions are generated as that agent's native policy and synced.
- **Restriction pending sync** (orange): Permissions exist for the agent but the native files do not match yet.
- **Instruction only** (red): nothing blocks this agent. It either cannot enforce project permissions (Antigravity, GitHub Copilot) or no Permissions item is assigned to it. Rules only ask it.

A banner above the list repeats this. When the source or a native file changed, an orange banner explains that agents still use the last generated files and offers **Preview & Sync…**. When an agent is instruction-only and the project has no Permissions item, the red banner offers **Add Permissions**. Starting an agent through the app in a managed project with unsynced changes asks you to review first.

## Rules & Guardrails

Markdown gives the model instructions. It cannot enforce restrictions. Permissions and event hooks use the agent's own implementation, trust and approval flow. Inspect generated policies before relying on them. A successful conversion only confirms file generation. Never approve commands from an untrusted project without reviewing them.

FS Terminal's existing Claude and Codex session hooks report session state and permission requests. Their status appears under **Agents**. Manage them under **FS Terminal → Agent Hooks**. This feature leaves global settings alone and excludes handlers marked `# lmux-managed` from native imports. It never installs hooks automatically.

### Activity hooks

Expand **Agents** and select **Activity hooks** beside a project CLI. Preview the generated files and sync. Restart the CLI and approve native hooks if prompted. Uncheck and sync to remove managed handlers. The switch records the project selection. It cannot verify runtime trust. No extra startup step or background process is required.

- [Gemini](https://geminicli.com/docs/hooks/reference/) reports turns and tool permissions through Notification. Copilot and Qwen use permission events. [OpenCode](https://opencode.ai/docs/plugins/) uses Rulesync's generated plugin. Delivery depends on the CLI version and whether the process inherits the pane environment.
- Cursor can report turns. Antigravity reports work at the first tool call. The tested project adapters expose no permission request for either.
- **MiniMax plugin…** and **Kimi hooks…** preview copyable templates for [MiniMax Code](https://github.com/MiniMax-AI/MiniMax-Code-Plugins/blob/main/docs/plugin-compatibility.md) and [Kimi Code](https://moonshotai.github.io/kimi-cli/en/customization/hooks.html). Their profile-level setup remains manual. The app never installs a plugin or edits a profile on your behalf.

The new handlers invoke the existing helper only inside an FS Terminal environment. The helper drains tool input and reports a status and CLI name through the authenticated pane socket. It does not forward prompts, approve tools or turn a terminal into a Claude session. Session history and automatic resume still require their own CLI integrations.

## Let an agent write the rules

The source of truth is plain files under `.rulesync/`, so any agent can create or edit them. Under **Draft with Agent** choose an agent that is already open in the project (it keeps its context), start a new Claude Code, Codex or Gemini, or copy the instructions for any other agent. The prompt limits the agent to `.rulesync/` and tells it never to remove or relax an existing deny rule or hook. That is an instruction, not a technical barrier: the review before syncing is what protects you.

An agent syncs with your approval through the `project_rules_sync` tool of the `fsterm` MCP server. It opens the same review with the agent's summary and waits. Nothing is written until you approve. Approving can also tell the project's other idle agents to re-read the rules; agents that are busy are skipped. Closing the window or cancelling answers the agent with a rejection. The tool works only from an agent inside a managed project, and only for that project.

## Skills

Choose a [SKILL.md](https://agentskills.io/specification) file for the instructions alone or choose its folder to include scripts, references and assets. The folder name must match the skill name. The app uses native discovery. Harnesses can load names and descriptions up front and fetch the body as needed. FS Terminal never injects skill bodies into prompts.

For a saved skill, **All managed projects…** previews a batch across opted-in folders currently in FS Terminal. Enabling copies missing skills and keeps each existing same-name skill's content. Disabling clears its recipients. Each project has its own backup. A failure stops the batch and reports progress. User-wide skill directories are untouched.

## MCP

Use stdio with a command and arguments, or HTTP with an endpoint. Keep credentials in native login flows. Use environment references such as `${API_KEY}` only where the receiving CLI supports them. Literal environment and header values, URL credentials and common secret patterns are rejected. Check arguments, imported documents and assets manually for other secrets. FS Terminal preserves its existing MCP entry. Trust prompts remain under each CLI's control.

## Compatibility

Routing follows the CLI that reads the files. Two models in the same CLI share its settings. A shared path can remain visible to an unchecked agent. The preview flags overlapping paths. Removing a managed definition cannot disable a global or independently installed copy.

| Agent | Native output and limitations |
| --- | --- |
| Claude Code | CLAUDE.md, .claude/skills, settings.json and .mcp.json. Project MCP servers require approval. |
| Codex | AGENTS.md, .agents/skills, .codex/config.toml, hooks and prefix rules. Review prefix rules after import. TOML comments and formatting may change. |
| Gemini CLI | GEMINI.md, .gemini/skills, settings and policies via the legacy adapter. Also discovers .agents/skills. |
| Antigravity CLI | Shares AGENTS.md and .agents/skills. Global-only permissions skipped: **Instruction only**. |
| GitHub Copilot CLI | .github instructions, skills, MCP and hooks. No project permission file exists: **Instruction only**. |
| Cursor Agent | .cursor rules, skills, hooks, cli.json and MCP. |
| OpenCode | Shares AGENTS.md. Generates a hook plugin. Rulesync cannot import that plugin. |
| Qwen Code | QWEN.md, .qwen skills and settings. |
| Kimi Code | .kimi-code configuration. Global-only hooks skipped. |
| MiniMax Code | No matching Rulesync adapter. |

## Storage and cost

The project holds Rulesync sources under `.rulesync`. The small `fs-terminal.json` sidecar records agent selections and item routing. Use the app to sync these selections. Generated files are native and continue to work outside FS Terminal. Raw Rulesync invocations do not interpret the sidecar.

The adapter runs [Rulesync](https://github.com/dyoshikawa/rulesync) 47.0.0 and, for Gemini only, 8.32.0 from npm under the MIT license. A pinned lockfile with transitive overrides and disabled lifecycle scripts controls the private install. The audited tree contained 239 dependencies and npm reported zero known vulnerabilities at test time. Installation discards its temporary npm cache, source maps and TypeScript declarations. The private runtime files occupy about 93 MiB on the test Mac. The app does not embed Node or run a watcher.

Unmanaged folders skip synchronization. For managed launches, Swift checks file identities and change times off the main thread. A cache miss triggers SHA-256 verification. Changes prompt a review before launching a command through the app. Commands typed directly in a shell use the last generated files. Refresh the panel to inspect edits made elsewhere.

Imports and generation use temporary directories and isolated home paths. Preview checks the source revision again on apply. Original bytes and modes, including any pre-existing sensitive settings, stay in private app state under ProjectBackups. Protect backups accordingly. Earlier backup snapshots are retained locally. The UI offers the last operation. Symbolic links, special files and individual files over 16 MiB are rejected. A backup preserves the original even when an adapter cannot represent every setting.

## Regression checks

Run from the repository root on macOS after building the terminal. The optional CLI test needs locally installed Codex, Claude Code and Gemini. It uses temporary homes and loopback servers without model inference.

```sh
mkdir -p App/.build/config-tools
cp App/Resources/ProjectConfiguration/package*.json App/.build/config-tools/
(cd App/.build/config-tools && npm ci --ignore-scripts --no-bin-links && npm audit)
node App/scripts/project-configuration.test.cjs
node App/scripts/project-configuration-cli.test.cjs
node App/scripts/project-activity.test.cjs
bash App/scripts/check-project-configuration.sh
```

Set `FS_TEST_INSTALL=1` for a fresh private install. The native test exercises Nuboo and a second independent project, including batch activation, drift and launching a pane. The activity test exercises six Rulesync targets and sends sample events through the bundled helper. It requires a release build. The CLI test checks MCP discovery in all three clients and skill discovery in Codex and Gemini. It leaves Claude's native approval pending.
