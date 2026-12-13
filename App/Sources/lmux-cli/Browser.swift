// FS Terminal: `fsterm browser …` and `fsterm mcp`, two thin clients of the app's browser_*
// commands (Browser.swift in LmuxUI). The MCP server speaks JSON-RPC over stdio, one message per
// line, and forwards each tool call to the control socket: no browser, no model, no state here.

import Foundation

/// The caller's pane nonce (absent outside FS Terminal panes): ties requests to its workspace.
func paneToken() -> String? {
    [env["LMUX_PANE_NONCE"], env["LMUX_PANE_TOKEN"]].compactMap { $0 }.first { !$0.isEmpty }
}

/// One request with a longer wait (pages load): nil on timeout.
func browserRequest(_ obj: [String: Any], timeout: Double = 30) -> [String: Any] {
    var req = obj
    if let t = paneToken() { req["token"] = t }
    let fd = connectAndSend(req)
    guard fd >= 0 else { return ["ok": false, "error": "FS Terminal isn't running: open it, then try again"] }
    defer { close(fd) }
    guard let r = readResponse(fd, timeout: timeout) else { return ["ok": false, "error": "timed out after \(Int(timeout))s"] }
    return r.isEmpty ? ["ok": false, "error": "no response from FS Terminal"] : r
}

func browserUsage() -> Never {
    FileHandle.standardError.write(Data("""
    usage: fsterm browser list
           fsterm browser open URL [--project NAME]
           fsterm browser navigate URL [--browser ID]
           fsterm browser snapshot [--browser ID]
           fsterm browser screenshot [--out PATH] [--browser ID]
           fsterm browser click REF | --selector CSS [--browser ID]
           fsterm browser type [REF | --selector CSS] TEXT [--submit] [--browser ID]
           fsterm browser scroll [--dy PX] [--dx PX] [--to REF] [--browser ID]
           fsterm browser eval CODE [--browser ID]
           fsterm browser console [--clear] [--browser ID]
           fsterm browser close [--browser ID]
       fsterm mcp        (MCP server on stdio exposing the same browser_* tools)

    """.utf8))
    exit(2)
}

func browserCommand(_ args: ArraySlice<String>) -> Never {
    guard let sub = args.first else { browserUsage() }
    let (o, rest0) = parse(args.dropFirst(), options: ["--browser", "--project", "--out", "--selector", "--dy", "--dx", "--to"])
    let flags = Set(rest0.filter { $0.hasPrefix("--") })
    let rest = rest0.filter { !$0.hasPrefix("--") }
    var req: [String: Any] = [:]
    if let b = o["--browser"] { req["browser"] = b }
    switch sub {
    case "list": req["cmd"] = "browser_list"
    case "open", "navigate":
        guard let u = rest.first else { browserUsage() }
        req["cmd"] = "browser_" + sub
        req["url"] = u
        if let p = o["--project"] { req["project"] = p }
    case "snapshot": req["cmd"] = "browser_snapshot"
    case "screenshot":
        req["cmd"] = "browser_screenshot"
        if let out = o["--out"] {
            req["path"] = URL(fileURLWithPath: out, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).standardizedFileURL.path
        }
    case "click":
        req["cmd"] = "browser_click"
        if let s = o["--selector"] { req["selector"] = s } else if let r = rest.first { req["ref"] = r } else { browserUsage() }
    case "type":
        req["cmd"] = "browser_type"
        var words = rest
        if let s = o["--selector"] { req["selector"] = s } else if words.count > 1, Int(words[0]) != nil { req["ref"] = words.removeFirst() }
        guard !words.isEmpty else { browserUsage() }
        req["text"] = words.joined(separator: " ")
        req["submit"] = flags.contains("--submit")
    case "scroll":
        req["cmd"] = "browser_scroll"
        if let v = o["--dy"].flatMap(Double.init) { req["dy"] = v }
        if let v = o["--dx"].flatMap(Double.init) { req["dx"] = v }
        if let r = o["--to"] { req["ref"] = r }
    case "eval":
        guard !rest.isEmpty else { browserUsage() }
        req["cmd"] = "browser_evaluate"
        req["code"] = rest.joined(separator: " ")
    case "console":
        req["cmd"] = "browser_console"
        req["clear"] = flags.contains("--clear")
    case "close": req["cmd"] = "browser_close"
    default: browserUsage()
    }
    let r = browserRequest(req)
    guard r["ok"] as? Bool == true else { fail(r["error"] as? String ?? "failed") }
    switch sub {
    case "list":
        for b in r["browsers"] as? [[String: Any]] ?? [] {
            print("\(clean(b["id"]))  [\(clean(b["profile"])), agents: \(clean(b["agentAccess"]))]  \(clean(b["project"]))  \(clean(b["url"]))")
        }
    case "snapshot":
        print("\(clean(r["title"]))  \(clean(r["url"]))")
        print(clean(r["snapshot"], keepNewlines: true))
    case "screenshot": print(clean(r["path"]))
    case "console": for l in r["lines"] as? [String] ?? [] { print(clean(l)) }
    case "eval": print(clean(r["result"], keepNewlines: true))
    case "open", "navigate":
        print("browser \(clean(r["browser"]))  \(clean(r["title"]))  \(clean(r["url"]))")
    case "click": print("clicked \(clean(r["clicked"]))")
    case "type": print("typed into \(clean(r["typed"]))")
    case "scroll": print("scrollY \(clean("\(r["scrollY"] ?? 0)")) of \(clean("\(r["height"] ?? 0)"))")
    default: break
    }
    exit(0)
}

