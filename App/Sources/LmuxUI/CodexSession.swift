// FS Terminal: codex's answer to a message another agent sent it, read from codex's own session
// files (~/.codex/sessions). Codex writes them whether or not its hooks are trusted, so the asking
// agent gets the real reply instead of a screen. Only files written since the message, and only
// their last 512 KB, are read.

import Foundation

enum CodexSession {
    /// The last `maxBytes` of a file, cut at a line start.
    static func tail(_ path: String, maxBytes: Int = 512 << 10) -> [Substring] {
        guard let h = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        let start = end > UInt64(maxBytes) ? end - UInt64(maxBytes) : 0
        try? h.seek(toOffset: start)
        let text = String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        if start > 0, !lines.isEmpty { lines.removeFirst() }  // (a partial first line)
        return lines
    }

    /// The answer codex gave to a message FS Terminal typed: the session files written since it was
    /// sent (today's and yesterday's folders), the turn whose prompt holds `needle`. nil: not yet.
    static func answer(to needle: String, since: Date) -> String? {
        let fm = FileManager.default
        let root = (NSHomeDirectory() as NSString).appendingPathComponent(".codex/sessions")
        let cal = Calendar.current
        let days = [Date(), Date().addingTimeInterval(-86_400)].map { d -> String in
            let c = cal.dateComponents([.year, .month, .day], from: d)
            return String(format: "%@/%04d/%02d/%02d", root, c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }
        for dir in Set(days) {
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".jsonl") {
                let path = dir + "/" + name
                guard let m = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
                      m.timeIntervalSince(since) > -2 else { continue }
                if let a = answer(in: path, to: needle) { return a }
            }
        }
        return nil
    }

    /// In one session file: the answer of the turn after the last prompt holding `needle`.
    static func answer(in path: String, to needle: String) -> String? {
        var asked = false
        var answer: String?
        for line in tail(path) {
            if line.contains("\"task_complete\""), asked,
               let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
               let p = obj["payload"] as? [String: Any], p["type"] as? String == "task_complete" {
                answer = p["last_agent_message"] as? String
                asked = false
            } else if line.contains("\"user\""), line.contains("FS Terminal"),
                      let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let p = obj["payload"] as? [String: Any], p["role"] as? String == "user",
                      let parts = p["content"] as? [[String: Any]],
                      parts.contains(where: { ($0["text"] as? String)?.contains(needle) == true }) {
                asked = true
                answer = nil
            }
        }
        return answer.flatMap { $0.isEmpty ? nil : $0 }
    }
}
