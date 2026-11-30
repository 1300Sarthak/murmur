import Foundation
import Security

/// Personal finance from the self-hosted dashboard on the tailnet (`fin <cmd> --json` over HTTP). Money questions
/// get live numbers drawn as a native card; the model only phrases an answer from a compact fact summary.
enum Finance {
    // MARK: Detection

    struct Period: Equatable {
        var month: String
        var unsupported = false
        var explicit = false
    }
    /// What a money question is about. Balance questions are scoped to exactly the slice asked for; `gain` means the
    /// user asked how it is doing (up/down/performance) rather than how much it is worth.
    enum Intent: Equatable {
        case holding(String, gain: Bool)
        /// Investments by asset class: "all", "stocks", "crypto", "retirement".
        case invest(String, gain: Bool)
        /// Accounts at one institution or with one nickname ("robinhood", "chase"); `kind` narrows it ("credit" for "my chase card").
        case named(String, kind: String, gain: Bool)
        /// Accounts of one kind ("" all, "debt", "credit", "loan", "cash", "checking", "savings", "hsa", "ira", "401k", "retirement", "brokerage").
        case accounts(String)
        case netWorth(Period)
        case spending(Period, by: String, query: String?)
        case income(Period)
        case saved(Period)
        /// Budget groups vs actuals; `name` narrows to one group or category.
        case budget(Period, name: String?)
        case brief
        /// A list of expense transactions in one month. `filter`: "uncategorized", a category name, or merchant text.
        case txns(Period, filter: String?)

        var period: Period? {
            switch self {
            case .spending(let p, _, _), .income(let p), .saved(let p), .netWorth(let p), .txns(let p, _), .budget(let p, _): p
            default: nil
            }
        }
        var gain: Bool {
            switch self {
            case .holding(_, let g), .invest(_, let g), .named(_, _, let g): g
            default: false
            }
        }
    }

