- **See which agents are really restricted.** Project Configuration marks each selected agent **Restriction enforced**, **Pending sync** or **Instruction only**. Antigravity CLI and GitHub Copilot cannot enforce project permissions, so they show as instruction only. Banners warn about unsynced changes and offer **Preview & Sync…**.
- **Let an agent write your rules, with your approval.** **Draft with Agent** sends the task to an agent already open in the project. Agents request a sync with the new `project_rules_sync` tool; you review the exact changes and nothing is written until you approve. You can also tell the other open agents to re-read the rules.
- **Project menu with icons.** The **+** menu shows each agent's logo and is shorter: New Terminal, New Browser, your agents and Run Command. Usage, Configuration and an **Organize** submenu live in the right-click menu.
- Markdown rules now say plainly that they only ask the model and block nothing.
- `lmux list` and `fsterm new-terminal` always say "terminal" in their output.

Signed with Developer ID. This beta is not notarized.
