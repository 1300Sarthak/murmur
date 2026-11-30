import SwiftUI

extension Finance {
    /// `--fintest <fixture-dir> [png-dir]`: runs sample questions against saved JSON (never the network, never hotkeys).
    @MainActor static func selfTest(dir: String, pngDir: String?) {
        loader = { cmd, params in
            var file = cmd
            if cmd == "holdings", params["symbol"] == "NVDA" { file = "holdings-nvda" }
            if cmd == "spending" {
                if let by = params["by"] { file = "spending-\(by)-oct" }
                else if params["month"] == "2026-10" { file = "spending-category-oct" }
            }
            if cmd == "txns" { file = params["month"] == "2026-09" ? "txns-sep" : "txns-oct" }
            let month = params["month"] ?? DateFormatter.ym.string(from: Date())
            if cmd == "txns", month != "2026-10", month != "2026-09" { return [Any]() }
            if cmd == "spending", params["by"] != nil, month != "2026-10" { return [Any]() }
            let path = "\(dir)/\(file).json"
            guard FileManager.default.fileExists(atPath: path) else { return synthetic(cmd, params) }
            var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path)))
            if cmd == "holdings", let s = params["symbol"], var o = obj as? [String: Any] {
                o["holdings"] = (o["holdings"] as? [[String: Any]])?.filter { ($0["symbol"] as? String)?.uppercased() == s.uppercased() }
                obj = o
            }
            return obj
        }
        // (question, is a follow-up to the previous finance question)
        let questions: [(String, Bool)] = [
            ("how much nvidia stock do I have", false), ("how much am I up on voo", false), ("what's my net worth", false), ("and last month?", true),
            ("how much do I have in savings", false), ("how much is in my health savings account", false), ("how much did I spend this month", false),
            ("what did I spend on food", false), ("what did I spend last month", false), ("what did I spend at costco last month", false),
            ("how much did I spend on amazon this month", false), ("which merchants did I spend the most at last month", false),
            ("which card did I spend the most on last month", false), ("how much did I make this month", false), ("how much did I make last month", false),
            ("what did I spend in 2025", false), ("how much is in my checking account", false), ("how are my investments doing", false),
            ("how much bitcoin do I own", false), ("can I afford a new laptop", false), ("what about checking?", true), ("how much am i down on crypto", false), ("whats my debt", false), ("how's my schwab doing", false), ("am i up on stocks", false), ("am i over budget", false),
            ("how much am I up on tsla", false), ("what's the weather", false), ("how much is nvidia stock", false), ("how tall is Everest", false),
            ("how do I save a file in vim", false), ("can you make me a list of movie ideas", false), ("what should I make for dinner", false),
            ("how many calories did I burn running", false), ("I spent three hours debugging", false), ("how do I spend a weekend in Paris", false),
            ("i want to shop for shoes", false), ("is my intel mac too slow", false), ("how do I check my balance in swift", false),
            ("tell me about my credit score", false), ("my savings plan for the trip", false), ("should I buy ether or bitcoin", false),
            ("how much is the stock market up", false),
            ("How much have I spent in October", false), ("Show me all the uncategorized?", true), ("show me those", true), ("what did I spend on food in october", false), ("show me those", true), ("show my amazon purchases in october", false), ("list my food & dining transactions in october", false),
            ("what did I buy at chipotle in october", false), ("show me the uncategorized transactions last month", false),
            ("show me the uncategorized", true), ("show me how to list transactions in sql", false),
            ("show me the bank statement", false), ("what did I buy at costco", false),
            ("list my food & dining transactions in september", false), ("show me my restaurant transactions in september", false), ("show me the uncategorized", true),
            ("how much did I spend on food in september", false), ("show me those", true),
        ]
        Task { @MainActor in
            var n = 0
            var prev: Intent?
            if let pngDir { try? FileManager.default.createDirectory(atPath: pngDir, withIntermediateDirectories: true) }
            @MainActor func png(_ r: Result, _ name: String) {
                guard let pngDir else { return }
                let card: AnyView = { if case .txns(let t) = r.card { return AnyView(TxnsCard(t: t, scrollable: false)) }; return AnyView(FinanceCard(r: r)) }()
                let v = ImageRenderer(content: card.padding(20).frame(width: 520).background(Color(hex: 0x1C1D20)).environment(\.colorScheme, .dark))
                v.scale = 2
                if let t = v.nsImage?.tiffRepresentation, let d = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) {
                    try? d.write(to: URL(fileURLWithPath: "\(pngDir)/\(name).png"))
                }
            }
            for (q, follow) in questions {
                guard let intent = detect(q, previous: follow ? prev : nil), let r = await run(intent) else { print("Q: \(q)\n  -> not finance\n"); continue }
                prev = intent
                print("Q: \(q)\n  -> \(intent)\n  A: \(r.answer)\n")
                if case .none = r.card { continue }
                n += 1
                png(r, "\(n)-\(String(String(describing: intent).prefix(9)).filter { $0.isLetter })-\(q.prefix(24).filter { $0.isLetter || $0 == " " }.replacingOccurrences(of: " ", with: "_"))")
            }
            print("numbersGrounded checks:")
            let nv = await run(.holding("NVDA", gain: false))!
            for t in ["You hold 0.023493 NVDA worth $4.39, down $0.61.", "You have about $5 of NVDA, down 12.2%.", "NVDA is up $0.61.", "You have $4.39 of NVDA, down 12 percent."] {
                print("  \(Finance.numbersGrounded(t, in: nv)) <- \(t)")
            }
            print("ASSERTIONS")
            var fails = 0
            func check(_ name: String, _ ok: Bool, _ detail: String = "") {
                if !ok { fails += 1 }
                print("  \(ok ? "PASS" : "FAIL")  \(name)\(ok ? "" : "  \(detail)")")
            }
            // Same definition as `fin spending`: uncategorized txns total == the Uncategorized category's spentCents.
            if let data = try? Data(contentsOf: URL(fileURLWithPath: "\(dir)/spending-category-oct-recon.json")),
               let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let cats = o["categories"] as? [[String: Any]],
               let unc = cats.first(where: { $0["name"] as? String == "Uncategorized" }) {
                let want = (unc["spentCents"] as? NSNumber)?.intValue ?? -1, count = (unc["count"] as? NSNumber)?.intValue ?? -1
                if let r = await run(.txns(Period(month: "2026-10", explicit: true), filter: "uncategorized")), case .txns(let t) = r.card {
                    check("uncategorized txns total == fin spending (\(usd(t.total)) vs \(usd(want)))", t.total == want, "\(t.total) vs \(want)")
                    check("uncategorized txns count == fin spending (\(t.count) vs \(count))", t.count == count, "\(t.count) vs \(count)")
                } else { check("uncategorized txns card", false) }
            } else { print("  SKIP  uncategorized recon (no real fixture dir)") }
            // Refunds net against the purchase they reverse; investment-account rows and income-kind categories are excluded.
            let synth: [[String: Any]] = [
                ["id": 1, "amountCents": -1000, "postedAt": "2026-10-02T00:00:00.000Z", "merchantRaw": "Shop", "account": ["type": "credit"], "category": NSNull()],
                ["id": 2, "amountCents": 400, "isRefund": true, "refundsTxnId": 1, "postedAt": "2026-10-03T00:00:00.000Z", "merchantRaw": "Shop", "account": ["type": "credit"]],
                ["id": 3, "amountCents": -5000, "postedAt": "2026-10-02T00:00:00.000Z", "merchantRaw": "Buy", "account": ["type": "brokerage"], "category": NSNull()],
                ["id": 4, "amountCents": -700, "postedAt": "2026-10-02T00:00:00.000Z", "merchantRaw": "Pay", "account": ["type": "checking"], "category": ["id": 1, "name": "Paycheck", "kind": "income"]],
                ["id": 5, "amountCents": -300, "postedAt": "2026-10-04T00:00:00.000Z", "merchantRaw": "Full", "account": ["type": "credit"], "category": NSNull()],
                ["id": 6, "amountCents": 300, "isRefund": true, "refundsTxnId": 5, "postedAt": "2026-10-04T00:00:00.000Z", "merchantRaw": "Full", "account": ["type": "credit"]],
            ]
            let saved = loader
            loader = { _, _ in synth }
            if let r = await run(.txns(Period(month: "2026-10", explicit: true), filter: nil)), case .txns(let t) = r.card {
                check("refund nets, brokerage/income-kind/fully-refunded dropped (total \(t.total), count \(t.count))", t.total == 600 && t.count == 1, "\(t.total) \(t.count)")
            } else { check("synthetic txns card", false) }
            loader = saved
            let oct = Period(month: "2026-10", explicit: true)
            func det(_ q: String, prev: Intent? = nil) -> Intent? { detect(q, previous: prev) }
            check("list purchases at costco in october keeps merchant", det("list purchases at costco in october") == .txns(oct, filter: "costco"), "\(String(describing: det("list purchases at costco in october")))")
            check("show my amazon purchases in october", det("show my amazon purchases in october") == .txns(oct, filter: "amazon"))
            check("what did I buy at chipotle in october", det("what did I buy at chipotle in october") == .txns(oct, filter: "chipotle"))
            check("bare 'show me the uncategorized' in finance context", det("show me the uncategorized", prev: .spending(oct, by: "category", query: nil)) == .txns(oct, filter: "uncategorized"))
            for q in ["show me the transactions table schema", "list expenses for a trip budget", "show me the uncategorized files on my desktop", "show me the uncategorized notes",
                      "list my charges for the phone", "what did I buy at the store", "show me the uncategorized"] {
                check("not finance \"\(q)\"", det(q) == nil, "\(String(describing: det(q)))")
            }
            // Cross-skill routing: photo questions mid finance conversation go to Photos (skills are tried first in ask()).
            let skillQs = ["what did I do on October 7th", "how many photos of Alex from last month", "what did I do yesterday",
                           "how many photos did I take this year", "show me my photos from this month", "how many photos do I have from the Costco trip",
                           "how many photos of Amazon boxes do I have", "how many pictures of my Tesla do I have"]
            for q in skillQs {
                let claimed = Photos.match(q) != nil || det(q, prev: .spending(oct, by: "category", query: nil)) == nil
                check("photos wins \"\(q)\"", claimed, "photos=\(Photos.match(q) != nil) finance=\(String(describing: det(q, prev: .spending(oct, by: "category", query: nil))))")
            }
            for q in ["how many photos of Amazon boxes do I have", "how many pictures of my Tesla do I have", "how many photos do I have from the Costco trip"] {
                check("ticker in photo question is not finance \"\(q)\"", det(q) == nil, "\(String(describing: det(q)))")
            }
            for q in ["and last month?", "show me those", "and those?", "break it down", "what about checking?"] { check("follow-up \"\(q)\"", Finance.isFollowUp(q)) }
            for q in ["what's the weather tomorrow in san jose", "is it going to rain", "will it snow tomorrow", "how cold is it outside", "what time is it in Tokyo", "tell me a joke"] {
                check("not follow-up \"\(q)\"", !Finance.isFollowUp(q))
            }
            fails += await scopeChecks()
            print(fails == 0 ? "FINTEST ASSERTIONS ALL PASS" : "FINTEST \(fails) ASSERTIONS FAILED")
            if fails > 0 { exit(1) }
            loader = { _, _ in throw FetchError.unreachable }
            let off = (await run(.netWorth(Period(month: DateFormatter.ym.string(from: Date()))))!)
            print("Offline: \(off.answer)")
            png(off, "offline")
            loader = { _, _ in throw FetchError.server("db locked") }
            print("Server error: \((await run(.invest("all", gain: false)))!.answer)")
            loader = { _, _ in throw FetchError.slow }
            print("Slow: \((await run(.invest("all", gain: false)))!.answer)")
            exit(0)
        }
    }
}

