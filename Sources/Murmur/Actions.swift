import AppKit
import Foundation

/// Ask can act, not just answer: "open YouTube and search lo-fi beats", "play Drake on Spotify", "open Slack",
/// "google how tall is the Eiffel Tower", "directions to SFO". Only opening things is done here, never sending,
/// buying, deleting or running commands, and only for phrasings that can't be an ordinary question.
enum Actions {
    enum Target: Equatable {
        case url(URL, String)   // what to open, and what to say ("YouTube search for lo-fi beats")
        case app(URL, String)
    }

    /// Sites you can name as the place to search: spoken name(s) → (label, search URL prefix, home page).
    private static let sites: [(names: [String], label: String, search: String, home: String)] = [
        (["youtube", "you tube"], "YouTube", "https://www.youtube.com/results?search_query=", "https://www.youtube.com"),
        (["google"], "Google", "https://www.google.com/search?q=", "https://www.google.com"),
        (["spotify"], "Spotify", "spotify:search:", "spotify:"),
        (["amazon"], "Amazon", "https://www.amazon.com/s?k=", "https://www.amazon.com"),
        (["github", "git hub"], "GitHub", "https://github.com/search?q=", "https://github.com"),
        (["reddit"], "Reddit", "https://www.reddit.com/search/?q=", "https://www.reddit.com"),
        (["wikipedia"], "Wikipedia", "https://en.wikipedia.org/w/index.php?search=", "https://en.wikipedia.org"),
        (["netflix"], "Netflix", "https://www.netflix.com/search?q=", "https://www.netflix.com"),
        (["maps", "google maps", "apple maps"], "Maps", "https://maps.apple.com/?q=", "https://maps.apple.com"),
        (["twitter", "x"], "X", "https://x.com/search?q=", "https://x.com"),
    ]