// MARK: - MCP (stdio)

private let browserParam: [String: Any] = ["type": "string", "description": "Browser id (browser_list). Default: this project's browser, else the agents' browser."]

private func tool(_ name: String, _ description: String, _ props: [String: Any] = [:], required: [String] = []) -> [String: Any] {
    var p = props
    if name != "browser_open" && name != "browser_list" { p["browser"] = browserParam }
    return ["name": name, "description": description,
            "inputSchema": ["type": "object", "properties": p, "required": required] as [String: Any]]
}

let mcpTools: [[String: Any]] = [
    tool("browser_list", "List tabs for this project. Reuse the existing browser ID across agents: id, project, URL and what agents may do with each."),
    tool("browser_open", "Open a URL (http://localhost:3000, https://…, or a file in the project) in an agent browser of this project. "
         + "Agent browsers have their own cookies, never the user's. Waits for the page to load.",
         ["url": ["type": "string"], "project": ["type": "string", "description": "Project name (default: the caller's)."]],
         required: ["url"]),
    tool("browser_navigate", "Load a URL in the browser and wait for it.", ["url": ["type": "string"]], required: ["url"]),
    tool("browser_snapshot", "Shared Markdown draft source, or text outline of the page: headings, text and numbered interactive elements [n] for click/type/scroll."),
    tool("browser_screenshot", "PNG of the visible page.", ["path": ["type": "string", "description": "Where to save it (optional)."]]),
    tool("browser_click", "Click an element by snapshot ref or CSS selector.",
         ["ref": ["type": "integer"], "selector": ["type": "string"]]),
    tool("browser_type", "For Markdown with edit-draft access, replace the unsaved draft with text. Otherwise set the text of an input, textarea or editable element (ref or selector; default: the focused one).",
         ["text": ["type": "string"], "ref": ["type": "integer"], "selector": ["type": "string"],
          "submit": ["type": "boolean", "description": "Press Enter / submit the form after typing."]], required: ["text"]),
    tool("browser_scroll", "Scroll the page by dy/dx pixels, or bring a ref into view.",
         ["dy": ["type": "number"], "dx": ["type": "number"], "ref": ["type": "integer"]]),
    tool("browser_evaluate", "Run JavaScript in the page (an expression, or a function body with return). Returns its JSON value.",
         ["code": ["type": "string"]], required: ["code"]),
    tool("browser_console", "Console messages and page errors captured since the page opened (agent browsers).",
         ["clear": ["type": "boolean"]]),
    tool("browser_close", "Close the browser (frees its memory)."),
    terminalTool("terminals_list", "List only this project’s terminals. Filter by exact terminal name. Shows id, project, name, agent (claude, codex, "
                 + "gemini, …), its state (running, needs input, done, idle) and folder. Yours is marked.",
                 ["name": ["type": "string", "description": "Optional sidebar name, ignoring case and accents."]]),
    terminalTool("terminal_ask", "Ask the agent in another terminal to do something and get its answer, in one call: the message "
                 + "goes in as one prompt, then this waits until that agent finishes the turn and returns its reply (or, for a CLI "
                 + "without hooks, what its screen shows). Use the sidebar name, terminal ID or agent name "
                 + "in your project only. Refused while that agent is working on something else. Needs Settings → Agents can "
                 + "talk to each other.",
                 ["pane": ["type": "string", "description": "Terminal name, ID or agent name (codex, claude, gemini…)."],
                  "text": ["type": "string", "description": "The request, as you would type it to that agent."],
                  "timeout": ["type": "number", "description": "Seconds to wait (default 900)."]],
                 required: ["pane", "text"]),
    terminalTool("terminal_send", "Same as terminal_ask without waiting: the message goes in and this returns at once. To hand work "
                 + "to several agents in parallel: terminal_send to each, then terminal_wait on each.",
                 ["pane": ["type": "string", "description": "Terminal name, ID or agent name in this project."], "text": ["type": "string"]], required: ["pane", "text"]),
    terminalTool("terminal_wait", "Wait for the answer to the last message sent to a terminal (terminal_send): returns once "
                 + "that agent has finished the turn or needs the user, with its reply.",
                 ["pane": ["type": "string", "description": "Terminal name, ID or agent name in this project."],
                  "timeout": ["type": "number", "description": "Seconds (default 900)."]],
                 required: ["pane"]),
    terminalTool("project_rules_sync", "After you edited files under .rulesync/ in this project (rules, skills, mcp, hooks or "
                 + "permissions), ask the user to review and sync them into every agent's native files. FS Terminal shows the user "
                 + "the exact changes and waits: this returns once they approve (synced) or reject. You cannot sync without their "
                 + "explicit approval. Never use it to weaken an existing deny rule or hook.",
                 ["summary": ["type": "string", "description": "One or two sentences on what you changed and why."]]),
    terminalTool("terminal_read", "Read what another terminal shows: its recent output as text. Use it to check what another agent "
                 + "did; for file changes, prefer git diff in its folder. Needs Settings → Agents can talk to each other.",
                 ["pane": ["type": "string", "description": "Terminal name, ID or agent name in this project."],
                  "lines": ["type": "integer", "description": "How many of the last lines (default 120, at most 3000)."]],
                 required: ["pane"]),
]