// MARK: Scope regression cases (synthetic data only; no real balances or account names)

extension Finance {
    /// Invented fixtures in the dashboard's JSON shapes, used when the fixture dir lacks a file and by `scopeChecks`.
    static func synthetic(_ cmd: String, _ params: [String: String]) -> Any {
        let month = params["month"] ?? DateFormatter.ym.string(from: Date())
        func acct(_ id: Int, _ name: String, _ inst: String, _ type: String, _ bal: Int, _ asset: Bool = true) -> [String: Any] {
            ["id": id, "name": name, "institution": ["name": inst], "type": type, "currentBalanceCents": bal, "isAsset": asset, "isActive": true]
        }
        func pos(_ id: Int, _ name: String, _ sym: String, _ desc: String, _ sh: Double, _ v: Int, _ basis: Int?) -> [String: Any] {
            ["accountId": id, "accountName": name, "symbol": sym, "description": desc, "shares": sh, "marketValueCents": v,
             "costBasisCents": basis.map { $0 as Any } ?? NSNull(), "gainCents": basis.map { (v - $0) as Any } ?? NSNull(), "asOf": "2026-11-14T00:00:00.000Z"]
        }
        func cat(_ n: String, _ c: Int) -> [String: Any] { ["name": n, "spentCents": c] }
        switch cmd {
        case "accounts":
            return [acct(1, "Everyday Checking", "U.S. Bank", "checking", 250_000), acct(2, "High Yield Savings", "Ally", "hysa", 1_000_000),
                    acct(3, "Health Savings", "Vanguard", "hsa", 300_000), acct(4, "Rewards Visa", "U.S. Bank", "credit", 120_000, false),
                    acct(5, "Cash Back Card", "American Express", "credit", 45_000, false), acct(6, "Student Loan", "MOHELA", "loan", 1_500_000, false),
                    acct(7, "Individual", "Schwab", "brokerage", 800_000), acct(8, "Roth IRA", "Vanguard", "ira", 600_000),
                    acct(9, "401(k) Plan", "Vanguard", "ira", 900_000), acct(10, "Kraken", "Kraken", "crypto", 200_000)]
        case "holdings":
            var rows = [pos(7, "Individual", "NVDA", "NVIDIA Corp", 10, 150_000, 100_000), pos(7, "Individual", "TSLA", "Tesla Inc", 5, 100_000, 120_000),
                        pos(7, "Individual", "BTC", "Bitcoin", 0.01, 60_000, 50_000), pos(7, "Individual", "CASH", "Cash", 490_000, 490_000, nil),
                        pos(8, "Roth IRA", "VOO", "Vanguard S&P 500 ETF", 8, 400_000, 300_000), pos(8, "Roth IRA", "SPAXX", "Government Money Market", 200_000, 200_000, nil),
                        pos(9, "401(k) Plan", "FXAIX", "500 Index Fund", 50, 900_000, nil),
                        pos(10, "Kraken", "ETH", "Ethereum", 0.5, 120_000, 200_000), pos(10, "Kraken", "SOL-USD", "Solana", 10, 80_000, 100_000)]
            if let s = params["symbol"] { rows = rows.filter { ($0["symbol"] as? String) == s } }
            return ["summary": ["totalCents": 2_500_000, "investedCents": 1_810_000, "cashCents": 690_000, "positions": 9, "asOf": "2026-11-14T00:00:00.000Z"],
                    "holdings": rows]
        case "overview":
            return ["netWorth": 2_385_000, "assets": 4_050_000, "liabilities": 1_665_000, "month": month,
                    "flow": ["month": month, "takeHomeCents": 600_000, "netSpendCents": 350_000, "savedCents": 250_000, "burnPct": 58.3]]
        case "spending":
            switch params["by"] {
            case "merchant": return [["merchant": "Costco", "spentCents": 30_000], ["merchant": "Amazon", "spentCents": 15_000], ["merchant": "Uber", "spentCents": 4_000]]
            case "card": return [["name": "Rewards Visa", "spentCents": 200_000], ["name": "Cash Back Card", "spentCents": 150_000]]
            default:
                return ["cashflow": ["spendingCents": 350_000, "incomeCents": 600_000],
                        "categories": [cat("Rent / Mortgage", 150_000), cat("Groceries", 60_000), cat("Restaurants", 45_000), cat("Uncategorized", 36_000),
                                       cat("Shopping", 20_000), cat("Food & Dining", 10_000), cat("Electric & Gas", 9_000), cat("Gas", 8_000),
                                       cat("Coffee Shops", 5_000), cat("Rideshare", 4_000), cat("Fast Food", 3_000)]]
            }
        case "budgets":
            return ["label": month, "clock": ["daysElapsed": 14, "daysInMonth": 30],
                    "groups": [["name": "Food", "limitCents": 100_000, "spentCents": 123_000, "categories": [["name": "Food & Dining"], ["name": "Groceries"]]],
                               ["name": "Everything else", "limitCents": 300_000, "spentCents": 227_000, "categories": [[String: Any]]()]],
                    "total": ["limitCents": 400_000, "spentCents": 350_000], "legacy": [[String: Any]]()]
        case "brief":
            return ["netWorth": ["net": 2_385_000, "assets": 4_050_000, "liabilities": 1_665_000, "series": [["date": "2026-10-31", "net": 2_300_000]]],
                    "flow": [["month": month, "takeHomeCents": 600_000, "netSpendCents": 350_000, "savedCents": 250_000]], "topCategories": [cat("Rent / Mortgage", 150_000)]]
        case "txns":
            return [["id": 1, "amountCents": -4_500, "postedAt": "\(month)-05T00:00:00.000Z", "merchantRaw": "Burrito Place", "account": ["type": "credit"],
                     "category": ["id": 3, "name": "Restaurants", "parentId": 2, "kind": "expense"]],
                    ["id": 2, "amountCents": -2_000, "postedAt": "\(month)-06T00:00:00.000Z", "merchantRaw": "Corner Cafe", "account": ["type": "credit"],
                     "category": ["id": 2, "name": "Food & Dining", "kind": "expense"]],
                    ["id": 3, "amountCents": -3_600, "postedAt": "\(month)-07T00:00:00.000Z", "merchantRaw": "Mystery Shop", "account": ["type": "checking"], "category": NSNull()]]
        default: return [String: Any]()
        }
    }

