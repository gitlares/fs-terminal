import AppKit

/// A local UTF-8 draft. Neither source nor rendered text goes into layout.json or WebKit.
@MainActor @Observable
final class MarkdownDocument {
    let url: URL
    private var original: Data
    private(set) var source: String
    var dirty = false

    init(_ url: URL) throws {
        let data = try Self.read(url)
        guard let text = String(data: data, encoding: .utf8), !text.utf8.contains(0) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        self.url = url
        original = data
        source = text
    }

    private static func read(_ url: URL) throws -> Data {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let limit = 2 * 1024 * 1024
        let data = try file.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        return data
    }

    func update(_ text: String) {
        source = text
        dirty = true
    }

    func write() throws {
        guard dirty else { return }
        guard url.resolvingSymlinksInPath() == url, try Self.read(url) == original else {
            throw NSError(domain: "FS Terminal", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "The file changed on disk. Copy your edits before reopening it."
            ])
        }
        let data = Data(source.utf8)
        guard data.count <= 2 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        try data.write(to: url, options: .atomic)
        original = data
        dirty = false
    }

    @discardableResult func save() -> Bool {
        do { try write(); return true }
        catch { NSAlert(error: error).runModal(); return false }
    }

    func mayClose() -> Bool {
        guard dirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to \(url.lastPathComponent)?"
        alert.informativeText = url.path
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
}

final class MarkdownView: FlippedView, NSTextViewDelegate {
    let doc: MarkdownDocument
    private let scroll = NSTextView.scrollableTextView()
    private var text: NSTextView { scroll.documentView as! NSTextView }
    private var editing = false
    // Only immutable attributed strings with immutable attributes leave the render task.
    private struct Preview: @unchecked Sendable { let text: NSAttributedString }
    private var render: Task<Preview, Never>?
    deinit { render?.cancel() }

    init(_ document: MarkdownDocument) {
        doc = document
        super.init(frame: .zero)
        addSubview(scroll)
        text.delegate = self
        text.isRichText = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.textContainerInset = NSSize(width: 16, height: 14)
        show(edit: false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); scroll.frame = bounds }

    func textDidChange(_ notification: Notification) {
        if editing { doc.update(text.string) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "s", window?.firstResponder === text {
            doc.save()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    func show(edit: Bool) {
        render?.cancel()
        editing = edit
        text.isEditable = edit
        text.allowsUndo = edit
        text.undoManager?.removeAllActions(withTarget: text)
        text.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        text.textColor = .textColor
        text.string = doc.source
        if edit { window?.makeFirstResponder(text); return }
        let source = doc.source
        let task = Task.detached(priority: .userInitiated) {
            Preview(text: Self.preview(source))
        }
        render = task
        Task { [weak self] in
            let result = await task.value
            guard !task.isCancelled, let self else { return }
            self.text.textStorage?.setAttributedString(result.text)
        }
    }

    /// Foundation parses Markdown as text. No HTML execution or remote image loading.
    nonisolated static func preview(_ source: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 4
        let normal = style.copy() as! NSParagraphStyle
        style.paragraphSpacing = 9
        let title = style.copy() as! NSParagraphStyle
        var code = false
        for line in source.components(separatedBy: "\n") {
            if Task.isCancelled { break }
            var value = line
            if value.hasPrefix("```") { code.toggle(); continue }
            let level = value.prefix(while: { $0 == "#" }).count
            let heading = !code && (1...6).contains(level) && value.dropFirst(level).first == " "
            if heading { value.removeFirst(level + 1) }
            if !code && (value.hasPrefix("- ") || value.hasPrefix("* ")) { value = "• " + value.dropFirst(2) }
            let size: CGFloat = heading ? max(16, 28 - CGFloat(level) * 3) : 14
            let font: NSFont = code ? .monospacedSystemFont(ofSize: 13, weight: .regular)
                : .systemFont(ofSize: size, weight: heading ? .bold : .regular)
            let style = heading ? title : normal
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.textColor, .paragraphStyle: style]
            if !code, value.contains(where: { "*_~[`".contains($0) }), let parsed = try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                for run in parsed.runs {
                    var a = attrs
                    let intent = run.inlinePresentationIntent ?? []
                    if intent.contains(.stronglyEmphasized) { a[.font] = NSFont.boldSystemFont(ofSize: size) }
                    if intent.contains(.emphasized) { a[.font] = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(.italic), size: size) ?? font }
                    if intent.contains(.code) { a[.font] = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular) }
                    if let url = run.link, ["http", "https"].contains(url.scheme) { a[.link] = url }
                    out.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: a))
                }
            } else { out.append(NSAttributedString(string: value, attributes: attrs)) }
            out.append(NSAttributedString(string: "\n", attributes: attrs))
        }
        return NSAttributedString(attributedString: out)
    }
}