    private static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? s
    }

    private static func site(_ name: String) -> (label: String, search: String, home: String)? {
        sites.first { $0.names.contains(name) }.map { ($0.label, $0.search, $0.home) }
    }

    private static func groups(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : String(s[Range(m.range(at: $0), in: s)!]) }
    }

    private static func searchTarget(_ siteName: String, _ query: String) -> Target? {
        guard let s = site(siteName) else { return nil }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return URL(string: s.home).map { .url($0, s.label) } }
        return URL(string: s.search + enc(q)).map { .url($0, "\(s.label) search for \(q)") }
    }

    /// Lowercased, punctuation and politeness stripped: "Hey, can you open YouTube?" → "open youtube".
    static func normalize(_ q: String) -> String {
        var s = q.lowercased().replacingOccurrences(of: #"[?!.,]+(\s|$)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let lead = #"^(hey |ok |okay |yo )?(murmur )?(can you |could you |would you |please |go ahead and |i want to |i wanna |let's |lets )*"#
        s = s.replacingOccurrences(of: lead, with: "", options: .regularExpression)
        return s.replacingOccurrences(of: #" (please|for me|real quick|now)$"#, with: "", options: .regularExpression)
    }

    static func detect(_ q: String, apps: (String) -> URL? = findApp) -> Target? {
        let s = normalize(q)
        let siteNames = sites.flatMap(\.names).sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern).joined(separator: "|")
        let open = #"(open up|open|launch|start|go to|pull up|bring up)"#
        let find = #"(search for|search|look up|find|play|watch|show me|type in|type)"#
        // "open youtube and search lo-fi beats", "go to amazon and look up airpods"
        if let g = groups(s, "^\(open) (\(siteNames))(?: and | then |, )\(find) (.+)$") { return searchTarget(g[1], g[3]) }
        // "search youtube for lo-fi beats", "look up airpods on amazon", "play drake on spotify"
        if let g = groups(s, "^\(find) (\(siteNames)) for (.+)$") { return searchTarget(g[1], g[2]) }
        if let g = groups(s, "^\(find) (.+) (?:on|in) (\(siteNames))$"), !isPersonal(g[1]) { return searchTarget(g[2], g[1]) }
        // "google how tall is the eiffel tower", "youtube lo-fi beats" (not "youtube is down?", "google meet")
        if let g = groups(s, #"^(google|youtube) (.+)$"#), !["it", "that", "this"].contains(g[1]),
           g[1].range(of: #"^(is|was|are|isn't|down|not|meet|docs?|drive|sheets|slides|maps|calendar|chrome|music|tv)\b"#, options: .regularExpression) == nil {
            return searchTarget(g[0], g[1])
        }
        // "directions to sfo", "navigate to the nearest target"
        if let g = groups(s, #"^(?:get )?(?:directions|navigate|take me) to (.+)$"#), let u = URL(string: "https://maps.apple.com/?daddr=" + enc(g[0])) {
            return .url(u, "Directions to \(g[0])")
        }
        guard let g = groups(s, "^\(open) (.+?)(?: app)?$") else { return nil }
        let name = g[1].replacingOccurrences(of: #"^(the|my) "#, with: "", options: .regularExpression)
        if let site = site(name), let u = URL(string: site.home) { return .url(u, site.label) }
        // "open github.com", "go to nytimes dot com"
        let domain = name.replacingOccurrences(of: " dot ", with: ".").replacingOccurrences(of: " ", with: "")
        if domain.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*\.(com|org|net|io|dev|edu|gov|ai|app|co|me|tv|gg|us)(/\S*)?$"#, options: .regularExpression) != nil,
           let u = URL(string: "https://" + domain) { return .url(u, domain) }
        if let app = apps(name) { return .app(app, app.deletingPathExtension().lastPathComponent) }
        return nil
    }

    /// Installed apps by lowercased name, also without spaces ("vscode" style names still need the real name).
    private static let installed: [String: URL] = {
        var out: [String: URL] = [:]
        let fm = FileManager.default
        let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                    NSHomeDirectory() + "/Applications"]
        for dir in dirs {
            for item in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where item.hasSuffix(".app") {
                let name = String(item.dropLast(4)).lowercased()
                let url = URL(fileURLWithPath: dir).appendingPathComponent(item)
                if out[name] == nil { out[name] = url }
                let squashed = name.replacingOccurrences(of: " ", with: "")
                if out[squashed] == nil { out[squashed] = url }
            }
        }
        return out
    }()

    private static let appAliases = ["chrome": "google chrome", "vs code": "visual studio code", "vscode": "visual studio code",
                                     "settings": "system settings", "teams": "microsoft teams", "word": "microsoft word",
                                     "excel": "microsoft excel", "powerpoint": "microsoft powerpoint", "outlook": "microsoft outlook"]

    static func findApp(_ name: String) -> URL? {
        let n = appAliases[name] ?? name
        return installed[n] ?? installed[n.replacingOccurrences(of: " ", with: "")]
    }

    /// "my spending", "what i bought", "the bug": about the user's own stuff, not a web search.
    private static func isPersonal(_ query: String) -> Bool {
        query.range(of: #"^(my|our|what|how|why|when|where|the bug|the issue)\b"#, options: .regularExpression) != nil
    }

    static func match(_ q: String) -> Skills.Job? {
        guard let target = detect(q) else { return nil }
        return { await perform(target) }
    }

    @MainActor private static func perform(_ target: Target) -> SkillResult {
        switch target {
        case .url(let url, let what):
            return NSWorkspace.shared.open(url) ? .note("Opened \(what)") : .note("Couldn't open \(what)")
        case .app(let url, let name):
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
            return .note("Opened \(name)")
        }
    }

    #if DEBUG
    /// `--actiontest`: phrasings that must open something, and questions that must be left alone.
    static func selfTest() -> Int {
        let apps: (String) -> URL? = { ["slack": URL(fileURLWithPath: "/Applications/Slack.app"),
                                        "google chrome": URL(fileURLWithPath: "/Applications/Google Chrome.app"),
                                        "terminal": URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")][appAliases[$0] ?? $0] }
        let yes: [(String, String)] = [
            ("Open YouTube and search lo-fi beats", "https://www.youtube.com/results?search_query=lo-fi%20beats"),
            ("Can you open up YouTube and type in Drake?", "https://www.youtube.com/results?search_query=drake"),
            ("Search YouTube for how to tie a tie.", "https://www.youtube.com/results?search_query=how%20to%20tie%20a%20tie"),
            ("Play Drake on Spotify", "spotify:search:drake"),
            ("Look up AirPods on Amazon please", "https://www.amazon.com/s?k=airpods"),
            ("Google how tall is the Eiffel Tower", "https://www.google.com/search?q=how%20tall%20is%20the%20eiffel%20tower"),
            ("Directions to SFO", "https://maps.apple.com/?daddr=sfo"),
            ("Open GitHub.", "https://github.com"),
            ("Go to nytimes dot com", "https://nytimes.com"),
            ("Open Slack", "/Applications/Slack.app"),
            ("Hey Murmur, open Chrome.", "/Applications/Google%20Chrome.app"),
            ("Open the terminal app", "/System/Applications/Utilities/Terminal.app"),
        ]
        let no = ["How much money do I have in Robinhood?", "Pull up what I did on October 7th", "Show me the uncategorized",
                  "What's on YouTube today?", "Open question: is Rust faster than Go?", "Find photos of Alex",
                  "Request Dune on Seerr", "How do I open a PDF?", "Open my budget",
                  "Show me my spending on Amazon", "Show me my photos in Google", "YouTube is down?", "Find the bug in GitHub",
                  "Google Meet"]
        var failed = 0
        for (q, want) in yes {
            let got: String? = switch detect(q, apps: apps) {
            case .url(let u, _): u.absoluteString
            case .app(let u, _): u.path.replacingOccurrences(of: " ", with: "%20")
            case nil: nil
            }
            if got != want { failed += 1; print("FAIL \(q)\n  want: \(want)\n  got:  \(got ?? "nil")") }
        }
        for q in no where detect(q, apps: apps) != nil { failed += 1; print("FAIL should not act: \(q)") }
        print("ACTIONS selftest: \(yes.count + no.count - failed)/\(yes.count + no.count) passed")
        return failed
    }
    #endif
}