    /// Every class of question the user reported (debt, crypto, stocks, one account, cash, gain/loss, category spend,
    /// budget, income) must be detected as exactly that slice, and answered and carded with only that slice.
    @MainActor static func scopeChecks() async -> Int {
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
            if !ok { fails += 1 }
            print("  \(ok ? "PASS" : "FAIL")  \(name)\(ok ? "" : "  \(detail())")")
        }
        let now = Date()
        let ym = DateFormatter.ym
        let cur = Period(month: ym.string(from: now)), curX = Period(month: ym.string(from: now), explicit: true)
        let last = Period(month: ym.string(from: Calendar.current.date(byAdding: .month, value: -1, to: now)!), explicit: true)
        let oct = period(in: "october")
        // (question, expected intent, previous intent for follow-ups)
        let cases: [(String, Intent?, Intent?)] = [
            ("whats my debt", .accounts("debt"), nil), ("what's my debt", .accounts("debt"), nil), ("how much do i owe", .accounts("debt"), nil),
            ("how much debt do i have", .accounts("debt"), nil), ("how much money do I owe in total", .accounts("debt"), nil),
            ("what are my liabilities", .accounts("debt"), nil), ("how much credit card debt do i have", .accounts("credit"), nil),
            ("what's my credit card balance", .accounts("credit"), nil), ("how much is on my credit cards", .accounts("credit"), nil),
            ("how much do i owe on my student loans", .accounts("loan"), nil), ("how much are my student loans", .accounts("loan"), nil),
            ("how much do i owe on my amex", .named("amex", kind: "", gain: false), nil),
            ("how much do I owe on my chase card", .named("chase", kind: "credit", gain: false), nil),
            ("how much am i down on crypto", .invest("crypto", gain: true), nil), ("how much crypto do i have", .invest("crypto", gain: false), nil),
            ("how much is my crypto worth", .invest("crypto", gain: false), nil), ("is my crypto up", .invest("crypto", gain: true), nil),
            ("how's my crypto doing", .invest("crypto", gain: true), nil), ("how much have i lost on crypto", .invest("crypto", gain: true), nil),
            ("am i up on stocks", .invest("stocks", gain: true), nil), ("how are my stocks doing", .invest("stocks", gain: true), nil),
            ("how much do i have in stocks", .invest("stocks", gain: false), nil), ("how much am i up on my stocks", .invest("stocks", gain: true), nil),
            ("how are my investments doing", .invest("all", gain: true), nil), ("what's my portfolio worth", .invest("all", gain: false), nil),
            ("how's my portfolio", .invest("all", gain: true), nil),
            ("how much nvidia stock do I have", .holding("NVDA", gain: false), nil), ("how much am I up on voo", .holding("VOO", gain: true), nil),
            ("is my bitcoin up", .holding("BTC", gain: true), nil), ("how much did i make on nvidia", .holding("NVDA", gain: true), nil),
            ("how much have i lost on tesla", .holding("TSLA", gain: true), nil), ("how much bitcoin do I own", .holding("BTC", gain: false), nil),
            ("how much sofi stock do i have", .holding("SOFI", gain: false), nil),
            ("how's my schwab doing", .named("schwab", kind: "", gain: true), nil), ("how much is in my schwab", .named("schwab", kind: "", gain: false), nil),
            ("what's my chase balance", .named("chase", kind: "", gain: false), nil), ("how much do i have in vanguard", .named("vanguard", kind: "", gain: false), nil),
            ("how much is in my kraken account", .named("kraken", kind: "", gain: false), nil), ("how much is in my sofi account", .named("sofi", kind: "", gain: false), nil),
            ("how much cash do i have", .accounts("cash"), nil), ("how much money do i have in the bank", .accounts("cash"), nil),
            ("how much is in my 401k", .accounts("401k"), nil), ("how much is in my roth ira", .accounts("ira"), nil),
            ("how much do i have in savings", .accounts("savings"), nil), ("how much is in my checking account", .accounts("checking"), nil),
            ("what's in my hsa", .accounts("hsa"), nil), ("how is my 401k doing", .invest("retirement", gain: true), nil),
            ("how much money do i have", .accounts(""), nil), ("what's my net worth", .netWorth(cur), nil), ("how much am i worth", .netWorth(cur), nil),
            ("how much did i spend on food this month", .spending(curX, by: "category", query: "food"), nil),
            ("how much did i spend eating out", .spending(cur, by: "category", query: "eating out"), nil),
            ("how much did i spend at restaurants last month", .spending(last, by: "category", query: "restaurants"), nil),
            ("how much is my food spending", .spending(cur, by: "category", query: "food"), nil),
            ("what are my biggest expenses this month", .spending(curX, by: "category", query: nil), nil),
            ("where is my money going", .spending(cur, by: "category", query: nil), nil),
            ("how much did i spend on gas", .spending(cur, by: "category", query: "gas"), nil),
            ("how much did i spend at amazon this month", .spending(curX, by: "category", query: "amazon"), nil),
            ("which merchants did I spend the most at last month", .spending(last, by: "merchant", query: nil), nil),
            ("how much did i spend on groceries in october", .spending(oct, by: "category", query: "groceries"), nil),
            ("how much did I spend in october", .spending(oct, by: "category", query: nil), nil),
            ("how much have i spent on uber this month", .spending(curX, by: "category", query: "uber"), nil),
            ("how much did i save last month", .saved(last), nil), ("what's my income this month", .income(curX), nil),
            ("did i get paid this month", .income(curX), nil), ("how much did i make last month", .income(last), nil),
            ("am i over budget", .budget(cur, name: nil), nil), ("how's my budget looking", .budget(cur, name: nil), nil),
            ("how much do i have left to spend this month", .budget(curX, name: nil), nil), ("how am i doing on my food budget", .budget(cur, name: "food"), nil),
            ("what about crypto?", .invest("crypto", gain: true), .invest("stocks", gain: true)),
            ("and my credit cards?", .accounts("credit"), .accounts("debt")),
            ("what about schwab", .named("schwab", kind: "", gain: false), .invest("all", gain: false)),
            ("what about groceries?", .spending(curX, by: "category", query: "groceries"), .spending(curX, by: "category", query: "food")),
            ("and last month?", .spending(last, by: "category", query: "food"), .spending(curX, by: "category", query: "food")),
            ("what about tesla?", .holding("TSLA", gain: true), .holding("NVDA", gain: true)),
            ("how is the stock market doing", nil, nil), ("is crypto a good investment", nil, nil), ("how much does a tesla cost", nil, nil),
            ("i need to chase my dog", nil, nil), ("how much debt does the us have", nil, nil), ("what is a roth ira", nil, nil),
            ("make me a budget", nil, nil), ("my library card expires tomorrow", nil, nil), ("do I have to chase him down", nil, nil), ("list expenses for a trip budget", nil, nil), ("how do i pay off debt faster", nil, nil), ("how much do i owe in taxes", nil, nil),
        ]
        print("SCOPE: detection (\(cases.count) questions)")
        for (q, want, prev) in cases {
            let got = detect(q, previous: prev, now: now)
            check("\"\(q)\" -> \(want.map { "\($0)" } ?? "not finance")", got == want, "got \(got.map { "\($0)" } ?? "nil")")
        }

