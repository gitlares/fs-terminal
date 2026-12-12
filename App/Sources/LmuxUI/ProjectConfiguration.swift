import AppKit
import CryptoKit
import LmuxHooks
import SwiftUI

struct ConfigurationItem: Codable, Identifiable, Equatable {
    var name: String
    var kind: String
    var text: String
    var targets: [String]
    var folder: String?
    var id: String { kind + "/" + name }
    var label: String { kind == "permissions" ? "Permissions" : kind == "hooks" ? "Hooks" : name }
}

struct AgentInventory: Decodable, Identifiable {
    let id: String
    let files: [String]
    let drift: [String]
    let missing: [String]
    let unmanaged: [String]
    let servers: [String]?
    let issues: [String]
}

struct ConfigurationChange: Decodable {
    let path: String
    let action: String
    let agents: String
    let preview: String
}

struct ConfigurationResult: Decodable {
    var error: String?
    var configured: Bool?
    var changed: Bool?
    var backup: Bool?
    var revision: String?
    var token: String?
    var items: [ConfigurationItem]?
    var targets: [String]?
    var observers: [String]?
    var agents: [AgentInventory]?
    var changes: [ConfigurationChange]?
    var warnings: [String]?
    var notices: [String]?
}

struct ConfigurationRequest: Encodable {
    var action: String
    var project: String
    var tools = ""
    var state = ""
    var revision: String?
    var confirm: String?
    var items: [ConfigurationItem] = []
    var targets: [String] = []
    var from: [String] = []
    var file: String?
    var launch: Bool?
    var observers: [String]?
}

struct ConfigurationFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// The adapter is installed privately, only on request. No shell, project PATH, project
/// package manager configuration or user-provided arguments are used to run the synchronizer.
struct RulesyncAdapter: Sendable {
    let state: URL
    var resources: URL { Bundle.main.resourceURL!.appendingPathComponent("ProjectConfiguration") }
    var tools: URL { state.appendingPathComponent("rulesync-47-8-v1") }
    var installed: Bool { FileManager.default.fileExists(atPath: tools.appendingPathComponent("ready").path) }
    static let names = ["claude":"claudecode","codex":"codexcli","gemini":"geminicli","agy":"antigravity-cli",
                        "copilot":"copilotcli","cursor-agent":"cursor","opencode":"opencode","qwen":"qwencode","kimi":"kimi-code"]
    static var targets: [String] { AgentCLI.catalog.compactMap { names[$0.command] } }
    static func active(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path + "/.rulesync/fs-terminal.json")
    }

    // Stat only the configured paths. No agent, Node, skill content or project traversal.
    func matchesSnapshot(_ path: String) async -> Bool {
        await Task.detached(priority:.userInitiated) {
            guard let resolved = realpath(path,nil) else { return false }
            defer { free(resolved) }
            let root = String(cString:resolved)
            let key = SHA256.hash(data:Data(root.utf8)).map { String(format:"%02x",$0) }.joined()
            let dir = state.appendingPathComponent("ProjectBackups/\(key)")
            guard !FileManager.default.fileExists(atPath:dir.appendingPathComponent("writing").path),
                  let data = try? Data(contentsOf:dir.appendingPathComponent("launch-v1.json")),
                  let stamps = try? JSONDecoder().decode([String:String].self,from:data),
                  stamps[".rulesync/fs-terminal.json"]?.isEmpty == false else { return false }
            for (relative,stamp) in stamps {
                var st = stat()
                if lstat(root + "/" + relative,&st) != 0 {
                    if errno == ENOENT && stamp.isEmpty { continue }
                    return false
                }
                let time = st.st_ctimespec
                let ns = Int64(time.tv_sec) &* 1_000_000_000 &+ Int64(time.tv_nsec)
                if stamp != "\(ns):\(st.st_ino)" { return false }
            }
            return true
        }.value
    }

    private func process(_ program: String, _ args: [String], input: Data? = nil, cwd: URL) throws -> Data {
        let home = NSHomeDirectory()
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.volta/bin",
                    "/opt/homebrew/opt/node@24/bin", "/usr/local/opt/node@24/bin", "/usr/bin", "/bin"]
        guard let bin = dirs.map({ $0 + "/" + program }).first(where: FileManager.default.isExecutableFile) else {
            throw ConfigurationFailure("Install Node.js 22.22 or later and npm to enable project configuration.")
        }
        let p = Process(), out = Pipe(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: bin)
        p.currentDirectoryURL = cwd
        p.arguments = args
        p.environment = ["PATH": dirs.joined(separator: ":"), "HOME": home, "LANG":"en_US.UTF-8",
                         "npm_config_userconfig":"/dev/null","npm_config_cache":cwd.appendingPathComponent("npm-cache").path]
        p.standardOutput = out
        p.standardInput = pipe
        p.standardError = FileHandle.nullDevice
        try p.run()
        let timeout = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 300, execute: timeout)
        defer { timeout.cancel() }
        if let input { try pipe.fileHandleForWriting.write(contentsOf: input) }
        try pipe.fileHandleForWriting.close()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw ConfigurationFailure("Could not run \(program). Check Node.js ≥22.22 and the adapter installation.")
        }
        return data
    }

    func install() async throws {
        try await Task.detached(priority: .utility) {
            let fm = FileManager.default
            try fm.createDirectory(at: state, withIntermediateDirectories: true, attributes: [.posixPermissions:0o700])
            let tmp = state.appendingPathComponent(UUID().uuidString)
            try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: tmp) }
            for f in ["package.json","package-lock.json"] {
                try fm.copyItem(at: resources.appendingPathComponent(f), to: tmp.appendingPathComponent(f))
            }
            _ = try process("npm", ["ci","--ignore-scripts","--no-fund","--no-audit","--no-bin-links"], cwd: tmp)
            try? fm.removeItem(at:tmp.appendingPathComponent("npm-cache"))
            _ = try process("node", [resources.appendingPathComponent("prepare.cjs").path], cwd: tmp)
            try Data().write(to: tmp.appendingPathComponent("ready"))
            if !installed { try fm.moveItem(at: tmp, to: tools) }
        }.value
    }

    func run(_ request: ConfigurationRequest) async throws -> ConfigurationResult {
        try await Task.detached(priority: .userInitiated) {
            var q = request
            q.tools = tools.path
            q.state = state.appendingPathComponent("ProjectBackups").path
            let data = try process("node", [resources.appendingPathComponent("bridge.cjs").path],
                                   input: JSONEncoder().encode(q), cwd: resources)
            let result = try JSONDecoder().decode(ConfigurationResult.self, from: data)
            if let error = result.error { throw ConfigurationFailure(error) }
            return result
        }.value
    }
}

