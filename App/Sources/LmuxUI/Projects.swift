import AppKit
import SwiftUI
import LmuxTokens

private typealias T = LmuxTokens

// FS Terminal: projects. A project is a local folder the user picked; it groups workspaces in
// the sidebar and is where their terminals and agents start. Only its name, path and expanded
// state are kept (layout.json). Removing a project never touches the folder.

extension LmuxController {
    /// Agents offered by a project's + menu: plain commands typed into a new terminal in the
    /// project's folder (any CLI works the same). `defaults write dev.fsterminal.app agents -array claude codex gemini`
    var projectAgents: [String] {
        let saved = UserDefaults.standard.stringArray(forKey: "agents")?.filter { !$0.isEmpty }
        return saved?.isEmpty == false ? saved! : ["claude", "codex", "gemini"]
    }

    /// The project whose folder holds `path` (the deepest one).
    func project(containing path: String) -> Project? {
        let p = URL(fileURLWithPath: path).standardizedFileURL.path
        return model.projects
            .filter { p == $0.path || p.hasPrefix($0.path.hasSuffix("/") ? $0.path : $0.path + "/") }
            .max { $0.path.count < $1.path.count }
    }

    /// New Project…: pick a folder. A folder that already is a project selects it instead.
    public func newProjectFromPanel() {
        guard !headless else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Add Project"
        panel.message = "Choose a folder. FS Terminal only remembers its path; nothing in it is changed."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addProject(path: url.path)
    }

    @discardableResult
    public func addProject(path: String, name: String? = nil, openTerminal: Bool = true) -> Project {
        let p = URL(fileURLWithPath: path).standardizedFileURL.path
        if let existing = model.projects.first(where: { $0.path == p }) {
            existing.expanded = true
            if let ws = model.workspaces.first(where: { $0.projectID == existing.id }) { select(ws) }
            return existing
        }
        let project = Project(name: name ?? (p as NSString).lastPathComponent, path: p)
        model.projects.append(project)
        if openTerminal { newWorkspace(cwd: p, project: project) }
        scheduleSave()
        return project
    }

    public func newTerminal(in project: Project, command: String? = nil) {
        project.expanded = true
        newWorkspace(cwd: project.path, command: command, project: project)
    }

    public func promptAgentCommand(in project: Project) {
        guard !headless else { return }
        let alert = NSAlert()
        alert.messageText = "Run in \(project.name)"
        alert.informativeText = "Any command line (an agent CLI, a dev server…). It starts in \(abbreviateHome(project.path))."
        let field = NSTextField(string: "")
        field.placeholderString = "minimax, aider, npm run dev…"
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Run")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let cmd = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        newTerminal(in: project, command: cmd)
    }

    public func promptRenameProject(_ project: Project) {
        guard !headless else { return }
        let alert = NSAlert()
        alert.messageText = "Rename Project"
        alert.informativeText = abbreviateHome(project.path)
        let field = NSTextField(string: project.name)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { project.name = name; scheduleSave() }
    }

    public func moveProject(_ project: Project, by delta: Int) {
        guard let i = model.projects.firstIndex(where: { $0 === project }) else { return }
        let j = min(max(i + delta, 0), model.projects.count - 1)
        guard i != j else { return }
        model.projects.remove(at: i)
        model.projects.insert(project, at: j)
        model.normalizeWorkspaceOrder()
        scheduleSave()
    }

    public func toggleProject(_ project: Project) {
        project.expanded.toggle()
        // The workspace on screen stays reachable: collapsing its project shows the next one out.
        scheduleSave()
    }