        print("SCOPE: answers and cards (synthetic data)")
        let saved = loader
        loader = { cmd, params in synthetic(cmd, params) }
        defer { loader = saved }
        func scoped(_ r: Result?) -> Accounts? { if case .accounts(let a)? = r?.card { return a }; return nil }
        func port(_ r: Result?) -> Portfolio? { if case .portfolio(let p)? = r?.card { return p }; return nil }
        func spend(_ r: Result?) -> Spending? { if case .spending(let s)? = r?.card { return s }; return nil }

        let debt = await run(.accounts("debt"))
        check("debt answer is the owed total split by type", debt?.answer == "You owe $16,650.00 in total: $1,650.00 on credit cards and $15,000.00 in loans.", debt?.answer ?? "nil")
        check("debt card shows only the 3 debts, total owed", scoped(debt).map { $0.title != nil && $0.focus.count == 3 && $0.total == 1_665_000 && $0.owed } ?? false)
        check("debt facts leave out net worth and asset accounts", debt.map { !$0.facts.contains("Net worth") && !$0.facts.contains("Everyday Checking") } ?? false, debt?.facts ?? "")
        let cards = await run(.accounts("credit"))
        check("credit cards total only the 2 cards", scoped(cards).map { $0.focus.count == 2 && $0.total == 165_000 } ?? false, cards?.answer ?? "")
        let cash = await run(.accounts("cash"))
        check("cash = checking + savings (not HSA, not investments)", scoped(cash)?.total == 1_250_000, cash?.answer ?? "")
        let k401 = await run(.accounts("401k")), ira = await run(.accounts("ira"))
        check("401(k) and IRA are told apart", scoped(k401)?.total == 900_000 && scoped(ira)?.total == 600_000, "\(k401?.answer ?? "") | \(ira?.answer ?? "")")