private func terminalTool(_ name: String, _ description: String, _ props: [String: Any] = [:], required: [String] = []) -> [String: Any] {
    ["name": name, "description": description,
     "inputSchema": ["type": "object", "properties": props, "required": required] as [String: Any]]
}

private let terminalPolicy = "Use only FS Terminal tools for terminal supervision. Never fall back to Computer Use, desktop clicks or keystrokes. If blocked or waiting for approval, report it to the user."

/// terminals_list / terminal_send / terminal_wait: the app's list, send and wait commands.
private func terminalResult(_ name: String, _ args: [String: Any]) -> [String: Any] {
    func text(_ s: String, error: Bool = false) -> [String: Any] {
        let message = error && name.hasPrefix("terminal") ? s + " " + terminalPolicy : s
        var r: [String: Any] = ["content": [["type": "text", "text": message]]]
        if error { r["isError"] = true }
        return r
    }
    if name.hasPrefix("terminal"), paneToken() == nil {
        return text("Missing terminal identity. Ask the user to reopen the agent from the project menu or run fsterm codex resume in that project.", error: true)
    }
    switch name {
    case "project_rules_sync":
        let r = browserRequest(["cmd": "project_sync", "summary": args["summary"] as? String ?? ""], timeout: 900)
        guard r["ok"] as? Bool == true else { return text(r["error"] as? String ?? "failed", error: true) }
        return text(clean(r["detail"], keepNewlines: true))
    case "terminals_list":
        let r = browserRequest(["cmd": "agent_list", "name": args["name"] as? String ?? ""], timeout: 5)
        guard r["ok"] as? Bool == true, let wss = r["workspaces"] as? [[String: Any]] else { return text(r["error"] as? String ?? "failed", error: true) }
        let me = env["LMUX_PANE_ID"] ?? ""
        var lines: [String] = []
        for ws in wss {
            for p in ws["panes"] as? [[String: Any]] ?? [] {
                let id = p["id"] as? String ?? ""
                var bits = [id, clean(ws["project"]).isEmpty ? "-" : clean(ws["project"]), clean(ws["title"]),
                            clean(p["agent"]).isEmpty ? "shell" : clean(p["agent"]), clean(p["state"]), clean(p["cwd"])]
                if id == me { bits.append("(this terminal)") }
                lines.append(bits.joined(separator: " | "))
            }
        }
        return text("id | project | name | agent | state | folder\n" + lines.joined(separator: "\n"))
    case "terminal_send", "terminal_ask":
        guard let pane = args["pane"] as? String, let t = args["text"] as? String else { return text("pane and text are required", error: true) }
        let ask = name == "terminal_ask"
        let timeout = (args["timeout"] as? Double) ?? Double(args["timeout"] as? Int ?? 900)
        let r = browserRequest(["cmd": "agent_message", "pane": pane, "text": t, "wait": ask], timeout: ask ? max(5, timeout) : 10)
        guard r["ok"] as? Bool == true else { return text(r["error"] as? String ?? "failed", error: true) }
        if r["gone"] as? Bool == true { return text("that terminal closed", error: true) }
        guard ask else { return text("sent to \(clean(r["agent"]).isEmpty ? "" : clean(r["agent"]) + " in ")\(clean(r["pane"])); terminal_wait on it for the answer") }
        return text(answerText(r))
    case "terminal_read":
        guard let pane = args["pane"] as? String else { return text("pane is required", error: true) }
        let r = browserRequest(["cmd": "read_pane", "pane": pane, "rows": args["lines"] as? Int ?? 120], timeout: 10)
        guard r["ok"] as? Bool == true else { return text(r["error"] as? String ?? "failed", error: true) }
        let head = "\(clean(r["agent"]).isEmpty ? "shell" : clean(r["agent"])) | \(clean(r["state"])) | \(clean(r["cwd"]))"
        return text(head + "\n\n" + clean(r["text"], keepNewlines: true))
    default:  // terminal_wait
        guard let ref = args["pane"] as? String else { return text("pane is required", error: true) }
        let timeout = (args["timeout"] as? Double) ?? Double(args["timeout"] as? Int ?? 900)
        let r = browserRequest(["cmd": "agent_wait", "pane": ref], timeout: max(1, timeout))
        if r["gone"] as? Bool == true { return text("\(ref) is gone", error: true) }
        guard r["ok"] as? Bool == true else { return text(r["error"] as? String ?? "failed", error: true) }
        return text(answerText(r))
    }
}