struct ProjectPlan {
    let request: ConfigurationRequest
    let result: ConfigurationResult
}

@MainActor @Observable
final class ProjectConfigurationModel {
    let controller: LmuxController
    let project: Project
    let adapter: RulesyncAdapter
    var ready: Bool
    var snapshot = ConfigurationResult()
    var items: [ConfigurationItem] = []
    var targets: [String] = []
    var current: String?
    var section = "rules"
    var message = ""
    var busy = false
    var dirty = false
    var plans: [ProjectPlan] = []
    var reviewing = false
    var importNotes: [String] = []
    var inventoryOpen = false
    var observers: [String] = []
    var sessionHooks: [String:String] = [:]
    var afterSync: [@MainActor (Bool) -> Void] = []
    var enabled: [String] { targets.filter { RulesyncAdapter.targets.contains($0) } }
    var running: Bool { controller.model.workspaces.contains { $0.projectID == project.id && $0.panes.contains { $0.agentName != nil } } }
    var visible: [ConfigurationItem] { items.filter { section == "rules" ? ["rules","hooks","permissions"].contains($0.kind) : $0.kind == section } }

    init(_ controller: LmuxController, _ project: Project) {
        self.controller = controller
        self.project = project
        adapter = RulesyncAdapter(state: controller.paths.stateDir)
        ready = adapter.installed
    }

    func perform(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        message = ""
        Task {
            defer { busy = false }
            do { try await work() } catch { message = error.localizedDescription }
        }
    }

    func reload() async throws {
        let data = try await adapter.run(.init(action: ready ? "scan":"status", project: project.path))
        sessionHooks["claudecode"] = HooksSetup.isInstalled(settingsPath:HooksSetup.settingsPath()) ? "Installed":"Not fully installed"
        switch CodexHookInstaller.trust(hooksPath:CodexHookInstaller.defaultHooksPath(),configPath:CodexHookInstaller.configPath()) {
        case .trusted: sessionHooks["codexcli"] = "Trusted"
        case .needsReview: sessionHooks["codexcli"] = "Review in Codex"
        case .notInstalled: sessionHooks["codexcli"] = "Not installed"
        }
        snapshot = data
        items = data.items ?? []
        targets = data.targets ?? []
        observers = data.observers ?? []
        if data.configured != true {
            targets = AgentCLI.catalog.filter { cli in
                cli.binaries.contains { controller.model.installedCommands?.contains($0) == true }
            }.compactMap { RulesyncAdapter.names[$0.command] }
            if targets.isEmpty { targets = ["claudecode","codexcli","geminicli"] }
        }
        inventoryOpen = data.configured != true || data.agents?.contains(where: { !$0.drift.isEmpty }) == true
        dirty = false
        importNotes = []
        current = visible.first?.id
    }