        let crypto = await run(.invest("crypto", gain: true))
        check("crypto loss leads the answer", crypto?.answer.hasPrefix("You're down $900.00 (-25.7%) on crypto") == true, crypto?.answer ?? "nil")
        check("crypto card: only crypto positions, worth $2,600.00", port(crypto).map { p in p.total == 260_000 && p.top.allSatisfy { ["BTC", "ETH", "SOL"].contains($0.symbol) } && p.title == "Crypto" } ?? false)
        check("crypto direction is down", crypto?.direction == -1)
        let stocks = await run(.invest("stocks", gain: true))
        check("stocks gain excludes crypto and cash", port(stocks).map { $0.gain == 130_000 && !$0.top.contains { ["BTC", "ETH", "SOL", "CASH", "SPAXX"].contains($0.symbol) } } ?? false, stocks?.answer ?? "")
        check("stocks answer says the uncosted part is outside the gain", stocks?.answer.contains("$9,000.00 of it has no cost basis") == true, stocks?.answer ?? "")
        let retire = await run(.invest("retirement", gain: false))
        check("retirement value = IRA + 401(k) positions", port(retire)?.total == 1_500_000, retire?.answer ?? "")
        let whole = await run(.invest("all", gain: false))
        check("whole portfolio keeps the invested/cash overview", whole?.answer.hasPrefix("Your portfolio is worth $25,000.00") == true, whole?.answer ?? "")

