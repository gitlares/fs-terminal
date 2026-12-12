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

    /// Account limits shown: only where the CLI's own sign-in is enough. MiniMax reports quota only
    /// against a Coding Plan API key, which FS Terminal does not ask for.
    static func providers(_ rows: [Self]) -> [UsageProbe] {
        UsageProbe.allCases.filter { probe in probe != .mcode && rows.contains { $0.cli == probe.rawValue } }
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
            VStack(alignment: .leading, spacing: 18) {
                header
                if all { accountChecks(UsageSession.providers(rows)) }
                if rows.isEmpty {
                    emptyState
                } else {
                    summary
                    sessionList
                    if !all { accountChecks(UsageSession.providers(rows)) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
        .task(id: [String(all), String(revision)] + sessions.map(\.cacheKey)) {
            await monitor()
        }
        .onDisappear { request = nil }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(all ? "All projects" : panel?.project?.name ?? "Terminal").font(.title2.bold()).lineLimit(1)
                Text(all ? "Every open agent" : "Open agents in this project").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Picker("Scope", selection: $all) {
                Text("Project").tag(false)
                Text("All").tag(true)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }
                .help("Refresh sessions and limits").accessibilityLabel("Refresh sessions")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "gauge.with.dots.needle.0percent").font(.system(size: 30, weight: .light)).foregroundStyle(.tertiary)
            Text(all ? "No open agent sessions" : "No agent open here").font(.headline)
            Text(all ? "Open an agent to see its usage." : "Open an agent in this project to see usage.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(.vertical, 36)
    }

    /// The total across the sessions that report their own tokens.
    @ViewBuilder private var summary: some View {
        let live = rows.filter { $0.log == nil }
        if !live.isEmpty {
            let counts = live.compactMap(\.usage.tokens)
            let total = counts.reduce(0.0) { $0 + Double($1) }
            let partial = counts.count < live.count || live.contains { $0.usage.partial }
            VStack(alignment: .leading, spacing: 4) {
                sectionLabel("Tokens")
                Text(counts.isEmpty ? "Unavailable" : "\(total.formatted())\(partial ? "+" : "")")
                    .font(.system(size: 32, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(counts.isEmpty ? .secondary : .primary)
                Text("Reported by \(counts.count) of \(live.count) linked sessions · Includes cached tokens")
                    .font(.callout).foregroundStyle(.secondary)
            }.usageCard()
        }
    }

    private var sessionList: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Sessions")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { Divider().padding(.vertical, 10) }
                    sessionRow(row)
                }
            }.usageCard()
        }
    }

    private func sessionRow(_ row: UsageSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AgentLogo(cli: row.cli)
                Text(row.name).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 8)
                if let tokens = row.usage.tokens {
                    Text(tokens.formatted() + (row.usage.partial ? "+" : "")).monospacedDigit()
                } else {
                    Text("Unavailable").font(.callout).foregroundStyle(.secondary)
                }
            }
            if row.log != nil {
                Text((row.usage.observed == nil ? "No saved project session" : "Latest saved session") + " · Separate from totals")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let context = row.usage.context, let max = row.usage.capacity, max > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Context").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(compact(context)) of \(compact(max))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    meter(left: 100 - min(100, Double(context) / Double(max) * 100))
                }
            }
            if !row.usage.limits.isEmpty && accounts[.codex]?.limits.isEmpty != false {
                Text("Account snapshot").font(.caption).foregroundStyle(.secondary)
                windows(row.usage, cli: row.cli)
            }
        }
    }

    private func compact(_ value: Int) -> String { value.formatted(.number.notation(.compactName)) }

    private func sectionLabel(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase).tracking(0.6)
    }

    /// A thin gauge of what is left: calm while plenty remains, amber then red as it runs out.
    private func meter(left: Double) -> some View {
        let remaining = min(100, max(0, left))
        return GeometryReader { area in
            Capsule().fill(Color.primary.opacity(0.10)).overlay(alignment: .leading) {
                Capsule().fill(remaining < 15 ? Color.red : remaining < 40 ? Color.orange : Color.teal)
                    .frame(width: max(4, area.size.width * remaining / 100))
            }
        }.frame(height: 6).accessibilityHidden(true)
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
            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("Account limits")
                Text("Shared across projects · Default CLI login or MiniMax Coding Plan key")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(providers, id: \.self) { provider in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text(AgentCLI.named(provider.rawValue)?.name ?? provider.rawValue).fontWeight(.medium)
                            Spacer()
                            if request == provider { ProgressView().controlSize(.small) }
                            if let account = accounts[provider], account.limits.isEmpty || failed.contains(provider) {
                                Text(account.limits.isEmpty ? "Unavailable" : "Last known")
                                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.07), in: Capsule())
                            }
                        }
                        if let account = accounts[provider] {
                            windows(account, cli: provider.rawValue)
                            if account.limits.isEmpty {
                                Text("Check your default CLI login and plan, then retry.")
                                    .font(.caption).foregroundStyle(.secondary)
                                if let log = ProjectUsageLog(rawValue: provider.rawValue) {
                                    Button("Copy " + log.command) {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(log.command, forType: .string)
                                    }.controlSize(.small).help("Paste in the running agent to see native usage")
                                }
                            }
                        }
                    }.usageCard()
                }
            }
        }
    }

    private func windows(_ usage: AgentUsage, cli: String) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: max(1, min(3, usage.limits.count))),
                  alignment: .center, spacing: 18) {
            ForEach(usage.limits.indices, id: \.self) { i in
                let w = usage.limits[i]
                let expired = (w.reset ?? .distantFuture) <= Date()
                LimitRing(cli: cli, title: w.title, left: 100 - w.used, reset: expired ? nil : w.reset, expired: expired)
            }
        }
    }
}