    func load(from: [String] = [], file: String? = nil) {
        perform {
            var req = ConfigurationRequest(action: file == nil ? "import":self.section == "mcp" ? "mcp":"skill", project: self.project.path)
            req.revision = self.snapshot.revision
            req.targets = self.enabled
            req.from = from
            req.file = file
            let data = try await self.adapter.run(req)
            self.items = data.items ?? []
            self.targets = Array(Set(self.targets + (data.targets ?? []))).sorted()
            self.importNotes = (data.warnings ?? []) + (data.notices ?? [])
            self.message = self.importNotes.joined(separator: "\n")
            self.dirty = true
            self.current = self.visible.first?.id
        }
    }

    func preview(restore: Bool = false, global: (String,Bool)? = nil) {
        perform {
            var requests: [ConfigurationRequest] = []
            if let (name,on) = global {
                for p in self.controller.model.projects where RulesyncAdapter.active(p.path) {
                    let info = try await self.adapter.run(.init(action:"scan",project:p.path))
                    var rows = info.items ?? []
                    if let i = rows.firstIndex(where: { $0.kind == "skills" && $0.name == name }) {
                        rows[i].targets = on ? RulesyncAdapter.targets : []
                    } else if on, var row = self.items.first(where: { $0.kind == "skills" && $0.name == name }) {
                        row.folder = self.project.path + "/.rulesync/skills/" + name
                        row.targets = RulesyncAdapter.targets
                        rows.append(row)
                    } else { continue }
                    requests.append(.init(action:"preview",project:p.path,revision:info.revision,items:rows,targets:info.targets ?? []))
                }
            } else {
                requests = [.init(action:restore ? "restore":"preview",project:self.project.path,
                                  revision:self.snapshot.revision,items:self.items,targets:self.enabled,observers:self.observers)]
            }
            var previews:[ProjectPlan] = []
            for req in requests {
                let plan = try await self.adapter.run(req)
                previews.append(ProjectPlan(request:req,result:plan))
            }
            self.plans = previews
            self.reviewing = !previews.isEmpty
            if previews.isEmpty { self.message = "No managed projects have this skill." }
        }
    }

    func apply() {
        reviewing = false
        let batch = plans
        plans = []
        perform {
            var completed:[String] = []
            for plan in batch where plan.result.token != nil {
                var req = plan.request
                req.confirm = plan.result.token
                do { _ = try await self.adapter.run(req) }
                catch { throw ConfigurationFailure("Stopped at \(req.project). Completed \(completed.count) projects. " + error.localizedDescription) }
                completed.append(req.project)
            }
            try await self.reload()
            if completed.contains(self.project.path) && batch.first?.request.action != "restore" {
                let launches = self.afterSync
                self.afterSync.removeAll()
                for launch in launches { launch(true) }
            }
            self.message = "Updated \(completed.count) project(s). Restart open agent sessions to reload native settings."
        }
    }

    func create(_ kind: String) {
        let prompt = NSAlert()
        prompt.messageText = kind == "skills" ? "New skill" : kind == "mcp" ? "New MCP server" : "New instruction"
        let field = NSTextField(frame:NSRect(x:0,y:0,width:300,height:24))
        field.placeholderString = kind == "skills" ? "review-changes" : kind == "rules" ? "project" : "docs"
        var name = kind
        if kind != "permissions" && kind != "hooks" {
            prompt.accessoryView = field
            prompt.addButton(withTitle:"Create")
            prompt.addButton(withTitle:"Cancel")
            prompt.window.initialFirstResponder = field
            guard prompt.runModal() == .alertFirstButtonReturn else { return }
            name = field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        }
        guard !name.isEmpty && !items.contains(where: { $0.name == name && $0.kind == kind }) else {
            message = "Choose a unique name."
            return
        }
        let body: String
        switch kind {
        case "skills": body = "---\nname: \(name)\ndescription: \n---\n\n"
        case "mcp": body = "{\n  \"type\": \"stdio\",\n  \"command\": \"\",\n  \"args\": [],\n  \"env\": {}\n}"
        case "hooks": body = "{\n  \"version\": 1,\n  \"hooks\": {\n    \"postToolUse\": []\n  }\n}"
        case "permissions": body = "{\n  \"permission\": {\n    \"bash\": { \"git push\": \"deny\" }\n  }\n}"
        default: body = "---\nroot: \(items.contains { $0.kind == "rules" } ? "false":"true")\n---\n\n"
        }
        let row = ConfigurationItem(name:name,kind:kind,text:body,targets:RulesyncAdapter.targets)
        items.append(row)
        current = row.id
        dirty = true
    }
}