        let rh = await run(.named("schwab", kind: "", gain: true))
        check("schwab: gain first, scoped to that account", rh?.answer.hasPrefix("You're up $400.00 (+14.8%) on Schwab") == true && scoped(rh)?.focus == ["Individual"], rh?.answer ?? "nil")
        let chaseCard = await run(.named("us bank", kind: "credit", gain: false))
        check("bank card -> only that bank's credit card", chaseCard?.answer == "You owe $1,200.00 on Rewards Visa.", chaseCard?.answer ?? "nil")
        let chase = await run(.named("us bank", kind: "", gain: false))
        check("bank -> checking and card, nothing else", scoped(chase)?.focus == ["Everyday Checking", "Rewards Visa"], chase?.answer ?? "nil")
        let amex = await run(.named("amex", kind: "", gain: false))
        check("amex alias finds American Express", amex?.answer == "You owe $450.00 on Cash Back Card.", amex?.answer ?? "nil")
        let sol = await run(.holding("SOL", gain: false))
        check("SOL found when the exchange lists SOL-USD", { if case .holding(let h)? = sol?.card { return h.shares == 10 }; return false }(), sol?.answer ?? "nil")
        let nvda = await run(.holding("NVDA", gain: true))
        check("holding gain question leads with the gain", nvda?.answer.hasPrefix("You're up $500.00 (+50.0%) on NVDA") == true, nvda?.answer ?? "nil")

