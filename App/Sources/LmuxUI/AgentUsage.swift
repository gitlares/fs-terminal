import Foundation

struct UsageWindow: Sendable, Equatable {
    let title: String
    let used: Double
    let reset: Date?
    init?(_ title: String, _ percent: Any?, _ resets: Any?) {
        guard let n = percent as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              (0...100).contains(n.doubleValue) else { return nil }
        self.title = title
        used = n.doubleValue
        if let epoch = resets as? Double { reset = Date(timeIntervalSince1970: epoch) }
        else if let iso = resets as? String {
            reset = (try? Date(iso, strategy: .iso8601))
                ?? (try? Date(iso, strategy: .iso8601.time(includingFractionalSeconds: true)))
        } else { reset = nil }
    }
}

struct AgentUsage: Sendable, Equatable {
    typealias Object = [String: Any]
    var tokens: Int?
    var context: Int?
    var capacity: Int?
    var partial = false
    var limits: [UsageWindow] = []
    var observed: Date?

    static func windows(_ limits: Object) -> [UsageWindow] {
        let bucket = limits["limitName"] as? String ?? limits["limit_name"] as? String
            ?? limits["limitId"] as? String ?? limits["limit_id"] as? String ?? "codex"
        return ["primary", "secondary"].compactMap { key in
            guard let win = limits[key] as? Object else { return nil }
            let mins = (win["window_minutes"] ?? win["windowDurationMins"]) as? Int
            let title = mins.map { $0 == 10080 ? "Weekly" : $0 % 60 == 0 ? "\($0 / 60) hours" : "\($0) min" } ?? key.capitalized
            return UsageWindow(bucket == "codex" ? title : "\(bucket) · \(title)",
                               win["used_percent"] ?? win["usedPercent"], win["resets_at"] ?? win["resetsAt"])
        }
    }

    /// Read only a bounded suffix, serially. Never retain conversation text in the UI.
    static func read(_ path: String?, claude: Bool) -> Self {
        guard let path, claude ? TranscriptPath.isClaudeTranscript(path) : TranscriptPath.isCodexTranscript(path)
        else { return Self() }
        let (data, partial) = ProjectUsageLog.bytes(URL(fileURLWithPath: path), maxBytes: 2097152)
        return parse(data, claude: claude, truncated: partial)
    }

    static func parse(_ data: Data, claude: Bool, truncated: Bool) -> Self {
        var sample = Self()
        var seen = Set<String>()
        let key = Data((claude ? "\"usage\"" : "\"token_count\"").utf8)
        var end = data.endIndex
        while end > data.startIndex && !Task.isCancelled {
            let newline = data[..<end].lastIndex(of: 10)
            if newline == nil && truncated { break }
            let start = newline.map { $0 + 1 } ?? data.startIndex
            let line = data[start..<end]
            end = newline ?? data.startIndex
            guard line.range(of: key) != nil else { continue }
            autoreleasepool {
                guard let event = try? JSONSerialization.jsonObject(with: line) as? Object else { return }
                if claude {
                    guard event["type"] as? String == "assistant", let message = event["message"] as? Object,
                          let id = message["id"] as? String, let usage = message["usage"] as? Object,
                          let input = usage["input_tokens"] as? Int, let output = usage["output_tokens"] as? Int,
                          seen.insert(id).inserted else { return }
                    let values = [input, output, usage["cache_read_input_tokens"] as? Int ?? 0,
                                  usage["cache_creation_input_tokens"] as? Int ?? 0]
                    guard values.allSatisfy({ (0...1_000_000_000).contains($0) }) else { return }
                    let total = values.reduce(0,+)
                    sample.tokens = (sample.tokens ?? 0) + total
                    sample.partial = truncated
                } else {
                    guard let p = event["payload"] as? Object, p["type"] as? String == "token_count" else { return }
                    if sample.tokens == nil, let info = p["info"] as? Object {
                        sample.tokens = (info["total_token_usage"] as? Object)?["total_tokens"] as? Int
                        sample.context = (info["last_token_usage"] as? Object)?["total_tokens"] as? Int
                        sample.capacity = info["model_context_window"] as? Int
                    }
                    if sample.limits.isEmpty, let limits = p["rate_limits"] as? Object {
                        sample.limits = windows(limits)
                        if let iso = event["timestamp"] as? String {
                            sample.observed = (try? Date(iso, strategy: .iso8601.time(includingFractionalSeconds: true)))
                                ?? (try? Date(iso, strategy: .iso8601))
                        }
                    }
                }
            }
            if sample.tokens != nil && !sample.limits.isEmpty { break }
        }
        return sample
    }
}