    private static let names: [(String, String)] = [
        ("nvidia", "NVDA"), ("apple", "AAPL"), ("google", "GOOGL"), ("alphabet", "GOOGL"), ("amazon", "AMZN"), ("costco", "COST"),
        ("intel", "INTC"), ("qualcomm", "QCOM"), ("asml", "ASML"), ("sofi", "SOFI"), ("rivian", "RIVN"), ("shopify", "SHOP"),
        ("bitcoin", "BTC"), ("ethereum", "ETH"), ("ether", "ETH"), ("solana", "SOL"), ("ripple", "XRP"), ("dogecoin", "DOGE"), ("tesla", "TSLA"),
        ("microsoft", "MSFT"), ("s&p", "VOO"), ("s and p", "VOO"), ("sp500", "VOO"), ("vanguard 500", "VOO"), ("nasdaq", "QQQ"),
        ("meta", "META"), ("netflix", "NFLX"), ("palantir", "PLTR"), ("amd", "AMD"), ("broadcom", "AVGO"),
    ]
    private static let spoken: Set<String> = ["nvda", "aapl", "googl", "amzn", "intc", "qcom", "sofi", "rivn", "btc", "voo", "eth",
                                              "qqq", "qqqm", "schd", "vxus", "vxf", "tsla", "msft", "xrp", "asml", "vti", "doge", "pltr"]
    private static let notTickers: Set<String> = ["my", "the", "any", "this", "that", "of", "in", "our", "your", "a", "an", "much", "many",
                                                  "all", "stock", "stocks", "some", "what", "how", "bank", "total", "it", "them", "those",
                                                  "money", "cash", "coin", "coins", "card", "cards", "loan", "loans", "debt", "chase", "amex",
                                                  "citi", "ally", "these", "there", "here", "now", "today", "so", "far", "it's", "both"]
    static let cryptoSymbols: Set<String> = ["BTC", "ETH", "SOL", "XRP", "DOGE", "ADA", "AVAX", "LTC", "DOT", "MATIC", "POL", "SHIB", "LINK",
                                             "USDC", "USDT", "BCH", "XLM", "ATOM", "UNI", "PEPE", "SUI", "TRX", "TON", "HBAR", "BNB", "APT", "ARB", "OP"]
    private static let accountKinds: [(String, [String])] = [
        ("hsa", ["hsa", "health savings"]), ("401k", ["401k", "401 k", "401(k)", "four oh one k", "403b", "403(b)"]),
        ("ira", ["roth", "ira", "roth ira", "traditional ira"]), ("retirement", ["retirement", "retirement accounts?"]),
        ("savings", ["savings", "savings accounts?", "hysa", "high yield"]), ("checking", ["checking"]),
        ("credit", ["credit cards?", "card balances?", "credit balances?"]), ("loan", ["loans?", "student loans?", "mortgage", "car loan"]),
        ("cash", ["cash", "liquid", "in the bank", "bank accounts?", "spendable", "on hand"]), ("brokerage", ["brokerage", "brokerage accounts?"]),
    ]
    /// Institutions and card names people say instead of an account type. (key, display, spoken aliases)
    static let institutions: [(String, String, [String])] = [
        ("robinhood", "Robinhood", ["robinhood", "robin hood"]), ("fidelity", "Fidelity", ["fidelity"]), ("schwab", "Schwab", ["schwab", "charles schwab"]),
        ("vanguard", "Vanguard", ["vanguard"]), ("coinbase", "Coinbase", ["coinbase", "coin base"]), ("kraken", "Kraken", ["kraken"]),
        ("chase", "Chase", ["chase"]), ("amex", "American Express", ["amex", "american express"]), ("discover", "Discover", ["discover card", "discover account", "my discover"]),
        ("capital one", "Capital One", ["capital one", "cap one"]), ("wells fargo", "Wells Fargo", ["wells fargo"]),
        ("bank of america", "Bank of America", ["bank of america", "bofa"]), ("citi", "Citi", ["citi", "citibank"]), ("ally", "Ally", ["ally"]),
        ("marcus", "Marcus", ["marcus"]), ("wealthfront", "Wealthfront", ["wealthfront"]), ("betterment", "Betterment", ["betterment"]),
        ("etrade", "E*Trade", ["etrade", "e trade", "e-trade"]), ("webull", "Webull", ["webull"]), ("apple card", "Apple Card", ["apple card"]),
        ("venmo", "Venmo", ["venmo"]), ("paypal", "PayPal", ["paypal", "pay pal"]), ("cash app", "Cash App", ["cash app"]), ("sofi", "SoFi", ["sofi"]),
        ("sapphire", "Sapphire", ["sapphire"]), ("freedom", "Freedom", ["chase freedom", "freedom card", "freedom unlimited"]),
        ("nelnet", "Nelnet", ["nelnet"]), ("mohela", "MOHELA", ["mohela"]), ("navient", "Navient", ["navient"]), ("us bank", "U.S. Bank", ["us bank", "u.s. bank"]),
        ("pnc", "PNC", ["pnc"]), ("usaa", "USAA", ["usaa"]), ("navy federal", "Navy Federal", ["navy federal"]), ("bilt", "Bilt", ["bilt"]),
    ]
    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    private static let numberWords = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10]

    private static func has(_ q: String, _ pattern: String) -> Bool { q.range(of: pattern, options: .regularExpression) != nil }
    private static func word(_ w: String) -> String { #"\b"# + NSRegularExpression.escapedPattern(for: w).replacingOccurrences(of: #"s\?"#, with: "s?") + #"(?![\w])"# }

    /// Capture groups (index 0 = whole match) of the first match, or nil.
    private static func rx(_ l: String, _ p: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: p), let m = re.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: l).map { String(l[$0]) } ?? "" }
    }

    /// Lowercased, curly quotes straightened, "what's" kept as one word.
    private static func norm(_ q: String) -> String {
        q.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
    }

    /// Which ticker the question is about, from company names, spoken tickers, or "<word> stock".
    static func symbol(in q: String) -> String? {
        let l = norm(q)
        if let n = names.first(where: { has(l, #"\b"# + NSRegularExpression.escapedPattern(for: $0.0) + #"\b"#) }) { return n.1 }
        let words = l.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        if let s = words.first(where: spoken.contains) { return s.uppercased() }
        if let g = rx(l, #"\b([a-z]{2,5})\s+(?:stock|shares|share|etf|coin)\b"#) ?? rx(l, #"\b(?:up|down|position|invested|stake)\s+(?:on|in)\s+([a-z]{2,5})\b"#),
           !notTickers.contains(g[1]) { return g[1].uppercased() }
        return nil
    }

    static func accountKind(in l: String) -> String? {
        accountKinds.first { $0.1.contains { has(l, word($0)) } }?.0
    }

    static func institution(in l: String) -> String? {
        institutions.first { $0.2.contains { has(l, #"\b"# + NSRegularExpression.escapedPattern(for: $0) + #"\b"#) } }?.0
    }

    /// "how much am I down", "how's my crypto doing", "what's my return": performance rather than value.
    static func isGain(_ l: String) -> Bool {
        if has(l, #"\b(down payment|up to|set up|pay down|paid down|down to)\b"#) { return false }
        return has(l, #"\b(up|down|gains?|gained|loss|losses|lost|losing|profits?|returns?|performance|performing|perform|doing|underwater|in the (red|green)|made|make|making)\b"#)
            || (has(l, #"\bhow('s| is| are| has| have)\b"#) && !has(l, #"\bhow (much|many)\b"#))
    }

    /// The calendar month a question refers to. Ranges ("last year", "in 2025", "last week") are flagged unsupported
    /// rather than silently answered with the current month.
    static func period(in q: String, now: Date = Date()) -> Period {
        let l = q.lowercased()
        let cal = Calendar.current
        func ym(_ d: Date) -> String { DateFormatter.ym.string(from: d) }
        let year = rx(l, #"\b((?:19|20)\d{2})\b"#)?[1]
        if let m = months.firstIndex(where: { has(l, #"\b"# + $0 + #"\b"#) && !($0 == "may" && has(l, #"\bmay i\b|\bmay be\b"#)) }) {
            var c = cal.dateComponents([.year, .month], from: now)
            if let y = year.flatMap(Int.init) { c.year = y } else if m + 1 > c.month! { c.year! -= 1 }
            c.month = m + 1
            return Period(month: ym(cal.date(from: c)!), explicit: true)
        }
        if has(l, #"\b(last|previous|past) month\b|\blast month's\b"#) { return Period(month: ym(cal.date(byAdding: .month, value: -1, to: now)!), explicit: true) }
        if let g = rx(l, #"\b(a|an|one|two|three|four|five|six|seven|eight|nine|ten|\d+)\s+months?\s+ago\b"#),
           let n = numberWords[g[1]] ?? Int(g[1]) { return Period(month: ym(cal.date(byAdding: .month, value: -n, to: now)!), explicit: true) }
        if has(l, #"\b(this month|this month's|so far|currently|month to date)\b"#) { return Period(month: ym(now), explicit: true) }
        if year != nil || has(l, #"\b(today|yesterday|tonight|this week|last week|this year|last year|ytd|year to date|quarter|weekly|annual|annually|all time|(last|past)\s+(\d+\s+)?(days?|weeks?|years?))\b"#) {
            return Period(month: ym(now), unsupported: true, explicit: true)
        }
        return Period(month: ym(now))
    }

    private static let slowText = "Finance dashboard is taking too long — try again."
    private static let unsupportedText = "I can only look up one calendar month at a time, like \"last month\" or \"in March\"."

    /// True for questions that lean on what was just shown ("and last month?", "show me those", "why is it so high").
    static func isFollowUp(_ q: String) -> Bool {
        let l = q.lowercased()
        if Weather.isWeatherQuestion(q) { return false }
        if has(l, #"\b(weather|forecast|news|score|recipe|translate|define|joke|time is it|who is|who was|what is a|how do i|how to)\b"#) { return false }
        // It must point back at the data: a leading "and/what about…", or a reference to what was shown.
        return has(l, #"^\s*(and|what about|how about|why|which one|then)\b|\b(those|them|these|that one|the rest|more detail|break (it|that|them) down|show me (it|that|those))\b"#)
    }

    static func detect(_ q: String, previous: Intent? = nil, now: Date = Date()) -> Intent? {
        // Photo/video questions belong to Photos, even when they mention a company ("photos of my Tesla").
        if has(q.lowercased(), #"\b(photos?|pictures?|pics|videos?|immich|selfies?)\b"#) { return nil }
        if let i = fresh(q, now: now, ctx: previous != nil) {
            // "show me the uncategorized" right after an October spending card means October.
            if case .txns(let p, let f) = i, !p.explicit, let pp = previous?.period, !pp.unsupported { return .txns(pp, filter: f) }
            return i
        }
        return followUp(q, previous: previous, now: now)
    }

    private static let periodWords = #"\b(this|last|past) (month|year)\b|\b(\#(months.joined(separator: "|")))\b|\b(19|20)\d{2}\b"#

    private static let techWords = #"\b(sql|code|python|swift|api|database|table|schema|columns?|spreadsheet|excel|csv|files?|folders?|desktop|notes?|documents?|docs|emails?|photos?|tasks?|bank statement|how to|show me how)\b"#
    private static let genericPlaces: Set<String> = ["store", "stores", "shop", "shops", "place", "places", "there", "somewhere", "online", "something", "anything", "stuff", "things", "mall", "market", "the", "a", "an", "that", "this"]

    private static func cleanFilter(_ f: String) -> String? {
        let t = f.trimmingCharacters(in: CharacterSet(charactersIn: " ?.!,"))
        let words = t.split(separator: " ").map { $0.lowercased() }
        return words.isEmpty || words.allSatisfy(genericPlaces.contains) ? nil : t
    }

    /// "show me the uncategorized", "list my food & dining transactions", "what did I buy at costco".
    /// `ctx`: the conversation is already about finance, so a bare "the uncategorized" is about transactions.
    private static func txnsIntent(_ l: String, _ p: Period, ctx: Bool) -> Intent? {
        if has(l, techWords) { return nil }
        let personal = has(l, #"\b(i|i've|my|we|our)\b"#)
        if has(l, #"\buncategori[sz]ed\b"#), has(l, #"\b(show|list|see|display|what|which|find|pull|any|how many|are there)\b|\b(transactions?|purchases?|charges?|spending|spent|expenses?)\b"#),
           ctx || personal || p.explicit || has(l, #"\b(transactions?|purchases?|charges?|spending|spent|expenses?)\b"#) {
            return .txns(p, filter: "uncategorized")
        }
        let noun = #"(?:transactions?|purchases?|charges?|expenses?|txns?)"#
        if let g = rx(l, #"\bwhat (?:did|have) (?:i|we) (?:buy|bought|purchase|purchased)\s+(?:at|from)\s+(.+?)(?=\s+(?:this|last|in|during|so far)\b|[?.!]*$)"#) {
            return cleanFilter(g[1]).map { .txns(p, filter: $0) }
        }
        if let g = rx(l, #"^(?:please\s+|can you\s+|could you\s+)*(?:show|list|display|see|pull up|give)(?:\s+me)?\s+(?:all\s+)?(?:of\s+)?(?:(.+?)\s+)?"# + noun + #"\b(.*)$"#) {
            guard personal || p.explicit || ctx else { return nil }
            var sub = g[1].replacingOccurrences(of: periodWords, with: " ", options: .regularExpression)
            sub = sub.replacingOccurrences(of: #"\b(all|my|the|your|our|of|in|from|recent|latest|every|for|at|on)\b"#, with: " ", options: .regularExpression)
                .split(separator: " ").joined(separator: " ")
            if sub.count > 40 { return nil }
            var rest = g[2].replacingOccurrences(of: periodWords, with: " ", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " ?.!,"))
            rest = rest.split(separator: " ").joined(separator: " ")
            if has(rest, #"^(in|during|so far)?$"#) || rest == "in" { rest = "" }
            var merchant: String?
            if let m = rx(rest, #"^(?:at|from)\s+(.+)$"#) { merchant = cleanFilter(m[1].replacingOccurrences(of: #"\s+(in|during)$"#, with: "", options: .regularExpression)); if merchant == nil { return nil } }
            else if !rest.isEmpty, !has(rest, #"^(in|during)$"#) { return nil }
            return .txns(p, filter: merchant ?? (sub.isEmpty ? nil : sub))
        }
        return nil
    }

    private static let spendWords = #"\b(spend|spent|spending|expenses?|blew|blown)\b|\bwhere (is|does|did) (all )?(my|our) money go"#
    /// Words before "spending"/"expenses" that don't name what was spent on ("my total spending", "monthly expenses").
    private static let spendStop: Set<String> = ["my", "our", "the", "total", "monthly", "overall", "biggest", "top", "all", "much", "is", "was", "what's", "whats",
                                                 "what", "how", "s", "this", "last", "month's", "months", "current", "net", "gross", "of", "in", "and", "your", "card", "credit", "daily"]

    /// What a spending question is about: "on food", "at costco", "eating out", "my amazon spending".
    private static func spendQuery(_ l: String, personal: Bool) -> (query: String?, at: Bool) {
        if let g = rx(l, #"\b(?:spend|spent|spending|blew|blown)\s+(?:the\s+)?(?:most\s+|more\s+|less\s+)?(?:money\s+|so much\s+|a lot\s+|in total\s+)?(on|at|for|in)\s+(.+?)(?=\s+(?:this|last|in|during|so far|over|since|\d+ months?|a month|per month|each month|every month)\b|[?.!]*$)"#),
           !(g[1] == "in" && has(g[2], #"^(total|all|\w+ (?:19|20)\d\d)$"#)) {
            var o = g[2].replacingOccurrences(of: #"^(the|my|all|any|our)\s+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: " ?.!"))
            if has(o, #"^(this|last|in|during|so far|most|average|\d+ months?|total|(\w+\s+)?(19|20)\d\d)\b"#) || o.isEmpty || months.contains(o) { o = "" }
            if g[1] == "in", !o.isEmpty, months.contains(where: { o.hasPrefix($0) }) { o = "" }
            return (o.isEmpty ? nil : o, g[1] == "at")
        }
        if let g = rx(l, #"\b(?:spend|spent|spending)\s+(eating out|dining out|going out|takeout|take out|shopping)\b"#) { return (g[1], false) }
        // "my food spending": only for the user's own spending, so "list expenses for a trip" stays out.
        if personal, let g = rx(l, #"((?:[a-z&'.]+\s+){0,2})(?:spending|expenses)\b"#) {
            let words = g[1].split(separator: " ").map(String.init).filter { !spendStop.contains($0) }
            if !words.isEmpty, !words.contains(where: { has($0, #"^(19|20)\d\d$"#) || months.contains($0) }) { return (words.joined(separator: " "), false) }
        }
        return (nil, false)
    }

    private static func fresh(_ q: String, now: Date, ctx: Bool = false) -> Intent? {
        let l = norm(q)
        let personal = has(l, #"\b(i|i'm|im|i've|my|me|mine|am i|we|our)\b"#)
        if has(l, #"\b(how (do|can|should|would) i|how to|tell me about|what should|should i|can you (make|write|tell)|what is an?|what are)\b"#)
            && !has(l, #"\bwhat are my\b|\bhow (do|can) i (stand|look)\b"#) { return nil }
        let p = period(in: q, now: now)
        if has(l, #"\bnet worth\b|\bhow much am i worth\b|\bwhat am i worth\b|\bwhat's my worth\b"#) { return .netWorth(p) }
        if let t = txnsIntent(l, p, ctx: ctx) { return t }
        if has(l, #"\b(budgets?|budgeted|over budget|under budget|on budget|left to spend|can i still spend|allowance|spend (per|a) day)\b"#),
           personal || ctx, !has(l, #"\b(make|create|set up|build|plan)\b.*\bbudget\b"#) {
            let name = rx(l, #"\b(?:my|the|our)\s+([a-z&' ]{2,25}?)\s+budget\b"#).map { $0[1] }.flatMap { has($0, #"^(monthly|total|overall|whole|entire)$"#) ? nil : $0 }
            return .budget(p, name: name)
        }
        if has(l, spendWords), !has(l, #"\b(spen[dt]|spending)\s+(\w+\s+){0,2}(hours?|minutes?|days?|weeks?|weekends?|time|years?|nights?)\b"#),
           !has(l, #"\b(spend|spent|spending)\b.*\b(stocks?|crypto|bitcoin|invest(ing|ed)?)\b"#) {
            let (query, at) = spendQuery(l, personal: personal)
            if personal || p.explicit || query != nil,
               query != nil || p.explicit || has(l, #"\b(money|how much|total|most|biggest|top|where|expenses?|\$)"#) {
                let by = query == nil && (at || has(l, #"\b(merchants?|stores?|vendors?|shops?)\b|\bwhere did (i|we) (spend|shop)"#)) ? "merchant"
                    : query == nil && has(l, #"\bcards?\b"#) ? "card" : "category"
                return .spending(p, by: by, query: query)
            }
        }
        let invested = symbol(in: q) != nil || has(l, #"\b(crypto|stocks?|portfolio|investments?|robinhood|coinbase|brokerage|shares)\b"#)
        if !invested, has(l, #"\b(saved|save|savings rate)\b"#), has(l, #"\bhow much\b|\bdid (i|we) save\b|\bsavings rate\b|\bam i saving\b"#),
           !has(l, #"\bin (my|the) savings\b|\bsavings account\b"#) { return .saved(p) }
        if !invested, has(l, #"\b(income|paycheck|paychecks|salary|take.?home|burn rate|get paid|got paid|earnings)\b"#) && (personal || p.explicit)
            || !invested && has(l, #"\bhow much\b.*\b(i|we)\s+(make|made|earn|earned|take home|bring in|brought in)\b"#) { return .income(p) }
        if personal || has(l, #"\b(accounts?|balances?)\b"#), let s = slice(l, gain: isGain(l), loose: false) { return s }
        if has(l, #"\b(account balances?|my accounts|bank balance|how much money|my balances?|everything i have)\b"#) { return .accounts("") }
        if personal, has(l, #"\b(my (money|finances|financial situation)|afford|financial(ly)?|how am i doing)\b"#) { return .brief }
        return nil
    }

    /// The balance/gain slice a question names: debt, a ticker, crypto, stocks, an institution, an account type, investments.
    /// `loose` (a follow-up like "what about tesla?") skips the "is this about money" checks.
    private static func slice(_ l: String, gain: Bool, loose: Bool) -> Intent? {
        let inst = institution(in: l)
        let moneyish = loose || has(l, #"\b(how much|how's|how is|how are|what's|whats|what is|accounts?|balances?|money|worth|have (in|at|on)|owe|in my|up|down|gains?|lost|loss|doing|value|total|holding|hold|own|left)\b"#)
        if !has(l, #"\btax(es)?\b|\bowes? (me|us)\b|\bwho owes\b|\bi owe (him|her|them|you)\b"#),
           has(l, #"\b(debts?|owe|owed|owing|liabilit(y|ies)|in the hole|pay off|paid off)\b"#) {
            if let i = inst { return .named(i, kind: has(l, #"\b(credit|cards?)\b"#) ? "credit" : "", gain: false) }
            if has(l, #"\b(credit|cards?)\b"#) { return .accounts("credit") }
            if has(l, #"\b(loans?|mortgage)\b"#) { return .accounts("loan") }
            return .accounts("debt")
        }
        let stockWords = has(l, #"\b(stocks?|shares?|position|etf|ticker)\b"#)
        let holdingWords = loose || gain || has(l, #"\b(own|have|hold|holding|holdings|shares?|stock|stocks|position|worth|invested|invest|stake|value)\b"#)
        if let s = symbol(in: l), holdingWords, inst == nil || stockWords { return .holding(s, gain: gain) }
        if has(l, #"\b(crypto|cryptos|cryptocurrency|cryptocurrencies|altcoins?)\b"#), moneyish { return .invest("crypto", gain: gain) }
        // Institution names double as verbs and names ("chase him down"), so they need a money word, not just up/down.
        if let i = inst, loose || has(l, #"\b(how much|how's|how is|how are|what's|whats|what is|accounts?|balances?|money|worth|have (in|at|on)|owe|in my|gains?|lost|loss|doing|value|total|(up|down) (on|in|with))\b"#) {
            let k = has(l, #"\b(credit|cards?)\b"#) ? "credit" : has(l, #"\bchecking\b"#) ? "checking" : has(l, #"\bsavings\b"#) ? "savings" : ""
            return .named(i, kind: k, gain: gain)
        }
        if let k = accountKind(in: l), !has(l, #"\b(plan|goal|rate|score|tips?|apy|limit|interest)\b"#), moneyish {
            if gain, ["ira", "401k", "retirement", "brokerage"].contains(k) { return .invest(k == "brokerage" ? "stocks" : "retirement", gain: true) }
            return .accounts(k)
        }
        if has(l, #"\b(stocks|equities|stock portfolio|my stock|the stocks i)\b"#), moneyish { return .invest("stocks", gain: gain) }
        if has(l, #"\b(portfolio|investments?|holdings|invested|investing)\b"#), moneyish { return .invest("all", gain: gain) }
        if !loose, has(l, #"\b(how much|balance|owe|worth|money|have (in|on)|left)\b"#),
           let g = rx(l, #"\bmy\s+([a-z0-9&' ]{3,20}?)\s+(?:account|card)\b"#), !has(g[1], #"^(bank|credit|debit|main|other|new|old|financial|first|second)$"#) {
            return .named(g[1], kind: has(l, #"\bcard\b"#) ? "credit" : "", gain: gain)
        }
        return nil
    }

    /// "and last month?" / "what about checking?" after a finance question: keep the intent kind, swap the detail.
    private static func followUp(_ q: String, previous: Intent?, now: Date) -> Intent? {
        guard let prev = previous, q.split(separator: " ").count <= 9 else { return nil }
        let l = norm(q)
        let p = period(in: q, now: now)
        // "show me those" after a spending card: the underlying transactions.
        if has(l, #"\b(show|list|see|display)\b.*\b(those|them|these|all of them|everything|the transactions)\b"#), let pp = prev.period, !pp.unsupported {
            if case .spending(_, _, let query) = prev { return .txns(p.explicit ? p : pp, filter: query) }
            if case .txns(_, let f) = prev { return .txns(p.explicit ? p : pp, filter: f) }
        }
        let gain = prev.gain || isGain(l)
        switch prev {
        case .txns(_, let f): return p.explicit ? .txns(p, filter: f) : nil
        case .spending(let pp, let by, let query):
            if p.explicit { return .spending(p, by: by, query: query) }
            // "what about groceries?" keeps the month and swaps what was spent on.
            if let g = rx(l, #"^\s*(?:and|what about|how about)\s+(?:on\s+|at\s+|for\s+)?(?:my\s+|the\s+)?([a-z][a-z&' ]{1,30}?)\s*\??$"#),
               let c = cleanFilter(g[1]), !has(c, #"^(it|that|this|them|those|everything|total)$"#) { return .spending(pp, by: "category", query: c) }
            return nil
        case .income: return p.explicit ? .income(p) : nil
        case .saved: return p.explicit ? .saved(p) : nil
        case .budget(_, let n): return p.explicit ? .budget(p, name: n) : nil
        case .holding, .invest, .named, .netWorth, .accounts, .brief:
            if let s = slice(l, gain: gain, loose: true) { return s }
            if case .holding = prev { return nil }
            if case .invest = prev { return nil }
            if case .named = prev { return nil }
            return p.explicit ? .netWorth(p) : nil
        }
    }

    // MARK: Results

    struct Position { let symbol: String, value: Int, gain: Int?, pct: Double? }
    struct Holding {
        struct Part { let account: String, shares: Double, value: Int, gain: Int? }
        let symbol: String, name: String, shares: Double, value: Int, cost: Int?, gain: Int?, pct: Double?, parts: [Part], asOf: Date?
        /// Shares that have a cost basis; gain and average cost cover only these.
        let costedShares: Double
        var uncosted: Double { max(0, shares - costedShares) }
        var avgCost: Int? { cost.flatMap { costedShares > 0 ? Int((Double($0) / costedShares).rounded()) : nil } }
    }
    /// Investments, whole or one asset class. `invested`/`cash` split only for the whole portfolio.
    struct Portfolio {
        let title: String, total: Int, invested: Int, cash: Int, positions: Int, top: [Position], asOf: Date?
        var gain: Int? = nil
        var pct: Double? = nil
        /// Value with no cost basis, so outside `gain`.
        var uncosted = 0
        var showGainFirst = false
    }
    struct Account {
        var id = -1
        var name: String
        var institution = ""
        var type: String
        var balance: Int
        var isAsset: Bool
    }
    /// `title` nil: the whole net worth. Otherwise only `focus` accounts are the answer and `total` is their sum
    /// (assets positive, debts as a positive amount owed when `owed`).
    struct Accounts {
        let net: Int, assets: Int, liabilities: Int, list: [Account], focus: Set<String>, kind: String
        var title: String? = nil
        var total = 0
        var owed = false
        var gain: Int? = nil
        var pct: Double? = nil
    }
    struct Spending {
        let month: String, monthLabel: String, current: Bool, spent: Int, income: Int?, by: String, rows: [(name: String, cents: Int)], match: String?, burnPct: Double?, saved: Int?
        /// Rows the question asked about, when it named a category or merchant.
        var hits: [(name: String, cents: Int)]? = nil
        var savedFirst = false
    }
    struct Txn { let date: String, name: String, cents: Int, category: String }
    struct Txns { let title: String, monthLabel: String, count: Int, total: Int, rows: [Txn], more: Int }
    struct Budget {
        struct Line { let name: String, spent: Int, limit: Int }
        let monthLabel: String, spent: Int, limit: Int, lines: [Line], day: Int?, days: Int?
        var title = "Budget"
        var remaining: Int { limit - spent }
    }
    enum Card { case holding(Holding), portfolio(Portfolio), accounts(Accounts), spending(Spending), txns(Txns), budget(Budget), note(String), offline, none }

    struct Result {
        var card: Card
        var facts: String
        /// Deterministic one-line answer built straight from the data; also the fallback if the model is down.
        var answer: String
        /// No model call: the answer is already complete (errors, unsupported periods, history lookups, scoped balances).
        var final = false
        var offline = false
        /// Sign of the headline gain (1 up, -1 down), so a model can't flip it.
        var direction: Int?
    }

    private static func note(_ text: String) -> Result { Result(card: .note(text), facts: text, answer: text, final: true) }
    private static func sign(_ g: Int?) -> Int? { g.map { $0 == 0 ? 0 : $0 > 0 ? 1 : -1 } }

    static func systemPrompt(_ r: Result) -> String {
        """
        You are a fast assistant the user talks to by voice. Their question was transcribed from speech. Answer in 1-2 short \
        sentences using ONLY the figures below. Lead with the number that answers exactly what they asked (if they asked \
        about one account, asset or category, talk only about that, not their overall finances). Quote dollar amounts and \
        percentages exactly as written; never compute new numbers, round, or invent any. The user already sees a card with \
        the details, so give just the takeaway. If the data doesn't answer the question, say so. No Markdown. \
        It is now \(Date().formatted(date: .complete, time: .shortened)).

        Finance data (just fetched):
        \(r.facts)
        """
    }

    /// For follow-ups in a conversation that already showed data: answer only from what was shown, or say it isn't there.
    static func followUpPrompt(_ facts: String) -> String {
        """
        You are a fast assistant the user talks to by voice, continuing a conversation about their own data. Answer in 1-3 \
        short sentences using ONLY the data below and the conversation so far. Never guess or invent figures, transactions, \
        or categories. If the data below doesn't contain the answer, say exactly what you can't see and suggest a question \
        that would fetch it (for example "show my uncategorized transactions in October"). No Markdown. \
        It is now \(Date().formatted(date: .complete, time: .shortened)).

        Data shown so far:
        \(facts.isEmpty ? "(none)" : facts)
        """
    }

    /// Facts-only variant for homelab skills (no direction info).
    static func numbersGrounded(_ text: String, facts: String) -> Bool {
        let known = numbers(facts)
        let year = Double(Calendar.current.component(.year, from: Date()))
        return numbers(text).allSatisfy { n in
            n == year || known.contains { abs(n - $0) <= max(0.0051, $0 * 0.01) || abs(n - $0.rounded()) < 0.001 }
        }
    }

    private static func numbers(_ s: String) -> [Double] {
        let t = s.replacingOccurrences(of: ",", with: "")
        return (try? NSRegularExpression(pattern: #"\d+(?:\.\d+)?"#))?.matches(in: t, range: NSRange(t.startIndex..., in: t))
            .compactMap { Range($0.range, in: t).flatMap { Double(t[$0]) } } ?? []
    }

    /// True when every number in `text` is in the data (exact, within 1%, or rounded to a whole number) and any
    /// up/down wording agrees with the data, so a model can't slip in an invented figure.
    static func numbersGrounded(_ text: String, in r: Result) -> Bool {
        let known = numbers(r.facts) + numbers(r.answer)
        let year = Double(Calendar.current.component(.year, from: Date()))
        let ok = numbers(text).allSatisfy { n in
            n == year || known.contains { abs(n - $0) <= max(0.0051, $0 * 0.01) || abs(n - $0.rounded()) < 0.001 }
        }
        let l = text.lowercased()
        let upWord = has(l, #"\b(up|gained|gain|higher|profit)\b"#), downWord = has(l, #"\b(down|lost|loss|lower|dropped)\b"#)
        if r.direction == 1, downWord, !upWord { return false }
        if r.direction == -1, upWord, !downWord { return false }
        return ok
    }

    // MARK: Fetch

    enum FetchError: Error { case unreachable, slow, signedOut, server(String) }

    /// Overridable so --fintest can read fixtures instead of the network.
    static var loader: ((String, [String: String]) async throws -> Any)?

    static var baseURL: String {
        let s = Prefs.financeURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.hasSuffix("/") ? String(s.dropLast()) : s
    }

    /// Keychain account for Murmur's read-only device key. The dashboard accepts it as a Bearer token on
    /// GET /api/fin/* when its FIN_DEVICE_TOKEN matches, so no password or browser session is involved.
    static let tokenAccount = "finance-device-token"

    /// The device key, made on first use (32 random bytes, hex) so Settings can show it for the server.
    static var deviceToken: String {
        if let t = Keychain.get(tokenAccount), !t.isEmpty { return t }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return "" }
        let t = bytes.map { String(format: "%02x", $0) }.joined()
        return Keychain.set(tokenAccount, t) ? t : ""
    }

    private static func get(_ cmd: String, _ params: [String: String] = [:]) async throws -> Any {
        if let loader { return try await loader(cmd, params) }
        return try await fetch(cmd, params)
    }

    private static func fetch(_ cmd: String, _ params: [String: String]) async throws -> Any {
        guard var c = URLComponents(string: "\(baseURL)/api/fin/\(cmd)") else { throw FetchError.server("bad dashboard URL") }
        c.queryItems = params.sorted { $0.key < $1.key }.map { .init(name: $0.key, value: $0.value) }
        guard let url = c.url else { throw FetchError.server("bad dashboard URL") }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        let token = deviceToken
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) }
        catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch let e as URLError where e.code == .timedOut { throw FetchError.slow }
        catch { throw FetchError.unreachable }
        let obj = try? JSONSerialization.jsonObject(with: data)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw FetchError.signedOut }
        guard code == 200, let obj else {
            throw FetchError.server((obj as? [String: Any])?["error"] as? String ?? (code == 200 ? "unexpected response" : "HTTP \(code)"))
        }
        return obj
    }

    static func test() async -> Bool { (try? await get("overview")) != nil }

    /// Races `op` against a deadline so one slow call can't hang the Ask flow.
    private static func withDeadline<T: Sendable>(_ seconds: Double, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { g in
            g.addTask(operation: op)
            g.addTask { try await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); throw FetchError.slow }
            defer { g.cancelAll() }
            return try await g.next()!
        }
    }

    /// nil when the ask was cancelled (never an "offline" card for a cancelled fetch).
    static func run(_ intent: Intent) async -> Result? {
        if loader == nil, baseURL.isEmpty { return note("Set your finance dashboard URL in Settings → Finance.") }
        do {
            let r = try await withDeadline(10) { try await execute(intent) }
            return Task.isCancelled ? nil : r
        } catch {
            if error is CancellationError || Task.isCancelled { return nil }
            if case FetchError.server(let m) = error { return Result(card: .note("Finance dashboard error: \(m)"), facts: "", answer: "Finance dashboard error: \(m)", final: true) }
            if case FetchError.signedOut = error {
                let m = "The dashboard doesn't know Murmur's device key yet. Copy it from Settings → Finance into the server's FIN_DEVICE_TOKEN"
                return Result(card: .note(m), facts: "", answer: m, final: true)
            }
            if case FetchError.slow = error { return Result(card: .note(slowText), facts: "", answer: slowText, final: true) }
            return Result(card: .offline, facts: "", answer: "Finance dashboard not reachable — is Tailscale on?", final: true, offline: true)
        }
    }

    private static func execute(_ intent: Intent) async throws -> Result {
        switch intent {
        case .holding(let s, let g):
            var any = try await get("holdings", ["symbol": s])
            // Exchanges list crypto as "BTC-USD"; the server's --symbol filter is exact, so look again by base symbol.
            if holdingRows(any).isEmpty, cryptoSymbols.contains(s) { any = try await get("holdings") }
            return holding(any, s, gainFirst: g)
        case .invest(let scope, let g):
            async let h = get("holdings"), a = try? get("accounts")
            return invest(try await h, accounts: await a, scope: scope, gainFirst: g)
        case .named(let term, let kind, let g):
            async let a = get("accounts"), h = try? get("holdings")
            return named(try await a, holdings: await h, term: term, kind: kind, gainFirst: g)
        case .netWorth(let p) where p.unsupported: return note(unsupportedText)
        case .netWorth(let p) where p.month != DateFormatter.ym.string(from: Date()): return pastNetWorth(try await get("brief"), month: p.month)
        case .netWorth:
            async let a = get("accounts"), o = try? get("overview")
            return accounts(try await a, overview: await o, kind: "")
        case .accounts(let k):
            async let a = get("accounts"), o = try? get("overview")
            return accounts(try await a, overview: await o, kind: k)
        case .spending(let p, _, _) where p.unsupported, .income(let p) where p.unsupported, .saved(let p) where p.unsupported,
             .budget(let p, _) where p.unsupported:
            return note(unsupportedText)
        case .spending(let p, let by, let q):
            let m = p.month
            async let fl = flow(m)
            if by == "category" {
                let cat = try await get("spending", ["month": m])
                if let q, matchRows(rows(cat), q).isEmpty, let mer = try? await get("spending", ["month": m, "by": "merchant", "limit": "200"]), !matchRows(rows(mer), q).isEmpty {
                    return spending(mer, cash: cat, month: m, by: "merchant", query: q, flow: await fl)
                }
                return spending(cat, cash: cat, month: m, by: by, query: q, flow: await fl)
            }
            async let r = get("spending", ["month": m, "by": by, "limit": q == nil ? "10" : "200"]), cat = try? get("spending", ["month": m])
            return spending(try await r, cash: await cat, month: m, by: by, query: q, flow: await fl)
        case .income(let p), .saved(let p):
            async let cat = try? get("spending", ["month": p.month]), fl = flow(p.month)
            guard let f = await fl else { throw FetchError.server("no income data for \(monthName(p.month))") }
            let c = await cat
            var saved = false
            if case .saved = intent { saved = true }
            return spending(c ?? [String: Any](), cash: c, month: p.month, by: "category", query: nil, flow: f, income: true, savedFirst: saved)
        case .budget(let p, let name): return budget(try await get("budgets", ["month": p.month]), month: p.month, name: name)
        case .brief: return brief(try await get("brief"))
        case .txns(let p, _) where p.unsupported: return note(unsupportedText)
        case .txns(let p, let f): return txns(try await get("txns", ["month": p.month, "limit": "1000"]), month: p.month, filter: f)
        }
    }


    /// THE month definition for every answer: overview's `flow` (take-home, net spend, saved), else the brief's row for that month.
    private static func flow(_ m: String) async -> [String: Any]? {
        if let ov = try? await get("overview", ["month": m]), let f = (ov as? [String: Any])?["flow"] as? [String: Any], f["month"] as? String == m { return f }
        return ((try? await get("brief")).flatMap { ($0 as? [String: Any])?["flow"] as? [[String: Any]] })?.first { $0["month"] as? String == m }
    }

    // MARK: Parsing

    private static func cents(_ v: Any?) -> Int { (v as? NSNumber).map { Int($0.doubleValue.rounded()) } ?? 0 }
    private static func opt(_ v: Any?) -> Int? { (v as? NSNumber).map { Int($0.doubleValue.rounded()) } }
    private static func date(_ v: Any?) -> Date? {
        guard let s = v as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    static func usd(_ c: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return (c < 0 ? "-$" : "$") + (f.string(from: NSNumber(value: Double(abs(c)) / 100)) ?? "0.00")
    }

    static func shareText(_ s: Double) -> String {
        func trim(_ x: String) -> String { var t = x; while t.contains("."), t.hasSuffix("0") || t.hasSuffix(".") { t.removeLast() }; return t }
        let t = trim(String(format: s >= 100 ? "%.2f" : s >= 1 ? "%.4f" : "%.8f", s))
        return t == "0" && s > 0 ? String(format: "%g", s) : t
    }

    static func pctText(_ p: Double) -> String { String(format: "%+.1f%%", p) }

    private static func gainPhrase(_ gain: Int, _ pct: Double?) -> String {
        let p = pct.map { " (\(pctText($0)))" } ?? ""
        return gain == 0 ? "flat" : "\(gain > 0 ? "up" : "down") \(usd(abs(gain)))\(p)"
    }

    /// "Example Credit Card **1234 (1234)" -> "Example Credit Card".
    private static func clean(_ n: String) -> String {
        n.replacingOccurrences(of: #"\s*\(\d{3,}\)$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*(\*+|-)\s*\d{3,}$"#, with: "", options: .regularExpression)
    }

    private static func holdingRows(_ any: Any?) -> [[String: Any]] { (any as? [String: Any])?["holdings"] as? [[String: Any]] ?? [] }
    /// "BTC-USD" -> "BTC".
    private static func baseSymbol(_ r: [String: Any]) -> String {
        String(((r["symbol"] as? String) ?? "").uppercased().split(separator: "-").first ?? "")
    }

    private static func holding(_ any: Any, _ symbol: String, gainFirst: Bool = false) -> Result {
        let rows = holdingRows(any).filter { baseSymbol($0) == symbol }
        guard !rows.isEmpty else {
            return Result(card: .note("No \(symbol) in your accounts."), facts: "The user holds no \(symbol).", answer: "You don't hold any \(symbol).", final: true)
        }
        func sh(_ r: [String: Any]) -> Double { (r["shares"] as? NSNumber)?.doubleValue ?? 0 }
        let parts = rows.map { Holding.Part(account: $0["accountName"] as? String ?? "", shares: sh($0), value: cents($0["marketValueCents"]), gain: opt($0["gainCents"])) }
        let costed = rows.filter { opt($0["gainCents"]) != nil && cents($0["costBasisCents"]) > 0 }
        let cost = costed.isEmpty ? nil : costed.reduce(0) { $0 + cents($1["costBasisCents"]) }
        let gain = costed.isEmpty ? nil : costed.reduce(0) { $0 + cents($1["gainCents"]) }
        let h = Holding(symbol: symbol, name: rows[0]["description"] as? String ?? symbol, shares: parts.reduce(0) { $0 + $1.shares },
                        value: parts.reduce(0) { $0 + $1.value }, cost: cost, gain: gain,
                        pct: gain.flatMap { g in cost.map { Double(g) / Double($0) * 100 } }, parts: parts, asOf: rows.compactMap { date($0["asOf"]) }.max(),
                        costedShares: costed.reduce(0) { $0 + sh($1) })
        var a: String
        if gainFirst, let g = h.gain {
            a = g == 0 ? "You're flat on \(symbol)" : "You're \(gainPhrase(g, h.pct)) on \(symbol)"
            a += ". You have \(shareText(h.shares)) \(cryptoSymbols.contains(symbol) ? symbol : h.shares == 1 ? "share" : "shares") worth \(usd(h.value))"
        } else if gainFirst {
            a = "You have \(shareText(h.shares)) \(symbol) worth \(usd(h.value)), but there's no cost basis to tell whether you're up or down"
        } else {
            a = "You have \(shareText(h.shares)) \(symbol) worth \(usd(h.value))"
            if let g = h.gain { a += ", \(gainPhrase(g, h.pct))" }
        }
        if parts.count > 1 { a += " across \(parts.count) accounts" }
        a += "."
        if h.uncosted > 1e-9, h.gain != nil { a += " Cost basis is unavailable for \(shareText(h.uncosted)) shares." }
        var facts = "\(h.name) (\(symbol)): \(shareText(h.shares)) shares, current value \(usd(h.value))"
        if let c = h.cost, let g = h.gain, let avg = h.avgCost {
            facts += ", average cost \(usd(avg)) per share, total cost \(usd(c)), \(g >= 0 ? "gain" : "loss") \(usd(abs(g))) (\(pctText(h.pct ?? 0)))"
        }
        if h.uncosted > 1e-9 { facts += ". Cost basis unavailable for \(shareText(h.uncosted)) shares" }
        if parts.count > 1 { facts += "\n" + parts.map { "- \($0.account): \(shareText($0.shares)) shares, \(usd($0.value))" }.joined(separator: "\n") }
        return Result(card: .holding(h), facts: facts, answer: a, final: gainFirst, direction: sign(h.gain))
    }

    private static let cashLike: Set<String> = ["SPAXX", "FDRXX", "FCASH", "SWVXX", "VMFXX", "USD", "CASH", "CORE"]
    private static func isCash(_ r: [String: Any]) -> Bool {
        let s = baseSymbol(r), d = ((r["description"] as? String) ?? "").lowercased()
        return s.isEmpty || cashLike.contains(s) || has(d, #"\b(money market|cash sweep|settlement fund|core position)\b"#)
    }
    private static func isCryptoRow(_ r: [String: Any], type: String?) -> Bool {
        type == "crypto" || cryptoSymbols.contains(baseSymbol(r)) || has(((r["description"] as? String) ?? "").lowercased(), #"\b(bitcoin|ethereum|crypto)\b"#)
    }

    static func parseAccounts(_ any: Any?) -> [Account] {
        (any as? [[String: Any]] ?? []).filter { $0["isActive"] as? Bool != false }.map {
            let type = $0["type"] as? String ?? ""
            return Account(id: ($0["id"] as? NSNumber)?.intValue ?? -1, name: $0["name"] as? String ?? "Account",
                           institution: ($0["institution"] as? [String: Any])?["name"] as? String ?? "", type: type,
                           balance: cents($0["currentBalanceCents"]), isAsset: $0["isAsset"] as? Bool ?? !["credit", "loan"].contains(type))
        }.sorted { $0.balance > $1.balance }
    }

    /// Value, gain and top positions for one asset class. Value counts every in-scope position (plus crypto/retirement
    /// account balances that report no positions); gain covers only positions with a cost basis.
    private static func invest(_ any: Any, accounts acctsAny: Any?, scope: String, gainFirst: Bool) -> Result {
        let obj = any as? [String: Any] ?? [:]
        let sum = obj["summary"] as? [String: Any] ?? [:]
        let accts = parseAccounts(acctsAny)
        let typeOf = Dictionary(accts.map { ($0.id, $0.type) }, uniquingKeysWith: { a, _ in a })
        let nameOf = Dictionary(accts.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        func acct(_ r: [String: Any]) -> Int { (r["accountId"] as? NSNumber)?.intValue ?? -1 }
        func is401(_ id: Int) -> Bool { has((nameOf[id] ?? "").lowercased(), #"\b40[13]\s?\(?[kb]\)?"#) }
        let all = holdingRows(any)
        let inScope: ([String: Any]) -> Bool = { r in
            let t = typeOf[acct(r)]
            switch scope {
            case "crypto": return !isCash(r) && isCryptoRow(r, type: t)
            case "stocks": return !isCash(r) && !isCryptoRow(r, type: t)
            case "retirement": return t == "ira" || is401(acct(r))
            default: return true
            }
        }
        let rows = all.filter(inScope)
        var value = rows.reduce(0) { $0 + cents($1["marketValueCents"]) }
        // Accounts of the asked type that report a balance but no positions (a crypto wallet, a 401(k) without holdings).
        let held = Set(all.map(acct))
        let bare = accts.filter { !held.contains($0.id) && $0.isAsset && (scope == "crypto" ? $0.type == "crypto" : scope == "retirement" ? $0.type == "ira" : false) }
        value += bare.reduce(0) { $0 + $1.balance }
        let costed = rows.filter { opt($0["gainCents"]) != nil && cents($0["costBasisCents"]) > 0 }
        let cost = costed.reduce(0) { $0 + cents($1["costBasisCents"]) }
        let gain: Int? = costed.isEmpty ? nil : costed.reduce(0) { $0 + cents($1["gainCents"]) }
        let pct = gain.map { cost > 0 ? Double($0) / Double(cost) * 100 : 0 }
        // Cash and money-market funds have no gain to speak of; only positions without a basis are "uncosted".
        let uncosted = rows.filter { !isCash($0) }.reduce(0) { $0 + cents($1["marketValueCents"]) } + bare.reduce(0) { $0 + $1.balance }
            - costed.reduce(0) { $0 + cents($1["marketValueCents"]) }
        var by: [String: (value: Int, gain: Int, cost: Int)] = [:]
        for r in rows where !isCash(r) {
            let s = baseSymbol(r)
            var e = by[s] ?? (0, 0, 0)
            e.value += cents(r["marketValueCents"])
            if opt(r["gainCents"]) != nil, cents(r["costBasisCents"]) > 0 { e.gain += cents(r["gainCents"]); e.cost += cents(r["costBasisCents"]) }
            by[s] = e
        }
        let top = by.sorted { $0.value.value > $1.value.value }.prefix(6).map {
            Position(symbol: $0.key, value: $0.value.value, gain: $0.value.cost > 0 ? $0.value.gain : nil,
                     pct: $0.value.cost > 0 ? Double($0.value.gain) / Double($0.value.cost) * 100 : nil)
        }
        let whole = scope == "all"
        let label = ["crypto": "crypto", "stocks": "stocks", "retirement": "retirement accounts"][scope] ?? "investments"
        let title = ["crypto": "Crypto", "stocks": "Stocks", "retirement": "Retirement"][scope] ?? "Portfolio"
        let total = whole ? cents(sum["totalCents"]) : value
        var p = Portfolio(title: title, total: total, invested: whole ? cents(sum["investedCents"]) : value, cash: whole ? cents(sum["cashCents"]) : 0,
                          positions: whole ? cents(sum["positions"]) : by.count, top: Array(top), asOf: date(sum["asOf"]))
        p.gain = gain; p.pct = pct; p.uncosted = max(0, uncosted); p.showGainFirst = gainFirst
        if rows.isEmpty && bare.isEmpty {
            let none = whole ? "I don't see any investments in your accounts." : "I don't see any \(label) in your accounts."
            return Result(card: .note(none), facts: none, answer: none, final: true)
        }
        var a: String
        if gainFirst, let g = gain {
            a = g == 0 ? "You're flat on \(label)" : "You're \(gainPhrase(g, pct)) on \(label)"
            a += ", which \(label == "stocks" || label == "investments" || label == "retirement accounts" ? "are" : "is") worth \(usd(total)) now."
        } else if gainFirst {
            a = "There's no cost basis for your \(label), so I can't tell whether you're up or down. They're worth \(usd(total))."
        } else {
            a = whole ? "Your portfolio is worth \(usd(total)): \(usd(p.invested)) invested and \(usd(p.cash)) in cash." : "You have \(usd(total)) in \(label)"
            if !whole { a += gain.map { ", \(gainPhrase($0, pct))." } ?? "." }
            if let t = top.first, by.count > 1 { a += " Your biggest position is \(t.symbol) at \(usd(t.value))." }
        }
        if gain != nil, p.uncosted > 0, !whole || gainFirst { a += " \(usd(p.uncosted)) of it has no cost basis, so it isn't in that gain or loss." }
        var facts = whole ? "Portfolio total \(usd(total)), invested \(usd(p.invested)), cash \(usd(p.cash)), \(p.positions) positions"
            : "The user asked about their \(label) only. \(title) value \(usd(total))"
        if let g = gain { facts += ", \(g >= 0 ? "gain" : "loss") \(usd(abs(g))) (\(pctText(pct ?? 0))) on cost \(usd(cost))" }
        if p.uncosted > 0, gain != nil { facts += ", \(usd(p.uncosted)) without cost basis" }
        facts += "\nPositions:\n" + top.map { "- \($0.symbol): \(usd($0.value))" + ($0.gain.map { ", \($0 >= 0 ? "gain" : "loss") \(usd(abs($0)))" } ?? "") + ($0.pct.map { " (\(pctText($0)))" } ?? "") }.joined(separator: "\n")
        if !bare.isEmpty { facts += "\n" + bare.map { "- \($0.name) (no positions reported): \(usd($0.balance))" }.joined(separator: "\n") }
        return Result(card: .portfolio(p), facts: facts, answer: a, final: !whole || gainFirst, direction: sign(gain))
    }

    static func inKind(_ k: String, _ a: Account) -> Bool {
        let is401 = has(a.name.lowercased(), #"\b40[13]\s?\(?[kb]\)?"#)
        switch k {
        case "": return false
        case "debt": return !a.isAsset
        case "cash": return ["checking", "savings", "hysa", "cash"].contains(a.type)
        case "savings": return ["savings", "hysa"].contains(a.type)
        case "ira": return a.type == "ira" && !is401
        case "401k": return is401
        case "retirement": return a.type == "ira" || is401
        case "credit", "loan": return a.type == k && !a.isAsset
        default: return a.type == k
        }
    }

    static func kindLabel(_ k: String) -> String {
        ["debt": "debt", "credit": "credit cards", "loan": "loans", "cash": "cash", "checking": "checking", "savings": "savings", "hsa": "HSA",
         "ira": "IRA", "401k": "401(k)", "retirement": "retirement accounts", "brokerage": "brokerage", "crypto": "crypto"][k] ?? k
    }

    private static func accountLines(_ list: [Account]) -> String {
        list.map { "- \($0.name)\($0.institution.isEmpty ? "" : " at \($0.institution)") (\($0.type)\($0.isAsset ? "" : ", owed")): \(usd(abs($0.balance)))" }.joined(separator: "\n")
    }

    private static func accounts(_ any: Any, overview: Any?, kind: String) -> Result {
        let list = parseAccounts(any)
        let ov = overview as? [String: Any]
        let assets = ov.map { cents($0["assets"]) } ?? list.filter(\.isAsset).reduce(0) { $0 + $1.balance }
        let liabilities = ov.map { cents($0["liabilities"]) } ?? list.filter { !$0.isAsset }.reduce(0) { $0 + abs($1.balance) }
        let net = ov.map { cents($0["netWorth"]) } ?? assets - liabilities
        guard !kind.isEmpty else {
            let a = "Your net worth is \(usd(net)): \(usd(assets)) in assets and \(usd(liabilities)) in liabilities."
            let facts = "Net worth \(usd(net)), assets \(usd(assets)), liabilities \(usd(liabilities))\nAccounts:\n" + accountLines(list)
            return Result(card: .accounts(Accounts(net: net, assets: assets, liabilities: liabilities, list: list, focus: [], kind: "")), facts: facts, answer: a)
        }
        let focus = list.filter { inKind(kind, $0) }.sorted { abs($0.balance) > abs($1.balance) }
        let label = kindLabel(kind)
        let owedList = focus.filter { !$0.isAsset }, haveList = focus.filter(\.isAsset)
        let owed = owedList.reduce(0) { $0 + abs($1.balance) }, have = haveList.reduce(0) { $0 + $1.balance }
        var a: String
        if focus.isEmpty {
            a = kind == "debt" ? "You don't have any debt in your linked accounts." : ["credit", "loan"].contains(kind) ? "You don't have any \(label) in your linked accounts." : "I couldn't find a \(label) account."
        } else if kind == "debt" {
            let cc = owedList.filter { $0.type == "credit" }.reduce(0) { $0 + abs($1.balance) }
            let loans = owedList.filter { $0.type == "loan" }.reduce(0) { $0 + abs($1.balance) }
            let other = owed - cc - loans
            var parts: [String] = []
            if cc > 0 { parts.append("\(usd(cc)) on credit cards") }
            if loans > 0 { parts.append("\(usd(loans)) in loans") }
            if other > 0 { parts.append("\(usd(other)) on other accounts") }
            a = "You owe \(usd(owed)) in total" + (parts.count > 1 ? ": " + parts.dropLast().joined(separator: ", ") + " and " + parts.last! : "") + "."
        } else if haveList.isEmpty {
            a = focus.count == 1 ? "You owe \(usd(owed)) on \(focus[0].name)." : "You owe \(usd(owed)) across \(focus.count) \(label)."
            if focus.count > 1, let top = focus.first { a += " The most is on \(top.name): \(usd(abs(top.balance)))." }
        } else {
            a = focus.count == 1 ? "You have \(usd(have)) in \(focus[0].name)." : "You have \(usd(have)) in \(label) across \(focus.count) accounts."
        }
        let isOwed = haveList.isEmpty && !owedList.isEmpty
        let facts = "The user asked only about their \(label). " + a + (focus.isEmpty ? "" : "\n" + accountLines(focus))
        var acc = Accounts(net: net, assets: assets, liabilities: liabilities, list: list, focus: Set(focus.map(\.name)), kind: kind)
        acc.title = label == "HSA" || label == "IRA" || label == "401(k)" ? label : label.prefix(1).uppercased() + label.dropFirst()
        acc.total = isOwed ? owed : have - owed
        acc.owed = isOwed
        return Result(card: focus.isEmpty ? .note(a) : .accounts(acc), facts: facts, answer: a, final: true)
    }

    /// Accounts at one institution or with one nickname, with the gain on their positions when there is a cost basis.
    private static func named(_ any: Any, holdings: Any?, term: String, kind: String, gainFirst: Bool) -> Result {
        let list = parseAccounts(any)
        let inst = institutions.first { $0.0 == term }
        let aliases = (inst?.2 ?? []) + [term] + (inst.map { [$0.1.lowercased()] } ?? [])
        func hit(_ a: Account) -> Bool {
            let s = "\(a.institution) \(a.name)".lowercased()
            return aliases.contains { s.contains($0) || s.replacingOccurrences(of: " ", with: "").contains($0.replacingOccurrences(of: " ", with: "")) }
        }
        var focus = list.filter(hit)
        if !kind.isEmpty, focus.contains(where: { inKind(kind, $0) }) { focus = focus.filter { inKind(kind, $0) } }
        let display = inst?.1 ?? term.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        guard !focus.isEmpty else {
            let t = "I couldn't find a \(display) account."
            return Result(card: .note(t), facts: t, answer: t, final: true)
        }
        let ids = Set(focus.map(\.id))
        let rows = holdingRows(holdings).filter { ids.contains(($0["accountId"] as? NSNumber)?.intValue ?? -1) }
        let costed = rows.filter { opt($0["gainCents"]) != nil && cents($0["costBasisCents"]) > 0 }
        let cost = costed.reduce(0) { $0 + cents($1["costBasisCents"]) }
        let gain: Int? = costed.isEmpty ? nil : costed.reduce(0) { $0 + cents($1["gainCents"]) }
        let pct = gain.map { cost > 0 ? Double($0) / Double(cost) * 100 : 0 }
        let haveList = focus.filter(\.isAsset), owedList = focus.filter { !$0.isAsset }
        let have = haveList.reduce(0) { $0 + $1.balance }, owed = owedList.reduce(0) { $0 + abs($1.balance) }
        let n = focus.count > 1 ? " across \(focus.count) accounts" : ""
        var a: String
        if owedList.isEmpty {
            if gainFirst, let g = gain { a = (g == 0 ? "You're flat on \(display)" : "You're \(gainPhrase(g, pct)) on \(display)") + ". It's worth \(usd(have))\(n)." }
            else if gainFirst { a = "\(display) is worth \(usd(have))\(n). There's no cost basis there to tell whether you're up or down." }
            else { a = "You have \(usd(have)) in \(display)\(n)" + (gain.map { ", \(gainPhrase($0, pct)) on your positions" } ?? "") + "." }
        } else if haveList.isEmpty {
            a = "You owe \(usd(owed)) on \(focus.count == 1 ? focus[0].name : display)\(n)."
        } else {
            a = "At \(display) you have \(usd(have)) in \(haveList.map(\.name).joined(separator: " and ")) and owe \(usd(owed)) on \(owedList.map(\.name).joined(separator: " and "))."
        }
        var facts = "The user asked only about their \(display) accounts. " + a + "\n" + accountLines(focus)
        if let g = gain { facts += "\nPositions: \(g >= 0 ? "gain" : "loss") \(usd(abs(g))) (\(pctText(pct ?? 0))) on cost \(usd(cost))" }
        var acc = Accounts(net: 0, assets: 0, liabilities: 0, list: list, focus: Set(focus.map(\.name)), kind: kind)
        acc.title = display; acc.owed = haveList.isEmpty; acc.total = haveList.isEmpty ? owed : have - owed; acc.gain = gain; acc.pct = pct
        return Result(card: .accounts(acc), facts: facts, answer: a, final: true, direction: sign(gain))
    }

    /// Net worth at the end of a past month, from the brief's daily series.
    private static func pastNetWorth(_ any: Any, month: String) -> Result {
        let series = ((any as? [String: Any])?["netWorth"] as? [String: Any])?["series"] as? [[String: Any]] ?? []
        guard let last = series.last(where: { ($0["date"] as? String)?.hasPrefix(month) == true }) else {
            return note("I only have net worth history for roughly the last month, so I can't see \(monthName(month)).")
        }
        let a = "Your net worth was \(usd(cents(last["net"]))) on \(last["date"] as? String ?? month)."
        return Result(card: .note(a), facts: a, answer: a, final: true)
    }

    private static func monthName(_ m: String) -> String {
        guard let d = DateFormatter.ym.date(from: m) else { return m }
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? "MMMM" : "MMMM yyyy"
        return f.string(from: d)
    }

    /// Spending rows from either shape: by=category is `{cashflow, categories}`, by=merchant/card is a top-level array.
    private static func rows(_ any: Any) -> [(name: String, cents: Int)] {
        let list = (any as? [[String: Any]]) ?? (any as? [String: Any]).flatMap { o in ["categories", "merchants", "cards", "rows", "items"].lazy.compactMap { o[$0] as? [[String: Any]] }.first } ?? []
        return list.map { (clean($0["merchant"] as? String ?? $0["name"] as? String ?? $0["card"] as? String ?? $0["category"] as? String ?? "Other"), cents($0["spentCents"] ?? $0["totalCents"] ?? $0["amountCents"])) }
            .filter { $0.cents > 0 }.sorted { $0.cents > $1.cents }
    }

    /// Spoken spending words -> the dashboard's category names (its default taxonomy). Matched exactly, so "gas" never
    /// picks up "Electric & Gas", and "food" sums the dining subcategories that `spending` reports separately.
    private static let categoryGroups: [(String, [String])] = [
        (#"^(food|food and drinks?|food & drinks?|eating|meals?)$"#, ["food & dining", "restaurants", "coffee shops", "fast food", "groceries"]),
        (#"^(eating out|dining|dining out|going out|restaurants?|takeout|take out|food and dining|food & dining)$"#, ["food & dining", "restaurants", "coffee shops", "fast food"]),
        (#"^(coffee|coffee shops?|cafes?)$"#, ["coffee shops"]),
        (#"^(fast food)$"#, ["fast food"]),
        (#"^(groceries|grocery|grocery stores?|supermarkets?)$"#, ["groceries"]),
        (#"^(gas|fuel|gasoline)$"#, ["gas"]),
        (#"^(transportation|transport|getting around|commuting|my car|cars?)$"#, ["transportation", "gas", "rideshare", "public transit", "parking"]),
        (#"^(rides?|rideshares?|taxis?|cabs?)$"#, ["rideshare"]),
        (#"^(public transit|transit|trains?|bus|metro|subway)$"#, ["public transit"]),
        (#"^(shopping)$"#, ["shopping", "clothing", "electronics", "general merchandise"]),
        (#"^(clothes|clothing|apparel)$"#, ["clothing"]),
        (#"^(subscriptions?)$"#, ["subscriptions", "streaming", "software", "memberships"]),
        (#"^(bills|utilities|bills and utilities|bills & utilities)$"#, ["bills & utilities", "phone", "internet", "electric & gas", "home utilities"]),
        (#"^(phone|phone bill|cell phone)$"#, ["phone"]),
        (#"^(electricity|electric|power|electric bill)$"#, ["electric & gas"]),
        (#"^(rent|mortgage|rent and mortgage)$"#, ["rent / mortgage"]),
        (#"^(housing|home)$"#, ["housing", "rent / mortgage", "home utilities"]),
        (#"^(health|healthcare|health care|health and fitness)$"#, ["health & fitness", "pharmacy", "gym", "medical"]),
        (#"^(medical|doctors?|medicine|prescriptions?)$"#, ["medical", "pharmacy"]),
        (#"^(gym|fitness)$"#, ["gym"]),
        (#"^(fun|entertainment|movies)$"#, ["entertainment"]),
        (#"^(travel|trips?|vacations?|flights?|hotels?)$"#, ["travel"]),
        (#"^(gifts?|donations?|charity)$"#, ["gifts & donations"]),
        (#"^(fees|bank fees)$"#, ["fees & charges"]),
    ]

    /// The rows a spending question names: a category group by exact name, else any row containing the words.
    static func matchRows(_ r: [(name: String, cents: Int)], _ q: String) -> [(name: String, cents: Int)] {
        let nq = normName(q)
        if let g = categoryGroups.first(where: { has(nq, $0.0) }) {
            let hit = r.filter { g.1.contains(normName($0.name).replacingOccurrences(of: " and ", with: " & ")) || g.1.contains(normName($0.name)) }
            if !hit.isEmpty { return hit }
        }
        let singular = nq.hasSuffix("s") && nq.count > 4 ? String(nq.dropLast()) : nq
        return r.filter { let n = normName($0.name); return n.contains(nq) || n.contains(singular) || (n.count >= 4 && nq.contains(n)) }
    }

    private static func spending(_ any: Any, cash: Any?, month m: String, by: String, query: String?, flow: [String: Any]?, income inc: Bool = false, savedFirst: Bool = false) -> Result {
        let rs = rows(any)
        let cf = (cash as? [String: Any])?["cashflow"] as? [String: Any]
        let total = flow.map { cents($0["netSpendCents"]) } ?? cf.map { cents($0["spendingCents"]) } ?? rs.reduce(0) { $0 + $1.cents }
        let income = flow.map { cents($0["takeHomeCents"]) } ?? cf.flatMap { opt($0["incomeCents"]) }
        let mn = monthName(m)
        let isNow = m == DateFormatter.ym.string(from: Date())
        var s = Spending(month: m, monthLabel: mn, current: isNow, spent: total, income: income, by: by, rows: rs, match: query,
                         burnPct: (flow?["burnPct"] as? NSNumber)?.doubleValue, saved: flow.map { cents($0["savedCents"]) })
        s.savedFirst = savedFirst
        var a = isNow ? "You've spent \(usd(total)) so far in \(mn)" : "You spent \(usd(total)) in \(mn)"
        if let i = income, i > 0 { a += ", against \(usd(i)) of income" }
        a += "."
        var final = false
        if savedFirst, let sv = s.saved {
            a = sv >= 0 ? "You \(isNow ? "have saved" : "saved") \(usd(sv)) in \(mn)" : "You spent \(usd(-sv)) more than you took home in \(mn)"
            a += ": \(usd(income ?? 0)) take-home, \(usd(total)) spent."
            final = true
        } else if inc, let b = s.burnPct, let sv = s.saved {
            a = "In \(mn) you took home \(usd(income ?? 0)) and spent \(usd(total)) (\(String(format: "%.0f", b))% burn), saving \(usd(sv))."
        } else if query == nil, by != "category", let t = rs.first {
            a = "Your top \(by) in \(mn) was \(t.name) at \(usd(t.cents)), out of \(usd(total)) spent in total."
        }
        if let q = query {
            let hit = matchRows(rs, q)
            s.hits = hit
            let spent = hit.reduce(0) { $0 + $1.cents }
            if hit.isEmpty { a = "I didn't find any spending on \(q) in \(mn)." }
            else {
                // Merchants by their own name ("at Costco"); categories by what was said ("on food").
                let what = by == "merchant" ? "at \(hit.map(\.name).joined(separator: " and "))" : "on \(q)"
                a = isNow ? "You've spent \(usd(spent)) \(what) so far in \(mn)" : "You spent \(usd(spent)) \(what) in \(mn)"
                if by != "merchant", hit.count > 1 { a += ": " + hit.prefix(4).map { "\($0.name) \(usd($0.cents))" }.joined(separator: ", ") }
                else if by != "merchant", normName(hit[0].name) != normName(q) { a += " (\(hit[0].name))" }
                a += "."
            }
            final = true
        }
        var facts = "Month \(mn): total spending \(usd(total))" + (income.map { ", income \(usd($0))" } ?? "")
        if let b = s.burnPct, let sv = s.saved { facts += ", burn \(String(format: "%.0f", b))%, saved \(usd(sv))" }
        if let q = query, let hit = s.hits {
            facts = "The user asked only about spending on \"\(q)\" in \(mn). " + a + "\n" + hit.map { "- \($0.name): \(usd($0.cents))" }.joined(separator: "\n")
                + "\n(Total spending that month, all categories: \(usd(total)))"
        } else {
            facts += "\nBy \(by):\n" + rs.prefix(10).map { "- \($0.name): \(usd($0.cents))" }.joined(separator: "\n")
        }
        return Result(card: .spending(s), facts: facts, answer: a.trimmingCharacters(in: .whitespaces), final: final)
    }

    /// `fin budgets [YYYY-MM]`: budget groups (or older per-category budgets) against what was spent.
    private static func budget(_ any: Any, month m: String, name: String?) -> Result {
        let o = any as? [String: Any] ?? [:]
        let mn = monthName(m)
        let groups = (o["groups"] as? [[String: Any]] ?? []).map { Budget.Line(name: $0["name"] as? String ?? "Budget", spent: cents($0["spentCents"]), limit: cents($0["limitCents"])) }
        let legacy = (o["legacy"] as? [[String: Any]] ?? []).map { Budget.Line(name: $0["name"] as? String ?? "Budget", spent: cents($0["spentCents"]), limit: cents($0["limitCents"])) }
        var lines = groups.isEmpty ? legacy : groups
        guard !lines.isEmpty else { return note("You haven't set any budgets in the finance dashboard yet.") }
        var title = "Budget"
        if let n = name {
            // A group or category whose name holds the words, else the category inside a group ("food" -> "Food & Dining").
            let nq = normName(n)
            var pick = (groups + legacy).filter { normName($0.name).contains(nq) || nq.contains(normName($0.name)) }
            if pick.isEmpty, let g = (o["groups"] as? [[String: Any]] ?? []).first(where: { (($0["categories"] as? [[String: Any]]) ?? []).contains { normName($0["name"] as? String ?? "").contains(nq) } }) {
                pick = groups.filter { $0.name == g["name"] as? String }
            }
            guard !pick.isEmpty else { return note("You don't have a \(n) budget. Your budgets are \(lines.map(\.name).joined(separator: ", ")).") }
            lines = Array(pick.prefix(1)); title = "\(lines[0].name) budget"
        }
        let clock = o["clock"] as? [String: Any]
        let total = name == nil ? (o["total"] as? [String: Any]) : nil
        let spent = total.map { cents($0["spentCents"]) } ?? lines.reduce(0) { $0 + $1.spent }
        let limit = total.map { cents($0["limitCents"]) } ?? lines.reduce(0) { $0 + $1.limit }
        let b = Budget(monthLabel: mn, spent: spent, limit: limit, lines: lines, day: (clock?["daysElapsed"] as? NSNumber)?.intValue,
                       days: (clock?["daysInMonth"] as? NSNumber)?.intValue, title: title)
        let what = name == nil ? "your \(usd(limit)) budget" : "your \(usd(limit)) \(lines[0].name) budget"
        var a = b.remaining >= 0 ? "You have \(usd(b.remaining)) left of \(what) for \(mn), with \(usd(spent)) spent."
            : "You're \(usd(-b.remaining)) over \(what) for \(mn), with \(usd(spent)) spent."
        let over = lines.filter { $0.spent > $0.limit }
        if name == nil, !over.isEmpty { a += " Over: " + over.map { "\($0.name) by \(usd($0.spent - $0.limit))" }.joined(separator: ", ") + "." }
        let facts = a + "\n" + lines.map { "- \($0.name): spent \(usd($0.spent)) of \(usd($0.limit))" }.joined(separator: "\n")
            + (b.day.map { d in b.days.map { "\nDay \(d) of \($0)" } ?? "" } ?? "")
        return Result(card: .budget(b), facts: facts, answer: a, final: true)
    }

    private static func normName(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "&", with: "and").split(separator: " ").joined(separator: " ")
    }

    /// Expense rows for one month, narrowed client-side by category (own or parent name) or merchant text.
    private static func txns(_ any: Any, month m: String, filter: String?) -> Result {
        let all = (any as? [[String: Any]]) ?? ((any as? [String: Any])?["txns"] as? [[String: Any]]) ?? []
        var byId: [Int: String] = [:]
        for t in all { if let c = t["category"] as? [String: Any], let id = (c["id"] as? NSNumber)?.intValue, let n = c["name"] as? String { byId[id] = n } }
        func names(_ t: [String: Any]) -> [String] {
            guard let c = t["category"] as? [String: Any], let n = c["name"] as? String else { return [] }
            return [n] + ((c["parentId"] as? NSNumber).flatMap { byId[$0.intValue] }.map { [$0] } ?? [])
        }
        func isUncat(_ t: [String: Any]) -> Bool { names(t).first.map { normName($0) == "uncategorized" } ?? true }
        // Same definition as `fin spending`: real expenses only, refunds netted against the purchase they reverse.
        var refunded: [Int: Int] = [:]
        for t in all where cents(t["amountCents"]) > 0 && (t["isRefund"] as? Bool) == true {
            if let id = (t["refundsTxnId"] as? NSNumber)?.intValue { refunded[id, default: 0] += cents(t["amountCents"]) }
        }
        let skipAccounts: Set<String> = ["brokerage", "ira", "crypto"], skipKinds: Set<String> = ["income", "transfer", "investment"]
        var rows: [[String: Any]] = []
        for var t in all {
            let amt = cents(t["amountCents"])
            guard amt < 0, (t["isTransfer"] as? Bool) != true, (t["isExcluded"] as? Bool) != true else { continue }
            if let ty = (t["account"] as? [String: Any])?["type"] as? String, skipAccounts.contains(ty) { continue }
            if let k = (t["category"] as? [String: Any])?["kind"] as? String, skipKinds.contains(k) { continue }
            let net = max(-amt - (refunded[(t["id"] as? NSNumber)?.intValue ?? -1] ?? 0), 0)
            guard net > 0 else { continue }
            t["amountCents"] = -net
            rows.append(t)
        }
        var title = "Transactions"
        var phrase = "transactions"
        if let f = filter {
            let nf = normName(f)
            if nf == "uncategorized" { rows = rows.filter(isUncat); title = "Uncategorized"; phrase = "uncategorized transactions" }
            else {
                // Same groups as spending answers, so "show me those" after "spent on food" lists the same categories.
                let group = categoryGroups.first { has(nf, $0.0) }?.1
                func hit(_ n: String) -> Bool {
                    let x = normName(n)
                    if let group { return group.contains(x) }
                    return x == nf || x.contains(nf) || (nf.contains(x) && x.count >= 4)
                }
                if let match = rows.lazy.compactMap({ t in names(t).first(where: hit) }).first {
                    rows = rows.filter { names($0).contains(where: hit) }; title = match; phrase = "\(match) transactions"
                } else {
                    rows = rows.filter { t in [t["merchantRaw"], t["payeeNormalized"], t["memo"]].contains { ($0 as? String)?.lowercased().contains(f.lowercased()) == true } }
                    title = f.capitalized; phrase = "transactions at \(f.capitalized)"
                }
            }
        }
        rows.sort { ($0["postedAt"] as? String ?? "") > ($1["postedAt"] as? String ?? "") }
        let mn = monthName(m)
        let total = rows.reduce(0) { $0 - cents($1["amountCents"]) }
        let list = rows.prefix(50).map { t -> Txn in
            let d = String((t["postedAt"] as? String ?? "").prefix(10)).split(separator: "-")
            let day = d.count == 3 ? "\(months[(Int(d[1]) ?? 1) - 1].prefix(3).capitalized) \(Int(d[2]) ?? 0)" : ""
            let name = (t["merchantRaw"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (t["payeeNormalized"] as? String) ?? "Unknown"
            return Txn(date: day, name: name, cents: -cents(t["amountCents"]), category: names(t).first ?? "Uncategorized")
        }
        let answer = rows.isEmpty ? "I found no \(phrase) in \(mn)."
            : "You have \(rows.count) \(rows.count == 1 ? phrase.replacingOccurrences(of: "transactions", with: "transaction") : phrase) in \(mn) totalling \(usd(total))."
        var facts = answer
        if !list.isEmpty { facts += "\nTransactions (date, merchant, amount, category):\n" + list.map { "- \($0.date) \($0.name) \(usd($0.cents)) \($0.category)" }.joined(separator: "\n") }
        if rows.count > list.count { facts += "\n(+\(rows.count - list.count) more not listed)" }
        let t = Txns(title: title, monthLabel: mn, count: rows.count, total: total, rows: list, more: rows.count - list.count)
        return Result(card: .txns(t), facts: facts, answer: answer, final: true)
    }

    private static func brief(_ any: Any) -> Result {
        let obj = any as? [String: Any] ?? [:]
        let nw = obj["netWorth"] as? [String: Any] ?? [:]
        var facts = "Net worth \(usd(cents(nw["net"]))), assets \(usd(cents(nw["assets"]))), liabilities \(usd(cents(nw["liabilities"])))"
        var a = "Your net worth is \(usd(cents(nw["net"])))"
        let last = (obj["flow"] as? [[String: Any]])?.last
        let mn = last.flatMap { $0["month"] as? String }.map(monthName) ?? "this month"
        for f in (obj["flow"] as? [[String: Any]] ?? []).suffix(3) {
            facts += "\n\(f["month"] as? String ?? ""): income \(usd(cents(f["takeHomeCents"]))), spending \(usd(cents(f["netSpendCents"]))), saved \(usd(cents(f["savedCents"])))"
        }
        if let f = (obj["flow"] as? [[String: Any]])?.last {
            a += ", and in \(mn) you've spent \(usd(cents(f["netSpendCents"]))) against \(usd(cents(f["takeHomeCents"]))) of income"
        }
        let cats = (obj["topCategories"] as? [[String: Any]] ?? []).prefix(5)
        if !cats.isEmpty { facts += "\nTop categories: " + cats.map { "\($0["name"] as? String ?? ""): \(usd(cents($0["spentCents"])))" }.joined(separator: ", ") }
        return Result(card: .none, facts: facts, answer: a + ".")
    }
}

extension DateFormatter {
    static let ym: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM"; return f }()
}
