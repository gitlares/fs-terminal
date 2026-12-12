import SwiftUI

struct UsageSnapshot {
    var sessions: [String: AgentUsage] = [:]
    var accounts: [UsageProbe: AgentUsage] = [:]

    mutating func update(_ provider: UsageProbe, limits: [UsageWindow], now: Date) {
        if !limits.isEmpty || accounts[provider] == nil {
            accounts[provider] = AgentUsage(limits: limits, observed: now)
        }
    }
}

struct UsageSession: Sendable, Identifiable, Equatable {
    let id: String
    let cli: String
    let name: String
    let path: String?
    let project: String
    var usage = AgentUsage()
    var log: ProjectUsageLog? { ProjectUsageLog(rawValue: cli) }

    var cacheKey: String { id + ":" + cli + ":" + (path ?? "") }

    static func providers(_ rows: [Self]) -> [UsageProbe] {
        UsageProbe.allCases.filter { probe in rows.contains { $0.cli == probe.rawValue } }
    }

    static func load(_ sessions: [Self], home: URL) async -> [Self] {
        var result = sessions
        for i in sessions.indices where !Task.isCancelled {
            let s = sessions[i]
            if let log = s.log {
                result[i].usage = log.latest(project: s.project, home: home)
            } else if s.cli == "claude" || s.cli == "codex" {
                result[i].usage = AgentUsage.read(s.path, claude: s.cli == "claude")
            }
        }
        return result
    }
}

extension LmuxController {
    func openUsage(in ws: Workspace) {
        let tab = ws.dock.tabs.first(where: \.isUsage) ?? BrowserPanel(profile: .personal, url: nil)
        tab.isUsage = true
        tab.title = "Usage"
        wire(tab, in: ws)
        if model.selected?.dock !== ws.dock { select(ws) }
        activateTab(tab, in: ws)
    }

    func usageSessions(in ws: Workspace, all: Bool = false) -> [UsageSession] {
        var seen = Set<String>()
        return model.workspaces.filter { all || $0.dock === ws.dock }.flatMap { item in
            let project = model.project(item.projectID)
            let prefix = all ? (project?.name ?? "Ungrouped") + " · " : ""
            return item.panes.compactMap { pane -> UsageSession? in
                let cli = pane.agentName ?? pane.launchCommand.map { ($0.components(separatedBy: " ")[0] as NSString).lastPathComponent }
                    ?? (item.panes.count == 1 ? item.cliKey : "shell")
                guard let agent = AgentCLI.named(cli), seen.insert(pane.transcriptPath ?? pane.id).inserted else { return nil }
                let saved = ProjectUsageLog(rawValue: agent.command) != nil
                let folder = project?.path ?? ""
                if saved && !seen.insert("log-" + agent.command + ":" + folder).inserted { return nil }
                let label = saved ? agent.name : item.customTitle ?? pane.sessionModel ?? agent.name
                return UsageSession(id: pane.id, cli: agent.command, name: prefix + label,
                                    path: pane.transcriptPath, project: folder)
            }
        }
    }
}

