import AppKit
import LmuxTokens
import SwiftUI

private typealias T = LmuxTokens

// With the sidebar hidden, a narrow rail keeps one icon per project. Hovering an icon opens a panel
// next to it with that project's terminals; clicking one switches to it. Light on purpose: no state
// of its own beyond which project is hovered, and nothing renders while the sidebar is shown.

enum SidebarRailMetrics {
    static let width: CGFloat = 44
    static let flyoutWidth: CGFloat = 240
    static let rowHeight: CGFloat = 34
    static let iconSize: CGFloat = 30
    static let looseKey = "-"
}

extension AppModel {
    /// Terminals of a rail group: a project's, or the ones outside any project (`looseKey`).
    func railMembers(_ key: String) -> [Workspace] {
        workspaces.filter { ($0.projectID ?? SidebarRailMetrics.looseKey) == key }
    }

    var railHasLoose: Bool { workspaces.contains { $0.projectID == nil } }
}

extension LmuxController {
    func railHover(_ key: String, y: CGFloat) {
        model.railCloseTask?.cancel()
        model.railCloseTask = nil
        model.railHoverY = y
        if model.railHoverKey != key { model.railHoverKey = key }
    }

    /// Closes after a short grace so the pointer can cross from the icon to the panel.
    func railHoverEnded() {
        model.railCloseTask?.cancel()
        model.railCloseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            self?.model.railHoverKey = nil
        }
    }

    func railPick(_ ws: Workspace) {
        model.railCloseTask?.cancel()
        model.railHoverKey = nil
        select(ws)
    }
}

struct SidebarRail: View {
    let model: AppModel
    let controller: LmuxController

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 8) {
                ForEach(model.projects) { RailIcon(key: $0.id, name: $0.name, symbol: nil, model: model, controller: controller) }
                if model.railHasLoose {
                    RailIcon(key: SidebarRailMetrics.looseKey, name: "Terminals", symbol: "terminal", model: model, controller: controller)
                }
            }
            .padding(.vertical, T.Spacing.s)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
        .coordinateSpace(name: "rail")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct RailIcon: View {
    let key: String
    let name: String
    let symbol: String?
    let model: AppModel
    let controller: LmuxController
    @State private var y: CGFloat = 0

    var body: some View {
        let members = model.railMembers(key)
        let current = members.contains { $0.id == model.selectedID }
        let hovered = model.railHoverKey == key
        let live = members.flatMap(\.panes).filter { !$0.sleeping }
        let needsInput = live.contains { $0.needsInput }
        let busy = live.contains { $0.agent.state == .running }
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(accent.opacity(current || hovered ? 0.9 : 0.55))
            if let symbol {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            } else {
                Text(String(name.first.map { String($0) } ?? "?").uppercased())
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: SidebarRailMetrics.iconSize, height: SidebarRailMetrics.iconSize)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(T.Colors.textPrimary.color.opacity(current ? 0.8 : 0), lineWidth: 1.5))
        .overlay(alignment: .topTrailing) {
            if needsInput || busy {
                Circle().fill(needsInput ? Color.orange : Color.green).frame(width: 8, height: 8)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 1)).offset(x: 3, y: -3)
            }
        }
        .background(GeometryReader { g in Color.clear.onChange(of: g.frame(in: .named("rail")).midY, initial: true) { _, v in y = v } })
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { controller.railHover(key, y: y) } else { controller.railHoverEnded() }
        }
        .onTapGesture { if let first = members.first(where: { $0.id == model.selectedID }) ?? members.first { controller.railPick(first) } }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isButton)
    }

    private var accent: Color {
        // A stable color per project, from its id.
        let n = key.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
        return T.Colors.workspaceAccents[n % T.Colors.workspaceAccents.count].color
    }
}

struct SidebarFlyout: View {
    let model: AppModel
    let controller: LmuxController

    var body: some View {
        let key = model.railHoverKey
        let members = key.map(model.railMembers) ?? []
        VStack(alignment: .leading, spacing: 2) {
            Text(title(key)).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(T.Colors.textSecondary.color)
                .padding(.horizontal, 8).padding(.bottom, 2)
            ScrollView(.vertical) {
                VStack(spacing: 2) { ForEach(members, id: \.id) { row($0) } }
            }
            .scrollIndicators(.never)
        }
        .padding(6)
        .frame(width: SidebarRailMetrics.flyoutWidth, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(T.Colors.separator.color))
        .onHover { inside in
            if inside, let key { controller.railHover(key, y: model.railHoverY) } else { controller.railHoverEnded() }
        }
    }

    private func title(_ key: String?) -> String {
        guard let key, key != SidebarRailMetrics.looseKey else { return "Terminals" }
        return model.projects.first { $0.id == key }?.name ?? ""
    }

    private func row(_ ws: Workspace) -> some View {
        let inProject = ws.projectID != nil
        return WorkspaceRowContent(title: inProject || ws.primary?.sessionModel != nil ? ws.sidebarTitle(nestedAt: nil) : ws.title,
                                   accent: ws.accent, cli: ws.cliKey, state: ws.rowState, detail: nil, unread: ws.unread,
                                   selected: ws.id == model.selectedID, inSelection: ws.id == model.selectedID,
                                   unattended: ws.unattendedSince != nil, pulse: model.pulseMotion,
                                   reduceMotion: model.reduceMotion, waiting: ws.waitsForUsageLimit)
            .contentShape(Rectangle())
            .onTapGesture { controller.railPick(ws) }
    }

    /// Height the panel needs for `count` terminals, capped.
    static func height(count: Int) -> CGFloat {
        min(360, 30 + CGFloat(max(count, 1)) * (SidebarRailMetrics.rowHeight + 2) + 12)
    }
}
