// FS Terminal: agents in different terminals talking to each other (`agent_message`, the
// terminal_send / terminal_ask MCP tools). One message is pasted whole (several lines stay one
// prompt) and Return pressed once; the answer is the receiving agent's reply (its hooks, or
// codex's session file), else what its screen shows once it has been quiet for a moment.

import Foundation
import LmuxTerminal

/// Why a terminal reference didn't resolve, in words for the asking agent.
struct TerminalRefError: Error { let message: String }

extension LmuxController {
    /// The CLI a pane runs, as the user would call it: claude/codex from their hooks, else the
    /// catalog binary in the foreground (gemini, opencode, …). nil: a shell or anything else.
    func agentCLI(_ p: Pane) -> String? {
        if let a = p.agentName { return a }
        let fg = p.surface.foregroundPID
        guard fg > 0, let pid = ClaudeProcess.representative(ofGroup: fg) else { return nil }
        return Self.agentCommand(of: pid)
    }

    /// Loose terminals have no common project. A pane always sees itself.
    func sameTerminalProject(_ caller: Pane, _ target: Pane) -> Bool {
        if caller === target { return true }
        guard let id = caller.workspace?.projectID, model.project(id) != nil else { return false }
        return target.workspace?.projectID == id
    }

    func terminalWorkspaces(for caller: Pane) -> [Workspace] {
        guard let ws = caller.workspace else { return [] }
        guard let id = ws.projectID, model.project(id) != nil else { return [ws] }
        return model.workspaces.filter { $0.projectID == id }
    }

    /// Include numbered sessions in the sidebar's agent groups.
    func terminalNames(_ scope: [Workspace]) -> [String:String] {
        var names: [String:String] = [:]
        for group in model.cliGroups(scope) {
            for (index, ws) in group.members.enumerated() {
                let nested = ws.projectID != nil && group.members.count > 1
                names[ws.id] = ws.projectID == nil && ws.primary?.sessionModel == nil
                    ? ws.title : ws.sidebarTitle(nestedAt: nested ? index : nil)
            }
        }
        return names
    }

