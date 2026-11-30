import AppKit
import Foundation

/// AI Lab: a herdr-mobile server on your tailnet that runs Claude Code / Codex agents. Murmur starts new agents
/// there (picking the project folder from what you said) or talks to the agent whose page you're looking at.
/// The tailnet is the auth; the server only wants its CSRF header and a same-origin Origin.
enum Shed {
    struct Agent: Identifiable, Decodable, Hashable {
        let id: String
        let kind: String?
        let status: String?
        let title: String?
        let project: String?
        let attention: Bool?
        var label: String { (title?.isEmpty == false ? title : project) ?? id }
        var working: Bool { status == "working" }
        var needsYou: Bool { attention == true || status == "waiting" || status == "blocked" }
    }

    enum Failure: LocalizedError {
        case notSet, unreachable, server(String), noProject
        var errorDescription: String? {
            switch self {
            case .notSet: "Set the AI Lab URL in Settings"
            case .unreachable: "Can't reach AI Lab. Is Tailscale on?"
            case .server(let m): m
            case .noProject: "Couldn't tell which project. Say its name"
            }
        }
    }

    /// e.g. https://my-box.tailnet.ts.net:8448 (trailing slash and path dropped).
    static var base: URL? {
        let raw = Prefs.shedURL
        guard !raw.isEmpty, var c = URLComponents(string: raw.hasPrefix("http") ? raw : "https://" + raw), c.host != nil else { return nil }
        c.path = ""; c.query = nil; c.fragment = nil
        return c.url
    }

    static func pageURL(agent id: String) -> URL? {
        guard let base, let enc = id.addingPercentEncoding(withAllowedCharacters: idSafe) else { return nil }
        return URL(string: base.absoluteString + "/#/agent/" + enc)
    }

    private static func call(_ method: String, _ path: String, _ body: [String: Any]? = nil, timeout: Double = 20) async throws -> [String: Any] {
        guard let base, let url = URL(string: base.absoluteString + path) else { throw Failure.notSet }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("1", forHTTPHeaderField: "X-Herdr-Mobile")
        req.setValue(base.absoluteString, forHTTPHeaderField: "Origin")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) } catch { throw Failure.unreachable }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code), json["ok"] as? Bool != false else {
            throw Failure.server((json["message"] as? String) ?? "AI Lab error (\(code))")
        }
        return json
    }

    /// Unreserved URL characters: UUID-style ids keep their dashes instead of becoming %2D.
    private static let idSafe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

    static func agents() async throws -> [Agent] {
        let j = try await call("GET", "/api/agents", timeout: 6)
        // data(withJSONObject:) raises an uncatchable ObjC exception on null/strings, so check the shape first.
        guard let arr = j["agents"] as? [Any], JSONSerialization.isValidJSONObject(arr) else { return [] }
        return try JSONDecoder().decode([Agent].self, from: JSONSerialization.data(withJSONObject: arr))
    }

    /// The project folder the server is confident the prompt is about. Its "best guesses" are ignored, as the web
    /// app never auto-starts on them either ("open a new terminal" would otherwise land in some unrelated repo).
    static func suggestProject(for prompt: String) async throws -> String? {
        let j = try await call("POST", "/api/projects/suggest", ["prompt": prompt])
        guard j["confident"] as? Bool == true else { return nil }
        return ((j["suggestions"] as? [[String: Any]])?.first?["path"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Starts a new agent; returns its id and the project it runs in.
    static func start(prompt: String) async throws -> (id: String, project: String, warning: String?) {
        let fallback = Prefs.shedProject
        guard let project = try await suggestProject(for: prompt) ?? (fallback.isEmpty ? nil : fallback) else { throw Failure.noProject }
        let j = try await call("POST", "/api/agents/new", ["agent": Prefs.shedAgentKind, "project": project, "prompt": prompt, "files": []], timeout: 45)
        guard let id = j["id"] as? String else { throw Failure.server("AI Lab didn't return an agent") }
        return (id, project, j["warning"] as? String)
    }

    static func send(_ text: String, to id: String) async throws {
        let enc = id.addingPercentEncoding(withAllowedCharacters: idSafe) ?? id
        _ = try await call("POST", "/api/agents/\(enc)/prompt", ["text": text, "files": []])
    }

    private static let scriptQueue = DispatchQueue(label: "murmur.shed.applescript")

    /// If the front browser tab is an AI Lab agent page, that agent's id. Asks for Automation access the first time.
    /// Runs off the main thread (the consent dialog or a hung browser must not freeze Esc and the pill).
    static func focusedAgent(bundleID: String?) async -> String? {
        await withCheckedContinuation { c in scriptQueue.async { c.resume(returning: focusedAgentSync(bundleID: bundleID)) } }
    }

    private static func sameServer(_ a: URL, _ b: URL) -> Bool {
        func port(_ u: URL) -> Int? { u.port ?? (u.scheme == "https" ? 443 : u.scheme == "http" ? 80 : nil) }
        return a.scheme?.lowercased() == b.scheme?.lowercased() && a.host?.lowercased() == b.host?.lowercased() && port(a) == port(b)
    }

    private static func focusedAgentSync(bundleID: String?) -> String? {
        guard let base, let bundleID else { return nil }
        let script: String
        switch bundleID {
        case "com.google.Chrome", "com.brave.Browser", "company.thebrowser.Browser", "com.microsoft.edgemac":
            let name = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName ?? "Google Chrome"
            script = "with timeout of 3 seconds\ntell application \"\(name)\" to if (count of windows) > 0 then get URL of active tab of front window\nend timeout"
        case "com.apple.Safari":
            script = "with timeout of 3 seconds\ntell application \"Safari\" to if (count of documents) > 0 then get URL of front document\nend timeout"
        default: return nil
        }
        var err: NSDictionary?
        guard let url = NSAppleScript(source: script)?.executeAndReturnError(&err).stringValue,
              let tab = URL(string: url), sameServer(tab, base),
              let r = url.range(of: "#/agent/") else { return nil }
        let id = String(url[r.upperBound...]).removingPercentEncoding ?? ""
        return id.isEmpty ? nil : id
    }
}
