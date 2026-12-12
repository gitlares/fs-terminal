import Foundation

/// Read-only quota queries. The installed CLI alone owns sign-in and renewal.
/// No browser sessions, custom hosts, refresh grants, or persisted responses.
enum ProviderQuota: String {
    case gemini, kimi, mcode
    typealias Object = AgentUsage.Object

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private struct Login: Decodable {
        let access_token: String
        let expires_at: Double?
        let expiry_date: Double?
    }

    private static func login(at path: String, home: URL) -> String? {
        let (data, truncated) = ProjectUsageLog.bytes(home.appendingPathComponent(path), maxBytes: 65536)
        guard !truncated, let login = try? JSONDecoder().decode(Login.self, from: data),
              let expiry = login.expires_at ?? login.expiry_date.map({ $0 / 1000 }),
              expiry > Date().timeIntervalSince1970 + 60, !login.access_token.isEmpty,
              login.access_token.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        return login.access_token
    }

    func fetch() async -> [UsageWindow] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 8
        let client = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        do {
            switch self {
            case .gemini:
                guard let auth = Self.login(at: ".gemini/oauth_creds.json", home: home) else { return [] }
                let base = "https://cloudcode-pa.googleapis.com/v1internal:"
                let meta = ["metadata": ["ideType": "GEMINI_CLI", "pluginType": "GEMINI"]]
                let info = try await Self.query(client, base + "loadCodeAssist", auth, body: meta)
                let project = info["cloudaicompanionProject"]
                let details = project as? Object
                let id = project as? String ?? details?["id"] as? String ?? details?["projectId"] as? String
                let quotas = try await Self.query(client, base + "retrieveUserQuota", auth,
                                                  body: id.map { ["project": $0] } ?? [:])
                return Self.geminiWindows(quotas)
            case .mcode:
                guard let key = ProcessInfo.processInfo.environment["MINIMAX_CODING_API_KEY"],
                      !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else { return [] }
                let base = "https://api.minimax.io/v1/"
                let first = try? await Self.query(client, base + "token_plan/remains", key)
                let windows = Self.miniMaxWindows(first ?? [:])
                if !windows.isEmpty { return windows }
                return Self.miniMaxWindows(try await Self.query(client, base + "api/openplatform/coding_plan/remains", key))
            case .kimi:
                let env = ProcessInfo.processInfo.environment
                guard ["KIMI_CODE_BASE_URL", "KIMI_CODE_OAUTH_HOST", "KIMI_OAUTH_HOST"].allSatisfy({ env[$0] == nil })
                else { return [] }
                let modern = Self.login(at: ".kimi-code/credentials/kimi-code.json", home: home)
                guard let auth = modern ?? Self.login(at: ".kimi/credentials/kimi-code.json", home: home) else { return [] }
                var headers: [String:String] = [:]
                if modern != nil {
                    let (bytes, partial) = ProjectUsageLog.bytes(home.appendingPathComponent(".kimi-code/device_id"), maxBytes: 128)
                    let id = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !partial, !id.isEmpty, id.utf8.allSatisfy({ (33...126).contains($0) }) else { return [] }
                    headers = ["X-Msh-Device-Id": id, "X-Msh-Platform": "kimi_code_cli"]
                }
                let quotas = try await Self.query(client, "https://api.kimi.com/coding/v1/usages", auth, headers: headers)
                return Self.kimiWindows(quotas)
            }
        } catch { return [] }
    }

    private static func query(_ client: URLSession, _ endpoint: String, _ auth: String,
                              body: Object? = nil, headers: [String:String] = [:]) async throws -> Object {
        try Task.checkCancellation()
        var request = URLRequest(url: URL(string: endpoint)!)
        request.allHTTPHeaderFields = headers
        request.setValue("Bearer " + auth, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (bytes, response) = try await client.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 524288 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try JSONSerialization.jsonObject(with: data) as? Object ?? [:]
    }

    private static func numeric(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue.isFinite ? number.doubleValue : nil
    }

    static func geminiWindows(_ payload: Object) -> [UsageWindow] {
        var models: [String:UsageWindow] = [:]
        for bucket in payload["buckets"] as? [Object] ?? [] {
            guard let model = bucket["modelId"] as? String, !model.isEmpty,
                  let fraction = numeric(bucket["remainingFraction"]), (0...1).contains(fraction),
                  let window = UsageWindow(model, (1 - fraction) * 100, bucket["resetTime"]) else { continue }
            if let previous = models[model], previous.used >= window.used { continue }
            models[model] = window
        }
        return models.values.sorted { $0.title < $1.title }
    }

    static func miniMaxWindows(_ payload: Object) -> [UsageWindow] {
        let body = payload["data"] as? Object ?? payload
        var result: [UsageWindow] = []
        for row in body["model_remains"] as? [Object] ?? [] {
            let model = row["model_name"] as? String ?? "MiniMax"
            for period in ["interval", "weekly"] {
                let prefix = "current_" + period
                var left = numeric(row[prefix + "_remaining_percent"])
                // This API calls the remaining count "usage_count".
                if left == nil, let total = numeric(row[prefix + "_total_count"]), total > 0,
                   let remaining = numeric(row[prefix + "_usage_count"]) {
                    left = remaining / total * 100
                }
                let epoch = numeric(row[period == "weekly" ? "weekly_end_time" : "end_time"])
                let date = epoch.map { $0 > 10_000_000_000 ? $0 / 1000 : $0 }
                if let left, let window = UsageWindow(model + " · " + period, 100 - left, date) { result.append(window) }
            }
        }
        return result
    }

    static func kimiWindows(_ payload: Object) -> [UsageWindow] {
        let pools = payload["usages"] as? Object
        var result: [UsageWindow] = []
        for (key, title) in [("limit_5h","5 hours"), ("limit_7d","Weekly"), ("limit_month_total","Monthly total")] {
            if let pool = pools?[key] as? Object, let used = numeric(pool["used_ratio"]),
               let window = UsageWindow(title, used * 100, pool["reset_time"]) { result.append(window) }
        }
        func number(_ value: Any?) -> Double? { numeric(value) ?? (value as? String).flatMap(Double.init) }
        func add(_ row: Object?, title: String) {
            guard let row, !result.contains(where: { $0.title == title }),
                  let limit = number(row["limit"]), limit > 0,
                  let used = number(row["used"]) ?? number(row["remaining"]).map({ limit - $0 }),
                  let window = UsageWindow(title, used / limit * 100, row["resetTime"] ?? row["reset_time"]) else { return }
            result.append(window)
        }
        add(payload["usage"] as? Object, title: "Weekly")
        for row in payload["limits"] as? [Object] ?? [] {
            guard let w = row["window"] as? Object, let duration = w["duration"] as? Int,
                  let unit = w["timeUnit"] as? String, let scale = ["TIME_UNIT_MINUTE":1,"TIME_UNIT_HOUR":60,"TIME_UNIT_DAY":1440][unit],
                  (1...100000).contains(duration) else { continue }
            let minutes = duration * scale
            add(row["detail"] as? Object, title: minutes == 300 ? "5 hours" : minutes == 10080 ? "Weekly" : "\(minutes) min")
        }
        return result
    }
}
