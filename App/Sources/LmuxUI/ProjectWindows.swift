import AppKit

/// The app delegate retains the first controller. Only that controller owns the sockets.
/// Projects that haven't been opened stay serialized, including their browser tabs.
@MainActor
final class ProjectWindows {
    unowned let primary: LmuxController
    private(set) var others: [LmuxController] = []
    private(set) var parked = LayoutFile()
    private(set) weak var current: LmuxController?
    var active: LmuxController { current ?? primary }
    var all: [LmuxController] { [primary] + others }

    init(_ controller: LmuxController) {
        primary = controller
    }

    func launch(_ file: LayoutFile, folders: [String]) {
        parked = file
        // Older layouts may have dangling project references. Keep them recoverable.
        let registered = Set(file.projects.map(\.id))
        for i in parked.workspaces.indices {
            if let id = parked.workspaces[i].projectID, !registered.contains(id) {
                parked.workspaces[i].projectID = nil
            }
        }
        if !folders.isEmpty {
            for folder in folders { open(folder) }
        } else if let last = file.workspaces.first(where: { $0.id == file.selected })?.projectID,
                  let project = file.projects.first(where: { $0.id == last }) {
            open(project.path)
        } else if let first = file.projects.first {
            open(first.path)
        } else {
            primary.rebuildContent()
            activate(primary)
        }
    }

    func activate(_ controller: LmuxController) {
        current = controller
        if !controller.headless { controller.buildMainMenu() }
        controller.scheduleSave()
    }

    @discardableResult
    func open(_ path: String, name: String? = nil) -> LmuxController {
        let folder = URL(fileURLWithPath: path).standardizedFileURL.path
        if let existing = all.first(where: { $0.model.projects.first?.path == folder }) {
            existing.reopenWindow()
            activate(existing)
            return existing
        }
        let target: LmuxController
        if let empty = all.first(where: { $0.model.projects.isEmpty }) {
            target = empty
        } else {
            target = LmuxController(runtime: primary.runtime, paths: primary.paths,
                                    headless: primary.headless, parent: primary)
            others.append(target)
            target.startProjectWindow(relativeTo: active.window)
        }
        if let i = parked.projects.firstIndex(where: { $0.path == folder }) {
            var project = parked.projects.remove(at: i)
            project.expanded = true
            var file = parked
            file.projects = [project]
            file.workspaces.removeAll { $0.projectID != project.id }
            parked.workspaces.removeAll { $0.projectID == project.id }
            file.selected = project.lastTerminal ?? file.selected
            _ = target.restoreLayout(file)
        } else {
            target.model.projects = [Project(name: name ?? URL(fileURLWithPath: folder).lastPathComponent, path: folder)]
        }
        if target.model.workspaces.isEmpty { target.newWorkspace() }
        target.updateProjectTitle()
        target.reopenWindow()
        activate(target)
        return target
    }

    var projectEntries: [(name: String, path: String)] {
        let projects = all.flatMap { $0.model.projects.map { ($0.name, $0.path) } }
            + parked.projects.map { ($0.name, $0.path) }
        return projects.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }

    func recover(_ id: String, into controller: LmuxController) {
        guard let project = controller.model.projects.first,
              let i = parked.workspaces.firstIndex(where: { $0.id == id && $0.projectID == nil }) else { return }
        var file = LayoutFile()
        var workspace = parked.workspaces[i]
        workspace.projectID = project.id
        file.workspaces = [workspace]
        file.selected = id
        guard controller.restoreLayout(file, importing: true) else { return }
        parked.workspaces.remove(at: i)
        activate(controller)
    }

    func snapshot() -> LayoutFile {
        var result = parked
        result.projects = []
        result.selected = nil
        for controller in [active] + all.filter({ $0 !== active }) {
            let layout = controller.snapshotLayout()
            result.projects += layout.projects
            result.workspaces += layout.workspaces
            if controller === active {
                result.selected = layout.selected
                result.sidebarWidth = layout.sidebarWidth
                result.sidebarVisible = layout.sidebarVisible
            }
        }
        result.projects += parked.projects
        return result
    }

