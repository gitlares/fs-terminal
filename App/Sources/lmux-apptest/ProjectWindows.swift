import AppKit
import LmuxTerminal
@testable import LmuxUI

@MainActor
func runProjectWindows(restore: Bool) -> Int32 {
    guard let runtime = GhosttyRuntime() else { return 2 }
    let c = LmuxController(runtime: runtime, headless: true)
    let root = c.paths.stateDir
    let a = root.appendingPathComponent("Alpha"), b = root.appendingPathComponent("Beta")
    for folder in [a, b] {
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { return 2 }
    }
    c.start(singleProject: true)
    defer { c.shutdown() }
    guard let windows = c.projectWindows else { return 1 }
    print("window count", windows.all.count, "current", c.model.projects.first?.name ?? "-", "terminals", c.model.workspaces.count, "parked", windows.parked.workspaces.count)
    if restore {
        guard windows.all.count == 1, c.model.projects.first?.path == b.standardizedFileURL.path,
              c.model.workspaces.count == 1, windows.parked.workspaces.count == 2 else { return 1 }
        c.buildMainMenu()
        guard let menu = NSApp.mainMenu?.items.compactMap({ $0.submenu }).first(where: { $0.title == "Projects" }),
              let open = menu.item(withTitle: "Open Project in New Window…"),
              open.action == #selector(LmuxController.menuOpenProject(_:)), open.keyEquivalent == "o",
              let submenu = menu.item(withTitle: "Switch Project")?.submenu,
              submenu.items.compactMap({ $0.representedObject as? String }) == [a, b].map({ $0.standardizedFileURL.path }),
              let item = submenu.items.first, item.state == .off, submenu.items[1].state == .on else {
            print("FAIL saved project missing from selector")
            return 1
        }
        let panel = c.projectPanel()
        guard panel.selection == a.standardizedFileURL.path else { return 1 }
        panel.search.stringValue = "/beta"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        guard panel.selection == b.standardizedFileURL.path else { return 1 }
        panel.search.stringValue = "missing-project"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        guard panel.selection == nil else { return 1 }
        print("PASS project submenu, active checkmark, search and empty selection")
        c.openRecentProject(item)
        let other = windows.active
        guard other !== c, windows.all.count == 2 else { return 1 }
        print("restored count", other.model.workspaces.count, "selection", other.model.selected?.customTitle ?? "-")
        guard other.model.workspaces.count == 2, other.model.selected?.customTitle == "selected",
              other.model.workspaces.allSatisfy({ $0.projectID == other.model.projects.first?.id }) else { return 1 }
        c.openRecentProject(item)
        guard windows.active === other, windows.all.count == 2 else { return 1 }
        print("PASS last project, lazy restore, selector and selection")
    } else {
        guard c.needsProject, c.model.workspaces.isEmpty, !c.root.content.subviews.isEmpty else { return 1 }
        let first = windows.open(a.path)
        let ws = first.newWorkspace()
        ws.customTitle = "selected"
        let other = windows.open(b.path)
        let choices = other.projectPicker().items.filter { $0.representedObject is String }
        guard choices.count == 2, choices.filter({ $0.state == .on }).count == 1 else { return 1 }
        guard first.window !== other.window, first.model.workspaces.count == 2,
              windows.open(b.path) === other, windows.all.count == 2,
              let pane = ws.focusedPane, let token = first.token(for: pane),
              windows.controller(for: ["token":token]) === first,
              other.handleControl(["cmd":"new-workspace","cwd":a.path])["ok"] as? Bool == false,
              let last = other.model.selected else { return 1 }
        other.closeWorkspace(last)
        guard other.model.selected?.projectID == other.model.projects.first?.id,
              windows.snapshot().workspaces.count == 3, c.saveNow() else { return 1 }
        print("PASS welcome, separate windows, reuse, routing and last terminal")
    }
    return 0
}
