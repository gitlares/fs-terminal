### Fixes for ⌘↩, ssh and linked skills

- **⌘↩ no longer leaves full screen.** Ghostty binds it to full screen; it now goes to the terminal, so agent CLIs can use it. **View → Enter Full Screen** (⌃⌘F) is unchanged.
- **ssh to a server without Ghostty's terminfo works.** `htop`, `nano` and other ncurses tools no longer stop with "cannot initialize terminal type". The connection falls back to `xterm-256color`; nothing is installed on the server.
- **Project Configuration opens projects with symlinked skills.** A link inside a skills folder is left alone and listed as "Linked, not managed" instead of blocking the preview. FS Terminal never writes through a link.
- **Mosaic:** drag a terminal onto the left or right half of another tile to insert beside it.

Signed with Developer ID. This beta is not notarized.