        let food = await run(.spending(curX, by: "category", query: "food"))
        check("food = all dining subcategories + groceries ($1,230.00)", spend(food)?.hits?.reduce(0) { $0 + $1.cents } == 123_000 && food?.answer.contains("$1,230.00") == true, food?.answer ?? "nil")
        check("food facts are scoped to food", food.map { $0.facts.hasPrefix("The user asked only about spending on \"food\"") && !$0.facts.contains("Rent") } ?? false)
        let out = await run(.spending(curX, by: "category", query: "eating out"))
        check("eating out excludes groceries ($630.00)", spend(out)?.hits?.reduce(0) { $0 + $1.cents } == 63_000, out?.answer ?? "nil")
        let gas = await run(.spending(curX, by: "category", query: "gas"))
        check("gas does not pick up Electric & Gas", spend(gas)?.hits?.map(\.name) == ["Gas"], gas?.answer ?? "nil")
        let amazon = await run(.spending(curX, by: "category", query: "amazon"))
        check("merchant fallback for amazon", spend(amazon).map { $0.by == "merchant" && $0.hits?.first?.cents == 15_000 } ?? false, amazon?.answer ?? "nil")
        let rest = await run(.spending(curX, by: "category", query: "restaurants"))
        check("restaurants (said with 'at') resolves to the dining category", spend(rest)?.by == "category" && rest?.answer.contains("$630.00") == true, rest?.answer ?? "nil")

        let bud = await run(.budget(cur, name: nil))
        check("budget: left of total, flags the group over", bud?.answer.hasPrefix("You have $500.00 left of your $4,000.00 budget") == true && bud?.answer.contains("Food by $230.00") == true, bud?.answer ?? "nil")
        let fb = await run(.budget(cur, name: "food"))
        check("food budget only", fb?.answer.hasPrefix("You're $230.00 over your $1,000.00 Food budget") == true, fb?.answer ?? "nil")
        let sv = await run(.saved(last))
        check("saved question leads with savings", sv?.answer.hasPrefix("You saved $2,500.00") == true, sv?.answer ?? "nil")
        return fails
    }
}
