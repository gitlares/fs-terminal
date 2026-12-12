import Foundation

/// One explicit request to the CLI's default profile. Never launch from the project directory.
enum UsageProbe: String, CaseIterable {
    case claude, codex, gemini, kimi, mcode
    typealias Object = AgentUsage.Object

    func decode(_ event: Object) -> [UsageWindow]? {
        switch self {
        case .gemini, .kimi, .mcode: return nil
        case .codex:
            guard event["id"] as? Int == 2 else { return nil }
            guard let result = event["result"] as? Object else { return [] }
            if let buckets = result["rateLimitsByLimitId"] as? [String: Object], !buckets.isEmpty {
                return buckets.keys.sorted().flatMap { AgentUsage.windows(buckets[$0]!) }
            }
            return AgentUsage.windows(result["rateLimits"] as? Object ?? [:])
        case .claude:
            guard let r = event["response"] as? Object, r["request_id"] as? String == "usage" else { return nil }
            guard let payload = r["response"] as? Object, payload["rate_limits_available"] as? Bool != false,
                  let limits = payload["rate_limits"] as? Object else { return [] }
            if let rows = limits["limits"] as? [Object], !rows.isEmpty {
                return rows.compactMap { row in
                    guard let group = row["group"] as? String, ["session","weekly"].contains(group) else { return nil }
                    let model = ((row["scope"] as? Object)?["model"] as? Object)?["display_name"] as? String
                    let title = (group == "session" ? "5 hours" : "Weekly") + (model.map { " · " + $0 } ?? "")
                    return UsageWindow(title, row["percent"], row["resets_at"])
                }
            }
            return ["five_hour", "seven_day"].compactMap { key in
                guard let row = limits[key] as? Object else { return nil }
                return UsageWindow(key == "five_hour" ? "5 hours" : "Weekly", row["utilization"], row["resets_at"])
            }
        }
    }

    func fetch() async -> [UsageWindow] {
        if let remote = ProviderQuota(rawValue: rawValue) { return await remote.fetch() }
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let dirs = ["\(home)/.local/bin", "\(home)/.npm-global/bin", "/opt/homebrew/bin", "/usr/local/bin",
                    "\(home)/.volta/bin", "\(home)/.bun/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        guard let binary = dirs.map({ "\($0)/\(rawValue)" }).first(where: fm.isExecutableFile(atPath:)),
              !Task.isCancelled else { return [] }
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let child = Process(), input = Pipe(), output = Pipe()
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: dir) }
            child.currentDirectoryURL = dir
            child.executableURL = URL(fileURLWithPath: binary)
            child.environment = ["HOME": home, "PATH": dirs.joined(separator: ":"), "NO_COLOR": "1",
                                 "TMPDIR": NSTemporaryDirectory(), "USER": NSUserName()]
            child.arguments = self == .claude
                ? ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                   "--strict-mcp-config", "--no-session-persistence", "--disable-slash-commands", "--setting-sources", ""]
                : ["app-server", "--listen", "stdio://"]
            child.standardInput = input
            child.standardOutput = output
            child.standardError = FileHandle.nullDevice
            try child.run()
            defer {
                try? input.fileHandleForWriting.close()
                try? output.fileHandleForReading.close()
                for _ in 0..<20 where child.isRunning { usleep(10_000) }
                if child.isRunning { child.terminate() }
                for _ in 0..<20 where child.isRunning { usleep(10_000) }
                if child.isRunning { kill(child.processIdentifier, SIGKILL) }
            }
            let query = self == .claude ? """
            {"type":"control_request","request_id":"init","request":{"subtype":"initialize"}}
            {"type":"control_request","request_id":"usage","request":{"subtype":"get_usage","skip_behaviors":true}}
            """ : """
            {"id":1,"method":"initialize","params":{"clientInfo":{"name":"fsterm","version":"1.0"}}}
            {"method":"initialized","params":{}}
            {"id":2,"method":"account/rateLimits/read","params":null}
            """
            try input.fileHandleForWriting.write(contentsOf: Data((query + "\n").utf8))
            var pollFD = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let deadline = ContinuousClock.now + .seconds(10)
            var chunk = [UInt8](repeating: 0, count: 32768)
            var buffer = Data(), bytes = 0
            while !Task.isCancelled && ContinuousClock.now < deadline && bytes < 2_097_152 {
                let status = poll(&pollFD, 1, 80)
                if status == 0 { continue }
                guard status > 0 else { break }
                let count = read(pollFD.fd, &chunk, chunk.count)
                guard count > 0 else { break }
                bytes += count
                buffer.append(contentsOf: chunk.prefix(count))
                while let newline = buffer.firstIndex(of: 10) {
                    let line = buffer[..<newline]
                    buffer.removeSubrange(...newline)
                    if let event = try? JSONSerialization.jsonObject(with: line) as? Object,
                       let windows = decode(event) { return windows }
                }
            }
        } catch { return [] }
        return []
    }
}
