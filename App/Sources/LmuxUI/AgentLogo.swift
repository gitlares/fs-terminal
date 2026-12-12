import SwiftUI

/// Bundled SVGs, decoded once per agent. Template marks follow the current theme.
struct AgentLogo: View {
    static let size: CGFloat = 15
    let cli: String
    private static let assets = [
        "claude": "claude-color", "codex": "codex-color", "agy": "antigravity-color",
        "gemini": "gemini-color", "copilot": "githubcopilot", "cursor-agent": "cursor",
        "opencode": "opencode", "qwen": "qwen-color", "kimi": "kimi", "mcode": "minimax-color"
    ]
    private static let images = assets.compactMapValues { name -> NSImage? in
        guard let url = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "AgentLogos"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = !name.hasSuffix("-color")
        return image
    }

    var body: some View {
        Group {
            if let image = Self.images[cli] {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: cli == "shell" ? "terminal" : "cpu")
            }
        }
        .frame(width: Self.size, height: Self.size)
        .accessibilityLabel(AgentCLI.named(cli)?.name ?? (cli == "shell" ? "Terminal" : cli))
    }
}
