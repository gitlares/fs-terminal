import Foundation
import CryptoKit

/// These CLIs do not send a live session ID to the dock. Keep the latest saved
/// project record separate from the open-session totals, even with multiple panes.
enum ProjectUsageLog: String {
    case gemini, kimi
    var command: String { self == .gemini ? "/stats model" : "/usage" }
    typealias Object = AgentUsage.Object

    func latest(project: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> AgentUsage {
        guard !project.isEmpty else { return AgentUsage() }
        let input = Data(project.utf8)
        let sha = SHA256.hash(data: input).map { String(format: "%02x", $0) }.joined()
        let root: URL
        var requireHeader = true
        switch self {
        case .gemini:
            let registry = home.appendingPathComponent(".gemini/projects.json")
            let projects = Self.object(Self.bytes(registry, maxBytes: 524288).0)?["projects"] as? [String:String]
            let name = projects?[project] ?? sha
            guard !["", ".", ".."].contains(name), !name.contains("/") else { return AgentUsage() }
            root = home.appendingPathComponent(".gemini/tmp/\(name)/chats")
            let marker = root.deletingLastPathComponent().appendingPathComponent(".project_root")
            if FileManager.default.fileExists(atPath: marker.path) {
                let path = String(decoding: Self.bytes(marker, maxBytes: 16384).0, as: UTF8.self)
                guard path.trimmingCharacters(in: .newlines) == project else { return AgentUsage() }
                requireHeader = false
            }
        case .kimi:
            // Kimi's on-disk working directory key, not a security primitive.
            let hash = Insecure.MD5.hash(data: input).map { String(format: "%02x", $0) }.joined()
            root = home.appendingPathComponent(".kimi/sessions/\(hash)")
        }
        guard let files = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                                       options: .skipsHiddenFiles) else { return AgentUsage() }
        var latest: (url: URL, date: Date)?
        for file in files {
            if Task.isCancelled { return AgentUsage() }
            if self == .gemini && (!file.lastPathComponent.hasPrefix("session-") || !["jsonl","json"].contains(file.pathExtension)) { continue }
            if self == .kimi && (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != false { continue }
            let url = self == .kimi ? file.appendingPathComponent("wire.jsonl") : file
            guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  date > (latest?.date ?? .distantPast) else { continue }
            latest = (url, date)
        }
        guard let latest else { return AgentUsage() }
        let (data, partial) = Self.bytes(latest.url, maxBytes: 2097152)
        var result = AgentUsage()
        if self == .gemini && latest.url.pathExtension == "json" {
            guard !partial, let obj = Self.object(data), obj["projectHash"] as? String == sha,
                  let messages = obj["messages"] as? [Object] else { return result }
            for m in messages { add(m, to: &result) }
        } else {
            if self == .gemini && requireHeader {
                guard !partial, Self.object(data.prefix { $0 != 10 })?["projectHash"] as? String == sha else { return result }
            }
            let key = Data((self == .gemini ? "\"tokens\"" : "\"StatusUpdate\"").utf8)
            var offset = data.startIndex
            var skip = partial
            while offset < data.endIndex && !Task.isCancelled {
                let end = data[offset...].firstIndex(of: 10) ?? data.endIndex
                let line = data[offset..<end]
                offset = end + 1
                if skip { skip = false; continue }
                if line.range(of: key) != nil, let record = Self.object(line) { add(record, to: &result) }
            }
        }
        result.observed = latest.date
        result.partial = partial
        return result
    }

    private static func object(_ data: Data) -> Object? {
        try? JSONSerialization.jsonObject(with: data) as? Object
    }

    static func bytes(_ file: URL, maxBytes: Int) -> (Data,Bool) {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return (Data(),false) }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_uid == getuid(), st.st_mode & S_IFMT == S_IFREG else { return (Data(),false) }
        let count = min(Int(st.st_size), maxBytes)
        let offset = st.st_size - off_t(count)
        var data = Data(count: count)
        guard data.withUnsafeMutableBytes({ pread(fd, $0.baseAddress, count, offset) }) == count else { return (Data(),false) }
        return (data,offset > 0)
    }

    private func add(_ row: Object, to result: inout AgentUsage) {
        let values: [Int]
        switch self {
        case .gemini:
            guard row["type"] as? String == "gemini", let tokens = row["tokens"] as? Object,
                  let total = tokens["total"] as? Int else { return }
            values = [total]
        case .kimi:
            guard let message = row["message"] as? Object, message["type"] as? String == "StatusUpdate",
                  let payload = message["payload"] as? Object else { return }
            result.context = payload["context_tokens"] as? Int ?? result.context
            result.capacity = payload["max_context_tokens"] as? Int ?? result.capacity
            guard let usage = payload["token_usage"] as? Object else { return }
            values = ["input_other","input_cache_read","input_cache_creation","output"].compactMap { usage[$0] as? Int }
        }
        if !values.isEmpty && values.allSatisfy({ (0...1_000_000_000).contains($0) }) {
            result.tokens = (result.tokens ?? 0) + values.reduce(0,+)
        }
    }
}
