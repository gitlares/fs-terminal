### Lower memory use for collapsed projects

- At startup, collapsed projects load their layout without starting terminals. Expand the project or press **⌘P** to reopen a terminal.
- After two quiet minutes, idle shells and completed Claude Code or Codex chats with a usable session record can sleep. A dot on the project header means terminals are still live. A lightning bolt marks reported work or a request for input.
- Running commands, background jobs, unsent input and pending replies keep their terminals awake. If FS Terminal cannot verify a safe restart, it leaves the process running.

Shells reopen in their folder with a fresh environment. In-memory variables and functions are lost. Saved output follows the scrollback setting. Choose **Settings → General → Sleep idle terminals in collapsed projects** to change the delay or select **Never**.

[Read the guide](https://github.com/gitlares/fs-terminal#memory-use-in-collapsed-projects)

Signed with Developer ID. This beta is not notarized.