/// What is left of one limit window: a ring that fills clockwise, the percentage inside, the
/// window and its reset underneath. Calm teal while plenty remains, amber then red as it runs out.
private struct LimitRing: View {
    let cli: String
    let title: String
    let left: Double
    let reset: Date?
    let expired: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0.0

    private var remaining: Double { min(100, max(0, left)) }
    private var tint: Color { remaining < 15 ? .red : remaining < 40 ? .orange : .teal }

    var body: some View {
        VStack(spacing: 9) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.09), style: StrokeStyle(lineWidth: 7, dash: expired ? [2, 5] : []))
                if !expired {
                    Circle().trim(from: 0, to: max(0.012, shown / 100))
                        .stroke(AngularGradient(colors: [tint.opacity(0.55), tint], center: .center,
                                                startAngle: .degrees(0), endAngle: .degrees(360 * max(0.012, shown / 100))),
                                style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .shadow(color: tint.opacity(0.25), radius: 3)
                }
                AgentLogo(cli: cli, points: 26).opacity(expired ? 0.4 : 1)
            }.frame(width: 70, height: 70)
            VStack(spacing: 2) {
                Text(expired ? "Out of date" : "\(Int(remaining.rounded()))% left")
                    .font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(expired ? .secondary : .primary)
                Text(title).font(.callout).lineLimit(1)
                Text(reset.map { "Resets " + $0.formatted(.relative(presentation: .numeric)) } ?? " ")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            if reduceMotion { shown = remaining } else { withAnimation(.easeOut(duration: 0.7)) { shown = remaining } }
        }
        .onChange(of: remaining) { _, new in
            if reduceMotion { shown = new } else { withAnimation(.easeOut(duration: 0.4)) { shown = new } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((AgentCLI.named(cli)?.name ?? cli) + " " + title)
        .accessibilityValue(expired ? "Out of date" : "\(Int(remaining.rounded())) percent left")
    }
}

private extension View {
    /// A grouped surface: soft fill, generous padding, rounded like the app's other panels.
    func usageCard() -> some View {
        padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
