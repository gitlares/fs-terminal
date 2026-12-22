import AppKit
import SwiftUI
import LmuxTokens

private typealias T = LmuxTokens

// FS Terminal: projects. A project is a local folder the user picked; it groups workspaces in
// the sidebar and is where their terminals and agents start. Only its name, path and expanded
// state are kept (layout.json). Removing a project never touches the folder.

extension LmuxController {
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
        panel.canCreateDirectories = true
        panel.prompt = needsProject ? "Create Project" : "Open Project"
        panel.message = "Choose a folder. FS Terminal only remembers its path; nothing in it is changed."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addProject(path: url.path)
    }

    @discardableResult
    public func addProject(path: String, name: String? = nil, openTerminal: Bool = true) -> Project {
        let p = URL(fileURLWithPath: path).standardizedFileURL.path
        if let projectWindows {
            return projectWindows.open(p, name: name).model.projects[0]
        }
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
        if !name.isEmpty { project.name = name; updateProjectTitle(); projectWindows?.activate(self); scheduleSave() }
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
        if project.expanded {
            wakeProject(project.id)
            if model.selected == nil, let first = model.workspaces.first(where: { $0.projectID == project.id }) {
                select(first)
            }
        } else {
            if settings.projectSleepMinutes > 0, model.selected?.projectID == project.id {
                if let next = model.workspaces.first(where: { $0.projectID != project.id && model.project($0.projectID)?.expanded != false }) {
                    select(next)
                } else {
                    let browser = model.selected?.browser
                    window.makeFirstResponder(nil)
                    for ws in model.workspaces where ws.projectID == project.id {
                        for p in ws.panes {
                            p.surface.focusDidChange(false)
                            p.surface.setOcclusion(visible: false)
                        }
                    }
                    model.selectedID = nil
                    model.selection = []
                    rebuildContent()
                    scheduleHibernation(browser)
                }
            }
            scheduleProjectSleep()
        }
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
                + (members.isEmpty || projectWindows != nil ? "" : " Its \(members.count) terminal\(members.count == 1 ? "" : "s") can close or stay ungrouped.")
            if members.isEmpty {
                alert.addButton(withTitle: "Remove")
            } else {
                alert.addButton(withTitle: "Remove and Close Terminals")
                if projectWindows == nil { alert.addButton(withTitle: "Remove, Keep Terminals") }
            }
            alert.addButton(withTitle: "Cancel")
            let r = alert.runModal()
            if members.isEmpty || projectWindows != nil {
                guard r == .alertFirstButtonReturn else { return }
            } else {
                guard r != .alertThirdButtonReturn else { return }
                close = r == .alertFirstButtonReturn
            }
        }
        guard project.dock.mayClose else { return }
        project.dock.clear()
        clearMosaicLayout(project.id)
        model.projects.removeAll { $0 === project }
        for ws in members { ws.projectID = nil }
        rebuildContent()
        if close { for ws in members { closeWorkspace(ws) } }
        else { for ws in members { wakeProject(of: ws) } }
        model.normalizeWorkspaceOrder()
        if let projectWindows {
            updateProjectTitle()
            projectWindows.activate(self)
        }
        scheduleSave()
    }

    public func moveWorkspace(_ ws: Workspace, to project: Project?) {
        guard projectWindows == nil, ws.projectID != project?.id, detachDock(from: ws) else { return }
        ws.projectID = project?.id
        // Appended at the end of its new group.
        model.workspaces.removeAll { $0 === ws }
        model.workspaces.append(ws)
        model.normalizeWorkspaceOrder()
        rebuildContent()
        project?.expanded = true
        wakeProject(of: ws)
        scheduleSave()
    }

    /// The project header's menu (also its + button). The + button only creates things; the
    /// context menu adds usage, configuration and a submenu with the organizing actions.
    func projectMenu(_ project: Project, full: Bool) -> [ProjectMenuItem?] {
        var items: [ProjectMenuItem?] = [
            ProjectMenuItem(title: "New Terminal", symbol: "terminal", run: { [weak self] in self?.newTerminal(in: project) }),
            ProjectMenuItem(title: "New Browser", symbol: "globe", run: { [weak self] in self?.newBrowserWorkspace(nil, project: project) }),
            nil,
        ]
        items += agentMenuItems(in: project).map { Optional($0) }
        items.append(nil)
        items.append(ProjectMenuItem(title: "Run Command…", symbol: "play.rectangle", run: { [weak self] in self?.promptAgentCommand(in: project) }))
        guard full else { return items }
        items.append(nil)
        items.append(ProjectMenuItem(title: "Project Usage", symbol: "chart.bar", run: { [weak self] in
            guard let self else { return }
            let ws = self.model.workspaces.first { $0.projectID == project.id } ?? self.newWorkspace(project: project)
            self.openUsage(in: ws)
        }))
        items.append(ProjectMenuItem(title: "Agent Instructions…", symbol: "doc.text", run: { [weak self] in self?.showInstructions(project) }))
        items.append(ProjectMenuItem(title: "Organize", symbol: "folder", children: [
            ProjectMenuItem(title: "Rename Project…", symbol: "pencil", run: { [weak self] in self?.promptRenameProject(project) }),
            ProjectMenuItem(title: "Reveal in Finder", symbol: "magnifyingglass", run: { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.path)]) }),
        ] + (projectWindows != nil ? [] : [
            ProjectMenuItem(title: "Move Up", symbol: "arrow.up", run: { [weak self] in self?.moveProject(project, by: -1) }),
            ProjectMenuItem(title: "Move Down", symbol: "arrow.down", run: { [weak self] in self?.moveProject(project, by: 1) }),
        ])))
        items.append(nil)
        items.append(ProjectMenuItem(title: "Remove Project…", symbol: "trash", run: { [weak self] in self?.requestRemoveProject(project) }))
        return items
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
                let live = controller.model.workspaces.filter { $0.projectID == project.id }
                    .flatMap(\.panes).filter { !$0.sleeping }
                if !live.isEmpty {
                    let busy = live.contains { $0.agent.state == .running || $0.needsInput }
                    Image(systemName: busy ? "bolt.fill" : "circle.fill")
                        .font(.system(size: busy ? 10 : 6))
                        .foregroundStyle(busy ? Color.orange : Color.secondary)
                        .help("\(live.count) terminal(s) still running")
                }
                Text("\(count)").font(.system(size: 10).monospacedDigit())
            }
            Button { controller.showInstructions(project) } label: {
                Image(systemName: "doc.text").font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .opacity(hover ? 1 : 0)
            .help("Agent Instructions: share AGENTS.md with every agent in \(project.name)")
            Menu {
                ProjectMenuContent(items: controller.projectMenu(project, full: false))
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
        .onHover { hover = $0; if $0 { controller.refreshInstalledAgents() } }
        .help(abbreviateHome(project.path))
        .contextMenu {
            ProjectMenuContent(items: controller.projectMenu(project, full: true))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Project \(project.name)")
        .accessibilityAddTraits(.isButton)
    }
}

/// A project menu's entries; an entry with children is a submenu (Install Agent, Organize).
struct ProjectMenuContent: View {
    let items: [ProjectMenuItem?]

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            if let item {
                if item.children.isEmpty {
                    Button { item.run?() } label: { MenuLabel(item: item) }
                } else {
                    Menu { ProjectMenuContent(items: item.children) } label: { MenuLabel(item: item) }
                }
            } else {
                Divider()
            }
        }
    }
}

/// Every row carries an icon (agent logo or symbol) so titles stay aligned in the menu.
private struct MenuLabel: View {
    let item: ProjectMenuItem

    var body: some View {
        if let cli = item.cli {
            Label { Text(item.title) } icon: {
                if let image = AgentLogo.menuImage(for: cli) { Image(nsImage: image) } else { Image(systemName: "cpu") }
            }
        } else if let symbol = item.symbol {
            Label(item.title, systemImage: symbol)
        } else {
            Text(item.title)
        }
    }
}
