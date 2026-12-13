### Idle agents in collapsed projects

- Codex and MCode can now sleep at an untouched launch screen, even before their first turn. For a resumed Codex chat, FS Terminal checks that the agent has the matching session file open.
- Recognized idle MCP helpers can sleep with the agent. Activity or a change in helpers restarts the idle timer.
- FS Terminal checks the full active screen for background work and approval prompts. Input from another terminal also protects the session while the agent starts its turn.

The default delay is two minutes. Expand the project to reopen its terminals. You can change the delay in **Settings → General**.

[Read the guide](https://github.com/gitlares/fs-terminal#memory-use-in-collapsed-projects)

Signed with Developer ID. This beta is not notarized.