    /// Remove from FS Terminal: its workspaces close or become ungrouped. Files are never touched.
    public func requestRemoveProject(_ project: Project) {
        let members = model.workspaces.filter { $0.projectID == project.id }
        var close = !members.isEmpty
        if !headless {
            let alert = NSAlert()
            alert.messageText = "Remove “\(project.name)” from FS Terminal?"
            alert.informativeText = "Nothing in \(abbreviateHome(project.path)) is deleted or changed."
                + (members.isEmpty ? "" : " Its \(members.count) workspace\(members.count == 1 ? "" : "s") can close or stay ungrouped.")
            if members.isEmpty {
                alert.addButton(withTitle: "Remove")
            } else {
                alert.addButton(withTitle: "Remove and Close Workspaces")
                alert.addButton(withTitle: "Remove, Keep Workspaces")
            }
            alert.addButton(withTitle: "Cancel")
            let r = alert.runModal()
            if members.isEmpty {
                guard r == .alertFirstButtonReturn else { return }
            } else {
                guard r != .alertThirdButtonReturn else { return }
                close = r == .alertFirstButtonReturn
            }
        }
        model.projects.removeAll { $0 === project }
        for ws in members { ws.projectID = nil }
        if close { for ws in members { closeWorkspace(ws) } }
        model.normalizeWorkspaceOrder()
        scheduleSave()
    }

    public func moveWorkspace(_ ws: Workspace, to project: Project?) {
        ws.projectID = project?.id
        // Appended at the end of its new group.
        model.workspaces.removeAll { $0 === ws }
        model.workspaces.append(ws)
        model.normalizeWorkspaceOrder()
        project?.expanded = true
        scheduleSave()
    }

    /// The project header's menu (also its + button).
    func projectMenu(_ project: Project, full: Bool) -> [(title: String, run: () -> Void)?] {
        var items: [(title: String, run: () -> Void)?] = [
            ("New Terminal", { [weak self] in self?.newTerminal(in: project) }),
        ]
        for agent in projectAgents {
            items.append(("New \(Self.agentLabel(agent))", { [weak self] in self?.newTerminal(in: project, command: agent) }))
        }
        items.append(("Run Command…", { [weak self] in self?.promptAgentCommand(in: project) }))
        items.append(("New Browser", { [weak self] in self?.newBrowserWorkspace(nil, project: project) }))
        guard full else { return items }
        items.append(nil)
        items.append(("Rename Project…", { [weak self] in self?.promptRenameProject(project) }))
        items.append(("Reveal in Finder", { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.path)]) }))
        items.append(("Move Up", { [weak self] in self?.moveProject(project, by: -1) }))
        items.append(("Move Down", { [weak self] in self?.moveProject(project, by: 1) }))
        items.append(nil)
        items.append(("Remove Project…", { [weak self] in self?.requestRemoveProject(project) }))
        return items
    }

    static func agentLabel(_ command: String) -> String {
        switch command {
        case "claude": return "Claude Code"
        case "codex": return "Codex"
        case "gemini": return "Gemini"
        default: return command
        }
    }
}

/// A project's header row: chevron, folder name, workspace count when collapsed, + menu.
struct ProjectHeaderRow: View {
    let project: Project
    let count: Int
    let controller: LmuxController
    @State private var hover = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .rotationEffect(.degrees(project.expanded ? 90 : 0))
                .frame(width: 10)
            Image(systemName: "folder")
                .font(.system(size: 11))
            Text(project.name)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !project.expanded, count > 0 {
                Text("\(count)").font(.system(size: 10).monospacedDigit())
            }
            Menu {
                ForEach(Array(controller.projectMenu(project, full: false).enumerated()), id: \.offset) { _, item in
                    if let item { Button(item.title, action: item.run) } else { Divider() }
                }
            } label: {
                Image(systemName: "plus").font(.system(size: 11, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(hover ? 1 : 0)
            .help("New terminal, agent or browser in \(project.name)")
        }
        .foregroundStyle(T.Colors.textSecondary.color)
        .padding(.horizontal, T.Layout.rowPaddingX)
        .frame(height: 24)
        .padding(.horizontal, T.Layout.rowInsetX)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(T.Motion.reduceMotion ? nil : .easeOut(duration: 0.15)) { controller.toggleProject(project) } }
        .onHover { hover = $0 }
        .help(abbreviateHome(project.path))
        .contextMenu {
            ForEach(Array(controller.projectMenu(project, full: true).enumerated()), id: \.offset) { _, item in
                if let item { Button(item.title, action: item.run) } else { Divider() }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Project \(project.name)")
        .accessibilityAddTraits(.isButton)
    }
}
