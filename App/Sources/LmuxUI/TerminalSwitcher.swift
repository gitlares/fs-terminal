import AppKit
import SwiftUI

/// A terminal pane ID or project path identifies each row, even for duplicate names.
struct SwitcherChoice: Identifiable {
    let id: String
    let number: Int
    let cli: String?
    let title: String
    let detail: String

    static func matches(_ choices: [Self], query: String) -> [Self] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return choices }
        if choices.first?.cli != nil, words.count == 1, let n = Int(words[0].drop(while: { $0 == "#" })) {
            return choices.filter { $0.number == n }
        }
        return choices.filter { item in
            let text = "\(item.title) \(item.detail) \(item.cli ?? "")"
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
    }
}

extension LmuxController {
    func rememberTerminal(_ pane: Pane) {
        guard recentPane !== pane else { return }
        previousPane = recentPane
        recentPane = pane
    }

    func terminalChoices() -> [SwitcherChoice] {
        var choices: [SwitcherChoice] = []
        for ws in model.workspaces {
            let project = model.project(ws.projectID)?.name ?? "Ungrouped"
            let title = ws.title
            for pane in ws.panes {
                let key = pane.agentName.flatMap { AgentCLI.named($0)?.command } ?? ws.cliKey
                let name = AgentCLI.named(key)?.name ?? ws.cliName
                let label = pane.headerTitle
                let extra = !label.isEmpty && label != title ? "  ·  \(label)" : ""
                choices.append(.init(id: pane.id, number: choices.count + 1, cli: key,
                                     title: title, detail: "\(project)  ·  \(name)\(extra)"))
            }
        }
        if let i = choices.firstIndex(where: { $0.id == model.selected?.focusedPane?.id }) {
            choices.append(choices.remove(at: i))
        }
        if let i = choices.firstIndex(where: { $0.id == previousPane?.id }) {
            choices.insert(choices.remove(at: i), at: 0)
        }
        return choices
    }

    func jumpToTerminal(_ id: String) {
        guard let target = pane(id: id), let ws = target.workspace else { return }
        if let project = model.project(ws.projectID) {
            project.expanded = true
            model.collapsedCLIGroups.remove(project.id + "/" + ws.cliKey)
        }
        if ws.browser?.maximized == true { toggleBrowserMaximized(ws) }
        focus(target)
        scheduleSave()
    }

    @objc func menuSwitchTerminal(_ sender: Any?) {
        guard window.attachedSheet == nil else { return }
        let panel = SearchSwitcher(terminalChoices(), width: min(560, window.frame.width - 32))
        window.beginSheet(panel) { [weak self, panel] result in
            if result == .OK, let id = panel.selection { self?.jumpToTerminal(id) }
        }
        panel.makeFirstResponder(panel.search)
    }
}

final class SearchSwitcher: NSPanel, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let search = NSSearchField()
    private let table = NSTableView()
    private let empty = NSTextField(labelWithString: "No matching terminals")
    private let choices: [SwitcherChoice]
    private var rows: [SwitcherChoice]
    var selection: String? { rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].id : nil }

    init(_ choices: [SwitcherChoice], width: CGFloat, projects: Bool = false) {
        self.choices = choices
        rows = choices
        let h = CGFloat(max(1, min(8, choices.count))) * 46
        super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: h + 86),
                   styleMask: [.titled], backing: .buffered, defer: false)
        title = projects ? "Open Project in New Window" : "Switch Terminal"
        if projects {
            empty.stringValue = choices.isEmpty ? "No saved projects. Choose Projects → New Project… to get started." : "No matching projects"
        }
        search.frame = NSRect(x: 12, y: h + 46, width: width - 24, height: 28)
        search.placeholderString = projects ? "Project name or path" : "Project, agent, title or number"
        search.setAccessibilityLabel(projects ? "Find a project" : "Find a terminal")
        search.delegate = self
        contentView?.addSubview(search)
        let scroll = NSScrollView(frame: NSRect(x: 8, y: 36, width: width - 16, height: h))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let col = NSTableColumn(identifier: .init(projects ? "Project" : "Terminal"))
        col.width = scroll.contentSize.width
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = 46
        table.intercellSpacing = .zero
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(accept)
        table.allowsColumnResizing = false
        scroll.documentView = table
        contentView?.addSubview(scroll)
        empty.frame = NSRect(x: 20, y: h + 4, width: width - 40, height: 22)
        contentView?.addSubview(empty)
        let hint = NSTextField(labelWithString: projects ? "↑ ↓  Select       Return  Open       Esc  Cancel" : "↑ ↓  Select       Return  Switch       Esc  Cancel")
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 16, y: 8, width: width - 32, height: 18)
        contentView?.addSubview(hint)
        reload()
    }

    func controlTextDidChange(_ obj: Notification) { reload() }

    private func reload() {
        rows = SwitcherChoice.matches(choices, query: search.stringValue)
        table.reloadData()
        empty.isHidden = !rows.isEmpty
        selectRow(0)
    }

    private func selectRow(_ index: Int) {
        guard !rows.isEmpty else { return }
        let i = (index + rows.count) % rows.count
        table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        table.scrollRowToVisible(i)
        search.setAccessibilityValueDescription("\(rows[i].number) \(rows[i].title) \(rows[i].detail)")
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, (firstResponder as? NSTextView)?.hasMarkedText() != true {
            switch event.keyCode {
            case 53: sheetParent?.endSheet(self, returnCode: .cancel); return
            case 125: selectRow(table.selectedRow + 1); return
            case 126: selectRow(table.selectedRow - 1); return
            case 36, 76: accept(); return
            default: break
            }
        }
        super.sendEvent(event)
    }

    @objc private func accept() {
        if selection != nil { sheetParent?.endSheet(self, returnCode: .OK) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let item = rows[row]
        return NSHostingView(rootView: HStack(spacing: 10) {
            Text("\(item.number)").monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
            if let cli = item.cli {
                AgentLogo(cli: cli)
            } else {
                Image(systemName: "folder").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).fontWeight(.medium)
                Text(item.detail).font(.caption).foregroundStyle(.secondary)
            }.lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
        })
    }
}