    func controller(for request: [String: Any]) -> LmuxController {
        // Prefer the actual terminal so conflicting tokens still fail callerPane validation.
        if let pid = request["_peerpid"] as? Int,
           let owner = all.first(where: { $0.callerPane(token: nil, peerPID: pid) != nil }) { return owner }
        if let token = request["token"] as? String,
           let owner = all.first(where: { $0.pane(token: token) != nil }) { return owner }
        return active
    }
}

extension LmuxController {
    public func reopenActiveWindow() { (projectWindows?.active ?? self).reopenWindow() }

    func updateProjectTitle() {
        window.title = model.projects.first.map { $0.name + " — FS Terminal" } ?? "FS Terminal"
    }

    @objc func openRecentProject(_ item: NSMenuItem) {
        if let path = item.representedObject as? String { projectWindows?.open(path) }
    }

    @objc func recoverTerminal(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let project = model.projects.first else { return }
        let alert = NSAlert()
        alert.messageText = "Restore “\(item.title)” in \(project.name)?"
        alert.informativeText = "This terminal will join the project. Saved agent sessions may resume."
        alert.addButton(withTitle: "Restore Terminal")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { projectWindows?.recover(id, into: self) }
    }

    func projectPanel() -> SearchSwitcher {
        let choices = (projectWindows?.projectEntries ?? []).enumerated().map { index, project in
            SwitcherChoice(id: project.path, number: index + 1, cli: nil, title: project.name,
                           detail: abbreviateHome(project.path))
        }
        return SearchSwitcher(choices, width: min(560, window.frame.width - 32), projects: true)
    }

    @objc func menuOpenProject(_ sender: Any?) {
        guard window.attachedSheet == nil else { return }
        let panel = projectPanel()
        window.beginSheet(panel) { [weak self, panel] result in
            if result == .OK, let path = panel.selection { self?.projectWindows?.open(path) }
        }
        panel.makeFirstResponder(panel.search)
    }

    @objc func showProjectPicker(_ sender: Any?) {
        let menu = projectPicker()
        let point = window.convertPoint(toScreen: NSPoint(x: 18, y: window.frame.height - 64))
        menu.popUp(positioning: nil, at: point, in: nil)
    }

    func projectPicker() -> NSMenu {
        let recent = NSMenu(title: "Switch Project")
        guard let windows = projectWindows else { return recent }
        let entries = windows.projectEntries
        for (name, path) in entries {
            let item = recent.addItem(withTitle: name + " — " + abbreviateHome(path),
                                      action: #selector(openRecentProject(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = path
            item.state = path == model.projects.first?.path ? .on : .off
        }
        if !entries.isEmpty { recent.addItem(.separator()) }
        recent.addItem(withTitle: "Create or Open Project…", action: #selector(menuNewProject(_:)),
                       keyEquivalent: "").target = self
        guard !needsProject else { return recent }
        let recovery = NSMenu(title: "Restore Ungrouped Terminal")
        for ws in windows.parked.workspaces where ws.projectID == nil {
            let name = ws.customTitle ?? ws.root.pane?.cwd.map(abbreviateHome) ?? "Terminal"
            let item = recovery.addItem(withTitle: "\(recovery.items.count + 1). \(name)…",
                                        action: #selector(recoverTerminal(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ws.id
        }
        if !recovery.items.isEmpty {
            recent.addItem(withTitle: recovery.title, action: nil, keyEquivalent: "").submenu = recovery
        }
        return recent
    }

    func showProjectWelcome() {
        let title = NSTextField(labelWithString: "FS Terminal")
        title.font = .systemFont(ofSize: 26, weight: .semibold)
        let message = NSTextField(labelWithString: "Choose a folder to start working in a project.")
        message.textColor = .secondaryLabelColor
        let create = NSButton(title: "Create Project…", target: self, action: #selector(menuNewProject(_:)))
        create.bezelStyle = .rounded
        create.controlSize = .large
        create.keyEquivalent = "\r"
        let stack = NSStackView(views: [title, message, create])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.content.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: root.content.centerXAnchor),
                                     stack.centerYAnchor.constraint(equalTo: root.content.centerYAnchor)])
        root.updateHeader()
    }
}
