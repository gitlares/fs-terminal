import SwiftUI

/// Bundled SVGs, decoded once per agent. Template marks follow the current theme.
struct AgentLogo: View {
    static let size: CGFloat = 15
    let cli: String
    /// A larger mark where the row is not a text line (a gauge); nil: the standard size.
    var points: CGFloat? = nil
    private static let assets = [
        "claude": "claude-color", "codex": "codex-color", "agy": "antigravity-color",
        "gemini": "gemini-color", "copilot": "githubcopilot", "cursor-agent": "cursor",
        "opencode": "opencode", "qwen": "qwen-color", "kimi": "kimi", "mcode": "minimax-color"
    ]
    private static var images: [String: NSImage] = [:]

    private static func image(for cli: String) -> NSImage? {
        if let cached = images[cli] { return cached }
        guard let name = assets[cli],
              let url = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "AgentLogos"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = !name.hasSuffix("-color")
        images[cli] = image
        return image
    }

    /// A copy sized for menu rows, where SwiftUI ignores `.resizable()` on images.
    static func menuImage(for cli: String) -> NSImage? {
        guard let copy = image(for: cli)?.copy() as? NSImage else { return nil }
        copy.size = NSSize(width: size + 1, height: size + 1)
        return copy
    }

    var body: some View {
        Group {
            if let image = Self.image(for: cli) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: cli == "shell" ? "terminal" : "cpu")
            }
        }
        .frame(width: points ?? Self.size, height: points ?? Self.size)
        .accessibilityLabel(AgentCLI.named(cli)?.name ?? (cli == "shell" ? "Terminal" : cli))
    }
}