struct UsageView: View {
    weak var panel: BrowserPanel?
    @State private var rows: [UsageSession] = []
    @State private var all = false
    @State private var revision = 0
    @State private var request: UsageProbe?
    @State private var failed = Set<UsageProbe>()
    @State private var globalCache = UsageSnapshot()
    private var sessions: [UsageSession] {
        guard let ws = panel?.workspace, let c = panel?.controller else { return [] }
        return c.usageSessions(in: ws, all: all)
    }
    @State private var accounts: [UsageProbe: AgentUsage] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text(all ? "All projects" : panel?.project?.name ?? "Terminal").font(.title2.bold()).lineLimit(1)
                    Spacer()
                    Picker("Scope", selection: $all) {
                        Text("Project").tag(false)
                        Text("All").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }
                        .help("Refresh sessions and limits").accessibilityLabel("Refresh sessions")
                }
                if all { accountChecks(UsageSession.providers(rows)) }
                if rows.isEmpty {
                    Text(all ? "No open agent sessions." : "Open an agent in this project to see usage.").foregroundStyle(.secondary)
                } else {
                    let live = rows.filter { $0.log == nil }
                    let counts = live.compactMap(\.usage.tokens)
                    let total = counts.reduce(0.0) { $0 + Double($1) }
                    let partial = counts.count < live.count || live.contains { $0.usage.partial }
                    if !live.isEmpty {
                        Text(counts.isEmpty ? "Tokens unavailable" : "\(total.formatted())\(partial ? "+" : "") tokens")
                            .font(.title.weight(.semibold)).monospacedDigit()
                        Text("Reported by \(counts.count) of \(live.count) linked sessions · Includes cached tokens")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(rows) { row in
                        Divider()
                        HStack {
                            Text(row.name).bold().lineLimit(1)
                            Spacer()
                            Text(row.usage.tokens.map { $0.formatted() + (row.usage.partial ? "+" : "") } ?? "Unavailable")
                                .monospacedDigit()
                        }
                        if row.log != nil {
                            Text((row.usage.observed == nil ? "No saved project session" : "Latest saved session") + " · Separate from totals")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let context = row.usage.context, let max = row.usage.capacity, max > 0 {
                            Text("Last context · \(context.formatted()) / \(max.formatted())").foregroundStyle(.secondary)
                        }
                        if !row.usage.limits.isEmpty && accounts[.codex]?.limits.isEmpty != false {
                            Text("Account snapshot").font(.callout).foregroundStyle(.secondary)
                            windows(row.usage)
                        }
                    }
                    if !all { accountChecks(UsageSession.providers(rows)) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
        .task(id: [String(all), String(revision)] + sessions.map(\.cacheKey)) {
            await monitor()
        }
        .onDisappear { request = nil }
    }

    /// One structured task per visible scope. SwiftUI cancels it on removal,
    /// scope changes and refresh. No timers or workers live in the dock cache.
    private func monitor() async {
        guard let dock = panel?.workspace?.dock, let c = panel?.controller else { return }
        let global = all
        var cache = global ? globalCache : dock.usageCache ?? UsageSnapshot()
        let selected = sessions
        let providers = UsageSession.providers(selected)
        cache.accounts = cache.accounts.filter { providers.contains($0.key) }
        accounts = cache.accounts
        failed = []
        request = nil
        rows = selected.map { source in
            var row = source
            if let saved = cache.sessions[row.cacheKey] { row.usage = saved }
            return row
        }
        func save() {
            if global { globalCache = cache } else { dock.usageCache = cache }
        }
        guard !selected.isEmpty else { return }
        let home = c.headless ? c.paths.stateDir : FileManager.default.homeDirectoryForCurrentUser
        while !Task.isCancelled {
            let result = await UsageSession.load(selected, home: home)
            guard !Task.isCancelled else { return }
            if rows != result { rows = result }
            cache.sessions = Dictionary(uniqueKeysWithValues: result.map { ($0.cacheKey, $0.usage) })
            save()
            guard !c.headless else { return }
            // Debounce fast tab switches. Run only one CLI or provider at a time.
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            for provider in providers {
                guard !Task.isCancelled, dock.active === panel else { return }
                request = provider
                let limits = await provider.fetch()
                guard !Task.isCancelled else { return }
                cache.update(provider, limits: limits, now: Date())
                if limits.isEmpty { failed.insert(provider) } else { failed.remove(provider) }
                accounts = cache.accounts
                save()
            }
            request = nil
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
        }
    }

    @ViewBuilder private func accountChecks(_ providers: [UsageProbe]) -> some View {
        if !providers.isEmpty {
            Divider()
            Text("Account limits").font(.headline)
            Text("Shared across projects · Default CLI login or MiniMax Coding Plan key")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(providers, id: \.self) { provider in
                HStack {
                    Text(AgentCLI.named(provider.rawValue)?.name ?? provider.rawValue).bold()
                    Spacer()
                    if request == provider { ProgressView().controlSize(.small) }
                    if let account = accounts[provider], account.limits.isEmpty || failed.contains(provider) {
                        Text(account.limits.isEmpty ? "Unavailable" : "Last known")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let account = accounts[provider] {
                    windows(account)
                    if account.limits.isEmpty {
                        Text(provider == .mcode ? "Requires MINIMAX_CODING_API_KEY in the app environment." : "Check your default CLI login and plan, then retry.")
                            .font(.caption).foregroundStyle(.secondary)
                        if let log = ProjectUsageLog(rawValue: provider.rawValue) {
                            Button("Copy " + log.command) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(log.command, forType: .string)
                            }.controlSize(.small).help("Paste in the running agent to see native usage")
                        }
                    }
                }
            }
        }
    }

    private func windows(_ usage: AgentUsage) -> some View {
        ForEach(usage.limits.indices, id: \.self) { i in
            let w = usage.limits[i]
            let expired = (w.reset ?? .distantFuture) <= Date()
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(w.title)
                    Spacer()
                    Text(expired ? "Out of date" : "\(Int((100 - w.used).rounded()))% left").bold().monospacedDigit()
                }
                if !expired {
                    GeometryReader { area in
                        Capsule().fill(.secondary.opacity(0.18)).overlay(alignment: .leading) {
                            Capsule().fill(w.used >= 85 ? Color.orange : Color.teal)
                                .frame(width: area.size.width * (100 - w.used) / 100)
                        }
                    }.frame(height: 6).accessibilityHidden(true)
                }
                if let reset = w.reset, !expired {
                    Text("Resets " + reset.formatted(.relative(presentation: .numeric)))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