struct ProjectConfigurationView: View {
    @Bindable var model: ProjectConfigurationModel
    @State private var deleting = false
    @State private var showFiles: String?
    @State private var confirmReload = false
    @State private var acknowledged = false

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Image(systemName:"folder").foregroundStyle(.secondary)
                Text(model.project.name).font(.title2.bold())
                Text(model.snapshot.configured == true ? "Managed" : "Not enabled").foregroundStyle(.secondary)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                Button("Refresh",systemImage:"arrow.clockwise") {
                    if model.dirty { confirmReload = true } else { refresh() }
                }.labelStyle(.iconOnly).help("Scan native files and installed agents again")
            }
            if !model.ready {
                HStack {
                    Text("Install the private Rulesync adapter once. Requires Node.js 22.22+ and npm. No background service.")
                    Spacer()
                    Button("Set Up Rulesync") {
                        model.perform {
                            try await model.adapter.install()
                            model.ready = true
                            try await model.reload()
                        }
                    }.buttonStyle(.borderedProminent)
                }
            }
            DisclosureGroup(isExpanded:$model.inventoryOpen) {
                ScrollView {
                    VStack(alignment:.leading,spacing:5) {
                        ForEach(AgentCLI.catalog,id:\.command) { cli in agentRow(cli) }
                    }.padding(.trailing,8)
                }.frame(maxHeight:190)
            } label: {
                let drift = model.snapshot.agents?.filter { !$0.drift.isEmpty }.count ?? 0
                Text("Agents · \(model.enabled.count) selected").fontWeight(.medium)
                if drift > 0 { Text("\(drift) with changes").foregroundStyle(.orange) }
                if model.snapshot.changed == true { Text("Source changed").foregroundStyle(.orange) }
                Spacer()
                Button("All") { model.targets = RulesyncAdapter.targets; model.dirty = true }
                Button("None") { model.targets = []; model.dirty = true }
            }
            Divider()
            Picker("Section",selection:$model.section) {
                Text("Rules & Guardrails").tag("rules")
                Text("Skills").tag("skills")
                Text("MCP").tag("mcp")
            }.pickerStyle(.segmented).labelsHidden()
                .onChange(of:model.section) { _,_ in model.current = model.visible.first?.id }
            HStack(spacing:14) {
                VStack(alignment:.leading) {
                    List(selection:$model.current) {
                        ForEach(model.visible) { row in
                            HStack {
                                Image(systemName:row.kind == "rules" ? "doc.text" : row.kind == "skills" ? "book.closed" : row.kind == "mcp" ? "network" : "shield")
                                Text(row.label).lineLimit(1)
                                Spacer()
                                Text("\(Set(row.targets).intersection(model.enabled).count)").foregroundStyle(.secondary)
                            }.tag(row.id)
                        }
                    }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius:7))
                    HStack {
                        if model.section == "rules" {
                            Menu("Add") {
                                Button("Instruction") { model.create("rules") }
                                Button("Permissions") { model.create("permissions") }
                                Button("Hooks") { model.create("hooks") }
                            }.fixedSize()
                        } else {
                            Button("Add",systemImage:"plus") { model.create(model.section) }
                        }
                        if model.section != "rules" {
                            Button("Import…") {
                                let picker = NSOpenPanel()
                                picker.canChooseDirectories = model.section == "skills"
                                picker.canChooseFiles = true
                                picker.message = model.section == "mcp" ? "Choose MCP JSON or a Codex config.toml." : "Choose SKILL.md or the folder containing it. Resources are included."
                                if picker.runModal() == .OK, let path = picker.url?.path { model.load(file:path) }
                            }.disabled(model.dirty).help("Save pending edits before importing.")
                        }
                        Spacer()
                        Button("Delete",systemImage:"trash") { deleting = true }.labelStyle(.iconOnly).disabled(model.current == nil)
                    }
                }.frame(width:208)
                Divider()
                if let index = model.items.firstIndex(where: { $0.id == model.current }) {
                    editor(index)
                } else {
                    ContentUnavailableView("No item selected",systemImage:"sidebar.left",
                        description:Text("Choose an item, add one or import existing native configuration."))
                }
            }.disabled(!model.ready || model.snapshot.revision == nil)
            if !model.message.isEmpty {
                ScrollView { Text(model.message).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
                    .frame(maxHeight:56)
            }
            Divider()
            HStack {
                Menu("Import Native…") {
                    Button("All detected") {
                        model.load(from:model.snapshot.agents?.filter { !$0.files.isEmpty }.map(\.id) ?? [])
                    }
                    ForEach(model.snapshot.agents ?? []) { info in
                        Button(info.id) { model.load(from:[info.id]) }.disabled(info.files.isEmpty)
                    }
                }.fixedSize().disabled(model.dirty)
                Button("Restore…") { model.preview(restore:true) }.disabled(model.snapshot.backup != true || model.dirty)
                Spacer()
                if !model.afterSync.isEmpty { Text("Launch after sync").foregroundStyle(.secondary) }
                if model.dirty { Text("Unsaved changes").foregroundStyle(.secondary) }
                Button(model.snapshot.configured == true ? "Preview & Sync…" : "Preview & Enable…") {
                    model.preview()
                }.buttonStyle(.borderedProminent).keyboardShortcut("s").disabled(model.snapshot.revision == nil)
            }.disabled(!model.ready)
        }
        .padding(20).frame(minWidth:850,minHeight:660)
        .background(Color(nsColor:.windowBackgroundColor))
        .disabled(model.busy)
        .onAppear { refresh() }
        .alert("Discard unsaved changes?",isPresented:$confirmReload) {
            Button("Discard",role:.destructive) { refresh() }
            Button("Cancel",role:.cancel) {}
        }
        .alert("Delete \(model.current ?? "item")?",isPresented:$deleting) {
            Button("Delete",role:.destructive) {
                model.items.removeAll { $0.id == model.current }
                model.current = model.visible.first?.id
                model.dirty = true
            }
            Button("Cancel",role:.cancel) {}
        } message: { Text("Changes take effect only after you confirm the preview.") }
        .sheet(isPresented:$model.reviewing,onDismiss: { acknowledged = false }) { review }
    }

    private func refresh() {
        model.controller.refreshInstalledAgents(force:true)
        model.perform { try await model.reload() }
    }

    private func agentRow(_ cli: AgentCLI) -> some View {
        let id = RulesyncAdapter.names[cli.command] ?? ""
        let info = model.snapshot.agents?.first { $0.id == id }
        let installed = cli.binaries.contains { model.controller.model.installedCommands?.contains($0) == true }
        let drift = info?.drift ?? []
        let files = info?.files ?? []
        let issues = info?.issues ?? []
        let unmanaged = info?.unmanaged ?? []
        let state = !drift.isEmpty ? "Changed" : model.snapshot.configured != true ? "Unmanaged" :
            model.snapshot.changed == true || model.dirty ? "Pending" : !model.enabled.contains(id) ? "Off" :
            !issues.isEmpty ? "Review" : !unmanaged.isEmpty ? "Local extras" : "In sync"
        return VStack(alignment:.leading) {
            HStack {
                Toggle(isOn:choice(id,$model.targets)) { HStack { AgentLogo(cli:cli.command); Text(cli.name) } }
                    .frame(width:180,alignment:.leading).disabled(id.isEmpty)
                Text(installed ? "Installed":"Not found").foregroundStyle(.secondary).frame(width:84,alignment:.leading)
                if let hooks = model.sessionHooks[id] {
                    Text("Session hooks · " + hooks).foregroundStyle(.secondary).help("Global FS Terminal integration · Manage in Settings")
                } else if id.isEmpty || id == "kimi-code" {
                    Button(id.isEmpty ? "MiniMax plugin…" : "Kimi hooks…") { offerTemplate(minimax:id.isEmpty) }
                    Text(id.isEmpty ? "No Rulesync adapter":"Global hooks only").foregroundStyle(.secondary)
                } else {
                    Toggle("Activity hooks",isOn:choice(id,$model.observers))
                        .disabled(!model.enabled.contains(id) || !model.ready)
                        .help("Report native session events to this pane. Apply with Preview & Sync.")
                    switch id {
                    case "cursor","antigravity-cli": Text("No permission signal")
                    case "geminicli": Text("Legacy · 8.32")
                    case "opencode": Text("Plugin")
                    default: EmptyView()
                    }
                    if id == "antigravity-cli" { Text("No policy") }
                }
                if !id.isEmpty {
                    Spacer()
                    Text(state).foregroundStyle(drift.isEmpty && issues.isEmpty ? Color.secondary:Color.orange)
                    Button("\(files.count) files") { showFiles = showFiles == id ? nil:id }.disabled(files.isEmpty && drift.isEmpty && issues.isEmpty)
                }
            }
            if !id.isEmpty && showFiles == id {
                if let servers = info?.servers, !servers.isEmpty {
                    Text("MCP · " + servers.sorted().joined(separator:", ")).textSelection(.enabled)
                }
                ForEach(issues,id:\.self) { Text($0).font(.callout).foregroundStyle(.orange) }
                ForEach(Array(Set(files+drift)).sorted(),id:\.self) { p in
                    Text((drift.contains(p) ? "Changed · ":unmanaged.contains(p) ? "Local · ":"") + p).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
        }
    }

    // CLI-owned profile integrations. Offer a snippet, never edit a global profile.
    private func offerTemplate(minimax: Bool) {
        let file = model.adapter.resources.appendingPathComponent(minimax ? "minimax.json":"kimi.toml")
        do {
            let template = try String(contentsOf:file,encoding:.utf8)
            let alert = NSAlert()
            alert.messageText = minimax ? "MiniMax Code activity plugin" : "Kimi activity hooks"
            alert.informativeText = minimax
                ? "Use mcode plugin marketplace list to locate the local plugin directory. Save as fs-terminal/.claude-plugin/plugin.json and enable it in /plugins. Applies to this profile."
                : "Review these entries before adding them to ~/.kimi/config.toml. They apply to all projects in this profile."
            let scroll = NSScrollView(frame:NSRect(x:0,y:0,width:460,height:220))
            let text = NSTextView(frame:scroll.bounds)
            text.isEditable = false
            text.font = .monospacedSystemFont(ofSize:11,weight:.regular)
            text.string = template
            scroll.hasVerticalScroller = true
            scroll.documentView = text
            alert.accessoryView = scroll
            alert.addButton(withTitle:"Copy")
            alert.addButton(withTitle:"Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(template,forType:.string)
            }
        } catch { model.message = error.localizedDescription }
    }

    private func choice(_ id: String, _ array: Binding<[String]>) -> Binding<Bool> {
        Binding(get:{ array.wrappedValue.contains(id) },set:{ on in
            array.wrappedValue.removeAll { $0 == id }
            if on { array.wrappedValue.append(id) }
            model.dirty = true
        })
    }

    private func editor(_ index: Int) -> some View {
        let row = model.items[index]
        let binding = $model.items[index]
        let content = Binding<String>(get: { model.items.first(where: { $0.id == row.id })?.text ?? row.text }, set: { text in
            guard let i = model.items.firstIndex(where: { $0.id == row.id }), model.items[i].text != text else { return }
            model.items[i].text = text
            model.dirty = true
        })
        return VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(row.label).font(.headline)
                Spacer()
                if row.kind == "skills" {
                    Menu("All managed projects…") {
                        Button("Enable in all managed projects…") { model.preview(global:(row.name,true)) }
                        Button("Disable wherever installed…") { model.preview(global:(row.name,false)) }
                    }.fixedSize().disabled(model.dirty || model.snapshot.configured != true)
                }
                Button("All agents") { binding.targets.wrappedValue = RulesyncAdapter.targets; model.dirty = true }
                Button("Off") { binding.targets.wrappedValue = []; model.dirty = true }
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:140),alignment:.leading)],alignment:.leading) {
                ForEach(AgentCLI.catalog,id:\.command) { cli in
                    if let id = RulesyncAdapter.names[cli.command] {
                        Toggle(cli.name,isOn:choice(id,binding.targets))
                            .disabled(!model.enabled.contains(id) || model.snapshot.agents?.first(where:{$0.id == id})?.missing.contains(row.kind) == true)
                    }
                }
            }
            if row.kind == "mcp" {
                MCPFields(text:content).id(row.id)
            } else {
                Text(row.kind == "rules" ? "Markdown instructions guide the model. They do not enforce permissions."
                     : row.kind == "skills" ? "SKILL.md · Loaded on demand. Import a folder to include scripts and references."
                     : "Native guardrail · Review the generated policy. Hook commands run with your account.")
                    .font(.callout).foregroundStyle(.secondary)
                if row.kind == "skills" || row.kind == "rules" {
                    InstructionFields(text:content,skill:row.kind == "skills")
                } else {
                    TextEditor(text:content).font(.system(.body,design:.monospaced))
                }
            }
        }.id(row.id)
    }

    private var review: some View {
        let caution = !model.importNotes.isEmpty || model.plans.contains { !($0.result.warnings ?? []).isEmpty }
        return VStack(alignment:.leading,spacing:12) {
            Text("Review project changes").font(.title2.bold())
            Text("Only the listed files will change. Check hooks, permissions and server commands before applying. Backups stay on this Mac.")
            ScrollView {
                VStack(alignment:.leading,spacing:7) {
                    ForEach(model.importNotes,id:\.self) { Text($0).foregroundStyle(.orange) }
                    ForEach(model.plans.indices,id:\.self) { index in
                        let plan = model.plans[index]
                        Text(plan.request.project).font(.headline)
                        ForEach(plan.result.warnings ?? [],id:\.self) { Text($0).foregroundStyle(.orange) }
                        ForEach(plan.result.notices ?? [],id:\.self) { Text($0).foregroundStyle(.secondary) }
                        ForEach(plan.result.changes ?? [],id:\.path) { change in
                            DisclosureGroup {
                                Text(change.preview.isEmpty ? "Content hidden for privacy or binary data." : change.preview)
                                    .font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                            } label: {
                                Text(change.action).frame(width:64,alignment:.leading)
                                Text(change.path).lineLimit(2)
                                Spacer()
                                Text(change.agents).foregroundStyle(.secondary)
                            }
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            if caution { Toggle("I reviewed the conflicts and compatibility warnings.",isOn:$acknowledged) }
            if model.running { Text("Restart running agents after syncing to pick up changes.").foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Cancel") { model.reviewing = false; model.plans = [] }.keyboardShortcut(.cancelAction)
                Button(model.plans.first?.request.action == "restore" ? "Restore backup":"Save & Sync") { model.apply() }
                    .disabled((caution && !acknowledged) || !model.plans.contains { $0.result.token != nil }).buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width:740,height:520)
    }
}

private struct MCPFields: View {
    @Binding var text: String
    @State private var advanced = false
    var values: [String:Any] { (try? JSONSerialization.jsonObject(with:Data(text.utf8))) as? [String:Any] ?? [:] }
    func update(_ body:(inout [String:Any])->Void) {
        var object = values
        body(&object)
        if let data = try? JSONSerialization.data(withJSONObject:object,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]) {
            text = String(decoding:data,as:UTF8.self)
        }
    }
    func field(_ key:String) -> Binding<String> {
        Binding(get:{ values[key] as? String ?? "" },set:{ value in update { $0[key] = value } })
    }
    var body: some View {
        let http = values["url"] != nil || values["type"] as? String == "http"
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Picker("Transport",selection:Binding(get:{http},set:{ value in
                    update { obj in
                        obj["type"] = value ? "http":"stdio"
                        obj[value ? "command":"url"] = nil
                        obj[value ? "url":"command"] = ""
                        if value { obj["args"] = nil; obj["env"] = nil }
                    }
                })) { Text("stdio").tag(false); Text("HTTP").tag(true) }.fixedSize().disabled(advanced)
                Spacer()
                Toggle("JSON",isOn:$advanced).toggleStyle(.switch)
            }
            Text("Use native login or environment references. Never paste a token or password.").font(.callout)
            if advanced { TextEditor(text:$text).font(.system(.body,design:.monospaced)) }
            else {
                TextField(http ? "https://example.com/mcp":"Command",text:field(http ? "url":"command"))
                if !http {
                    TextField("Arguments · one per line",text:Binding(get:{ (values["args"] as? [String] ?? []).joined(separator:"\n") },set:{ s in
                        update { $0["args"] = s.isEmpty ? [] : s.components(separatedBy:"\n") }
                    }),axis:.vertical).lineLimit(2...5)
                }
                Text("Use JSON for environment variables and native options, e.g. \"env\": { \"REGION\": \"${REGION}\" }").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
        }
    }
}


@MainActor
private final class ProjectConfigurationWindow: NSWindowController, NSWindowDelegate {
    private static var windows: [String:ProjectConfigurationWindow] = [:]
    let settings: ProjectConfigurationModel

    static func present(_ controller: LmuxController, _ project: Project, then: (@MainActor (Bool) -> Void)? = nil) {
        let w = windows[project.id] ?? ProjectConfigurationWindow(controller,project)
        if let then { w.settings.afterSync.append(then) }
        windows[project.id] = w
        w.showWindow(nil)
        w.window?.makeKeyAndOrderFront(nil)
    }

    init(_ controller: LmuxController, _ project: Project) {
        settings = ProjectConfigurationModel(controller,project)
        let w = NSWindow(contentRect:NSRect(x:0,y:0,width:960,height:760),
                         styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        super.init(window:w)
        w.title = "Project Configuration"
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentView = NSHostingView(rootView:ProjectConfigurationView(model:settings))
        w.contentMinSize = NSSize(width:850,height:660)
        w.center()
    }
    required init?(coder:NSCoder) { fatalError() }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        if settings.busy { return false }
        if !settings.dirty { return true }
        let alert = NSAlert()
        alert.messageText = "Discard unsaved project changes?"
        alert.addButton(withTitle:"Keep Editing")
        alert.addButton(withTitle:"Discard")
        return alert.runModal() == .alertSecondButtonReturn
    }
    func windowWillClose(_ notification:Notification) {
        for callback in settings.afterSync { callback(false) }
        settings.afterSync.removeAll()
        Self.windows[settings.project.id] = nil
    }
}

extension LmuxController {
    func configureProject(_ project:Project) {
        ProjectConfigurationWindow.present(self,project)
    }

    func prepareProject(_ project:Project, launch:@escaping @MainActor (Bool) -> Void) {
        guard RulesyncAdapter.active(project.path) else { launch(true); return }
        launchChecks[project.id,default:[]].append(launch)
        guard launchChecks[project.id]?.count == 1 else { return }
        let finish: @MainActor (Bool) -> Void = { [weak self] proceed in
            guard let self else { return }
            let valid = self.model.projects.contains { $0 === project }
            for callback in self.launchChecks.removeValue(forKey:project.id) ?? [] { callback(proceed && valid) }
        }
        Task {
            let adapter = RulesyncAdapter(state:paths.stateDir)
            let note:String
            do {
                if await adapter.matchesSnapshot(project.path) { finish(true); return }
                let info = try await adapter.run(.init(action:"status",project:project.path,launch:true))
                guard model.projects.contains(where: { $0 === project }) else { finish(false); return }
                if info.changed != true && info.agents?.contains(where: { !$0.drift.isEmpty }) != true {
                    finish(true)
                    return
                }
                note = "The shared configuration or native agent files changed. Review and sync before opening a new session."
            } catch { note = error.localizedDescription }
            guard !headless else { finish(false); return }
            let alert = NSAlert()
            alert.messageText = "Review \(project.name) configuration?"
            alert.informativeText = note
            alert.addButton(withTitle:"Review Changes")
            alert.addButton(withTitle:"Launch Without Sync")
            alert.addButton(withTitle:"Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn: ProjectConfigurationWindow.present(self,project,then:finish)
            case .alertSecondButtonReturn: finish(true)
            default: finish(false)
            }
        }
    }
}


/// Only edit simple, single-line skill descriptions inline. Keep complex YAML verbatim.
private struct InstructionFields: View {
    @Binding var text: String
    let skill: Bool
    @State private var source = false
    private var boundary: Range<String.Index>? {
        text.hasPrefix("---\n") ? text.range(of:"\n---\n") : nil
    }
    private var descriptionLine: Range<String.Index>? {
        guard skill, let end = boundary else { return nil }
        let header = text[..<end.lowerBound]
        guard let line = header.range(of:"(?m)^description:[ \\t]*[^\\n]*$",options:.regularExpression) else { return nil }
        let value = header[line].dropFirst(12).trimmingCharacters(in:.whitespaces)
        return value.hasPrefix(">") || value.hasPrefix("|") || value.contains(" #") ? nil:line
    }
    private var description: Binding<String> {
        Binding(get:{
            guard let line = descriptionLine else { return "" }
            let raw = text[line].dropFirst(12).trimmingCharacters(in:.whitespaces)
            return (try? JSONDecoder().decode(String.self,from:Data(raw.utf8))) ?? raw
        },set:{ newValue in
            guard let line = descriptionLine, let quoted = try? JSONEncoder().encode(newValue) else { return }
            text.replaceSubrange(line,with:"description: " + String(decoding:quoted,as:UTF8.self))
        })
    }
    private var content: Binding<String> {
        Binding(get:{
            if source || boundary == nil { return text }
            return String(text[boundary!.upperBound...])
        },set:{ value in
            if source || boundary == nil { text = value }
            else { text = String(text[..<boundary!.upperBound]) + value }
        })
    }
    var body: some View {
        HStack {
            if descriptionLine != nil && !source {
                TextField("When should this skill be used?",text:description)
            } else {
                Text(skill ? "SKILL.md":"Instructions").foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Source",isOn:$source).toggleStyle(.switch).controlSize(.small)
        }
        TextEditor(text:content)
            .font(source ? .system(.body,design:.monospaced):.body)
            .padding(6).background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:6))
            .overlay { RoundedRectangle(cornerRadius:6).stroke(Color.secondary.opacity(0.25)) }
    }
}