/// An agent's answer for another agent: who and how it ended, then its reply (or its screen).
private func answerText(_ r: [String: Any]) -> String {
    let who = clean(r["agent"]).isEmpty ? "terminal \(clean(r["pane"]))" : "\(clean(r["agent"])) (\(clean(r["pane"])))"
    var out = "\(who): \(clean(r["state"]))"
    let reply = r["reply"] as? String ?? ""
    let detail = r["detail"] as? String ?? ""
    if !reply.isEmpty { out += "\n\n" + clean(reply, keepNewlines: true) }
    else if let screen = r["screen"] as? String, !screen.isEmpty { out += "\n\nIts screen:\n" + clean(screen, keepNewlines: true) }
    else if !detail.isEmpty { out += "\n\n" + clean(detail, keepNewlines: true) }
    return out
}

private func writeMessage(_ obj: [String: Any]) {
    guard var d = try? JSONSerialization.data(withJSONObject: obj) else { return }
    d.append(0x0A)
    FileHandle.standardOutput.write(d)
}

private func toolResult(_ name: String, _ args: [String: Any]) -> [String: Any] {
    if name.hasPrefix("terminal") || name == "project_rules_sync" { return terminalResult(name, args) }
    var req = args
    req["cmd"] = name
    if let r = req["ref"] as? Int { req["ref"] = String(r) }
    let r = browserRequest(req)
    guard r["ok"] as? Bool == true else {
        return ["content": [["type": "text", "text": r["error"] as? String ?? "failed"]], "isError": true]
    }
    switch name {
    case "browser_snapshot":
        let text = "\(r["title"] as? String ?? "")\n\(r["url"] as? String ?? "")\n\n\(r["snapshot"] as? String ?? "")"
        return ["content": [["type": "text", "text": text]]]
    case "browser_screenshot":
        let path = r["path"] as? String ?? ""
        var content: [[String: Any]] = [["type": "text", "text": "Saved \(path)"]]
        if let d = FileManager.default.contents(atPath: path), d.count < 8 << 20 {
            content.append(["type": "image", "data": d.base64EncodedString(), "mimeType": "image/png"])
        }
        return ["content": content]
    case "browser_evaluate":
        return ["content": [["type": "text", "text": r["result"] as? String ?? ""]]]
    case "browser_console":
        let lines = r["lines"] as? [String] ?? []
        return ["content": [["type": "text", "text": lines.isEmpty ? "(no console messages)" : lines.joined(separator: "\n")]]]
    default:
        var out = r
        out["ok"] = nil
        let d = (try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return ["content": [["type": "text", "text": String(decoding: d, as: UTF8.self)]]]
    }
}

func runMCP() -> Never {
    connectFailIsFatal = false
    setvbuf(stdout, nil, _IOLBF, 0)
    while let line = readLine(strippingNewline: true) {
        guard !line.isEmpty, let data = line.data(using: .utf8),
              let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
        let id = msg["id"]
        let method = msg["method"] as? String ?? ""
        guard let id else { continue }  // notifications (initialized, cancelled) need no answer
        var result: [String: Any]?
        var error: [String: Any]?
        switch method {
        case "initialize":
            let asked = (msg["params"] as? [String: Any])?["protocolVersion"] as? String
            result = ["protocolVersion": asked ?? "2025-06-18",
                      "capabilities": ["tools": [String: Any]()],
                      "serverInfo": ["name": "fsterminal-browser", "version": "0.1.0"],
                      "instructions": "Drive FS Terminal's built-in browser: open localhost, snapshot, click, type, screenshot, read console errors. "
                        + "Agent browsers never carry the user's cookies; the user's own browser is off-limits unless they share it. "
                        + "Use terminal_ask with a sidebar name or ID in your own project to request work and get a reply "
                        + "(terminals_list, terminal_send, terminal_wait, terminal_read; the user turns this on in Settings). " + terminalPolicy]
        case "ping":
            result = [:]
        case "tools/list":
            result = ["tools": mcpTools]
        case "tools/call":
            let params = msg["params"] as? [String: Any] ?? [:]
            let name = params["name"] as? String ?? ""
            if mcpTools.contains(where: { $0["name"] as? String == name }) {
                result = toolResult(name, params["arguments"] as? [String: Any] ?? [:])
            } else {
                error = ["code": -32602, "message": "unknown tool: \(name)"]
            }
        default:
            error = ["code": -32601, "message": "method not found: \(method)"]
        }
        var reply: [String: Any] = ["jsonrpc": "2.0", "id": id]
        if let error { reply["error"] = error } else { reply["result"] = result ?? [:] }
        writeMessage(reply)
    }
    exit(0)
}