    func terminalNameKey(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    func resolveTerminal(_ ref: String, caller: Pane?) -> Result<Pane, TerminalRefError> {
        guard let caller else { return .failure(TerminalRefError(message: "Use a terminal inside FS Terminal.")) }
        let want = terminalNameKey(ref)
        guard !want.isEmpty else { return .failure(TerminalRefError(message: "Choose a terminal from terminals_list.")) }
        let scope = terminalWorkspaces(for: caller)
        let panes = scope.flatMap(\.panes).filter { !$0.sleeping && sameTerminalProject(caller, $0) }
        if let p = panes.first(where: { $0.id == ref }) { return .success(p) }
        let names = terminalNames(scope)
        let others = panes.filter { $0 !== caller }
        var hits = others.filter { p in
            guard let name = p.workspace?.customTitle else { return false }
            return terminalNameKey(name) == want
        }
        if hits.isEmpty {
            hits = others.filter { p in
                guard let ws = p.workspace else { return false }
                return [names[ws.id] ?? "", ws.title, p.headerTitle].contains { terminalNameKey($0) == want }
            }
        }
        if hits.isEmpty { hits = others.filter { terminalNameKey(agentCLI($0) ?? "") == want } }
        switch hits.count {
        case 1: return .success(hits[0])
        case 0: return .failure(TerminalRefError(message: "No matching terminal in this project. Use terminals_list."))
        default:
            let choices = hits.map { p in "\(names[p.workspace?.id ?? ""] ?? p.headerTitle) (\(p.id))" }
            return .failure(TerminalRefError(message: "Multiple matches in this project. Use an ID from " + choices.joined(separator: ", ")))
        }
    }

    /// A terminal can move or close while the other agent is working.
    func scopedReply(from caller: Pane, to target: Pane, reply: @escaping ([String:Any]) -> Void) -> ([String:Any]) -> Void {
        let projectID = caller.workspace?.projectID
        let pending = NSObject()
        caller.pendingReplies.add(pending)
        target.pendingReplies.add(pending)
        return { [weak self, weak caller, weak target, pending] answer in
            caller?.pendingReplies.remove(pending)
            target?.pendingReplies.remove(pending)
            guard let self, let caller, let target, self.pane(id: caller.id) === caller,
                  caller.workspace?.projectID == projectID, self.pane(id: target.id) === target,
                  self.sameTerminalProject(caller, target),
                  caller === target || self.allowCrossPaneSend else {
                reply(["ok": false, "error": "Terminal unavailable in this project."])
                return
            }
            reply(answer)
        }
    }

    /// `{"cmd":"agent_message","pane":"codex","text":"…","wait":true}`: types the message in that
    /// terminal as one prompt; with wait, answers once its agent has finished that turn.
    func startAgentMessage(_ req: [String: Any], reply: @escaping ([String: Any]) -> Void) -> () -> Void {
        let token = req["token"] as? String
        let caller = callerPane(token: token, peerPID: req["_peerpid"] as? Int)
        guard let ref = req["pane"] as? String, let text = req["text"] as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            reply(["ok": false, "error": "pane and text are required"]); return {}
        }
        guard let caller else {
            reply(["ok": false, "error": "messages between agents only go from inside FS Terminal"]); return {}
        }
        let p: Pane
        switch resolveTerminal(ref, caller: caller) {
        case .success(let found): p = found
        case .failure(let why): reply(["ok": false, "error": why.message]); return {}
        }
        guard p !== caller else { reply(["ok": false, "error": "that is your own terminal"]); return {} }
        guard allowCrossPaneSend else {
            reply(["ok": false, "error": "agents can't talk to other terminals: the user can turn on "
                   + "Settings → Agents can talk to each other"]); return {}
        }
        guard !p.surface.inputHeld else { reply(["ok": false, "error": "that terminal is busy; try again in a moment"]); return {} }
        // A question or a dialog waits for the user: an agent's message (and its Return) must
        // never answer it, least of all a permission or folder-trust prompt.
        if p.display.stateName == "needs input" || Self.showsDialog(screenTail(p, rows: 30)) {
            reply(["ok": false, "needsUser": true, "pane": p.id,
                   "error": "\(agentCLI(p) ?? "that terminal") is waiting for the user (a question, a permission or a trust "
                   + "prompt): nothing was typed. Ask the user to answer it there, then try again"])
            return {}
        }
        // A working agent would answer its current task first, and that answer would look like
        // this one's. Two agents asking each other at once end here too, instead of waiting forever.
        if p.display.stateName == "running" {
            reply(["ok": false, "busy": true, "pane": p.id,
                   "error": "\(agentCLI(p) ?? "that terminal") is working on something else: terminal_wait on \(p.id), then ask again"])
            return {}
        }
        let from = agentCLI(caller) ?? "an agent"
        let place = caller.workspace.map { " in \"\($0.title)\"" } ?? ""
        let wait = req["wait"] as? Bool ?? false
        let tag = "[from \(from)\(place) via FS Terminal #\(String(UUID().uuidString.prefix(8)).lowercased())\(wait ? "; your reply goes back to it" : "")]"
        let message = "\(text)\n\n\(tag)"
        sentMessageTag[p.id] = String(tag.split(separator: "#")[1].prefix(8))
        let sentAt = Date()
        p.idleSample = nil
        p.lastSentAt = sentAt
        if p.needsInput, p.programApp != nil { p.programAnswered = true }
        let projectID = caller.workspace?.projectID
        p.surface.pasteText(message)
        // Return on its own, a moment later: a TUI that times keys (paste bursts) takes it as Enter.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak caller, weak p] in
            MainActor.assumeIsolated {
                guard let self, let caller, let p, self.allowCrossPaneSend,
                      caller.workspace?.projectID == projectID, self.sameTerminalProject(caller, p),
                      self.pane(id: caller.id) === caller, self.pane(id: p.id) === p else { return }
                p.surface.sendText("\r")
            }
        }
        guard wait else { reply(["ok": true, "pane": p.id, "agent": agentCLI(p) ?? ""]); return {} }
        return watchTurn(p, sentAt: sentAt, reply: scopedReply(from: caller, to: p, reply: reply))
    }

    /// `{"cmd":"agent_wait","pane":"codex"}`: the answer to the last message typed there, now if
    /// that turn is over, else once it is (terminal_wait).
    func startAgentWait(_ req: [String: Any], reply: @escaping ([String: Any]) -> Void) -> () -> Void {
        let caller = callerPane(token: req["token"] as? String, peerPID: req["_peerpid"] as? Int)
        let p: Pane
        switch resolveTerminal(req["pane"] as? String ?? "", caller: caller) {
        case .success(let found): p = found
        case .failure(let why): reply(["ok": false, "error": why.message]); return {}
        }
        guard let caller, caller === p || allowCrossPaneSend else {
            reply(["ok": false, "error": "Enable Agents can talk to each other in Settings."])
            return {}
        }
        let reply = scopedReply(from: caller, to: p, reply: reply)
        let sentAt = p.lastSentAt ?? .distantPast
        let state = p.display.stateName
        if state == "needs input" { finishAnswer(waitAnswer(p.id), pane: p, sentAt: sentAt, reply: reply); return {} }
        if state != "running" {
            let over = (p.runsClaude && self.reply(p) != nil)
                || (agentCLI(p) == "codex" && codexAnswer(p, since: sentAt) != nil)
            if over || p.lastSentAt == nil { finishAnswer(waitAnswer(p.id), pane: p, sentAt: sentAt, reply: reply); return {} }
        }
        return watchTurn(p, sentAt: sentAt, reply: reply)
    }

    /// Answers once the turn the message started is over.
    func watchTurn(_ p: Pane, sentAt: Date, reply: @escaping ([String: Any]) -> Void) -> () -> Void {
        // Hooks report the turn (claude, codex, programs speaking OSC 7501): done once that agent
        // has been working since the message and stopped (or asks the user something). A state
        // report the typing itself causes doesn't count. Codex's session file settles a turn its
        // states missed (looked at every 2 s); after 30 s with no work seen, a still screen does.
        if p.runsClaude || p.codexReport != nil || p.programApp != nil {
            final class Ask { var sawRunning = false; var finished = false; var quiet = 0; var hash = 0; var ticks = 0 }
            let ask = Ask(), id = nextAskID
            nextAskID += 1
            ask.sawRunning = p.display.stateName == "running"
            ask.hash = p.surface.activeTextHash()
            var backstop: Timer?
            let finish: () -> Void = { [weak self, weak p] in
                guard let self, !ask.finished else { return }
                ask.finished = true
                backstop?.invalidate()
                self.askWatchers[id] = nil
                if self.waits.isEmpty && self.askWatchers.isEmpty { self.model.onAgentStateChange = nil }
                guard let p else { reply(["ok": true, "gone": true]); return }
                self.finishAnswer(self.waitAnswer(p.id), pane: p, sentAt: sentAt, reply: reply)
            }
            askWatchers[id] = { [weak p] q in
                guard let p, q === p else { return }
                switch p.display.stateName {
                case "running": ask.sawRunning = true
                case "needs input": finish()
                default: if ask.sawRunning { finish() }
                }
            }
            model.onAgentStateChange = { [weak self] q in self?.agentStateChanged(q) }
            let t = Timer(timeInterval: 2, repeats: true) { [weak self, weak p] _ in
                MainActor.assumeIsolated {
                    guard let self, let p else { finish(); return }
                    ask.ticks += 1
                    if p.display.stateName == "running" { ask.sawRunning = true; return }
                    if self.agentCLI(p) == "codex", self.codexAnswer(p, since: sentAt) != nil { finish(); return }
                    let h = p.surface.activeTextHash()
                    if h != ask.hash { ask.hash = h; ask.quiet = 0 } else { ask.quiet += 1 }
                    if !ask.sawRunning, ask.ticks >= 15, ask.quiet >= 2 { finish() }
                }
            }
            backstop = t
            RunLoop.main.add(t, forMode: .common)
            return { [weak self] in
                ask.finished = true
                t.invalidate()
                self?.askWatchers[id] = nil
            }
        }
        // No hooks: done once the screen has changed and then stayed still for 4 s.
        var last = p.surface.activeTextHash(), changed = false, still = 0
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self, weak p] t in
            MainActor.assumeIsolated {
                guard let self, let p else { t.invalidate(); reply(["ok": true, "gone": true]); return }
                let h = p.surface.activeTextHash()
                if h != last { last = h; changed = true; still = 0; return }
                still += 1
                guard changed, still >= 4 else { return }
                t.invalidate()
                self.finishAnswer(["ok": true, "state": "settled", "pane": p.id, "agent": self.agentCLI(p) ?? ""],
                                  pane: p, sentAt: sentAt, reply: reply)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        return { timer.invalidate() }
    }

    /// The answer as it goes back: the reply the hooks brought; for codex, else the one its
    /// session file holds (written a moment around its done: looked at for up to 3 s); else the screen.
    func finishAnswer(_ answer: [String: Any], pane p: Pane, sentAt: Date, reply: @escaping ([String: Any]) -> Void,
                      tries: Int = 0) {
        var out = answer
        guard (out["reply"] as? String ?? "").isEmpty else { reply(out); return }
        if agentCLI(p) == "codex", answer["state"] as? String != "needs input" {
            if let text = codexAnswer(p, since: sentAt) {
                out["reply"] = text
                reply(out)
                return
            }
            if tries < 10 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self, weak p] in
                    MainActor.assumeIsolated {
                        guard let self, let p else { reply(answer); return }
                        self.finishAnswer(answer, pane: p, sentAt: sentAt, reply: reply, tries: tries + 1)
                    }
                }
                return
            }
        }
        out["screen"] = screenTail(p)
        reply(out)
    }

    /// Codex's answer to the last message typed in this pane (found by the tag that message carried).
    func codexAnswer(_ p: Pane, since: Date) -> String? {
        guard let tag = sentMessageTag[p.id] else { return nil }
        return CodexSession.answer(to: "#" + tag, since: since)
    }

    /// Prompts agent CLIs show before or during a turn that only the user may answer.
    static let dialogMarkers = [
        "trust this folder", "do you trust", "trust the files", "enter to confirm", "allow once", "yes, allow",
        "don't ask again", "do you want to proceed", "do you want to make this edit", "do you want to run",
        "approve this", "press enter to continue", "(y/n)", "[y/n]",
    ]

    static func showsDialog(_ screen: String) -> Bool {
        let s = screen.lowercased()
        return dialogMarkers.contains { s.contains($0) }
    }

    /// The last lines a terminal shows, trailing blanks dropped.
    func screenTail(_ p: Pane, rows: Int = 60) -> String {
        var text = p.surface.screenText(rows: rows)
        while let c = text.last, c == "\n" || c == " " { text.removeLast() }
        return text
    }
}
