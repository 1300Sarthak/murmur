import Foundation

/// Texting style for dictation (⌥S while recording): same words and meaning, written the way people text.
/// Deterministic on purpose: a small local model rewriting freely flips "I" and "you" and drops corrections,
/// so the LLM only does the usual cleanup and this pass does the style.
enum Casual {
    private static let a = "['’]"
    /// Applied in order, after lowercasing. Phrases come before the single words they contain. Each swap is
    /// guarded so it only fires where the meaning can't change ("i don't know john" and "going to chicago" stay).
    private static let swaps: [(String, String)] = [
        (#"\bi don\#(a)?t know\b(?=$|[?!.,\n]| (if|what|why|how|where|when|who|whether|bro|dude|man|tbh|lol)\b)"#, "idk"),
        (#"\blet me know\b"#, "lmk"),
        (#"(?<!\ball )\bright now\b"#, "rn"), // not "all right now"
        (#"\bto be honest\b"#, "tbh"),
        (#"\bat this point\b"#, "atp"),
        (#"\bi\#(a)?m gonna\b"#, "imma"),
        (#"\bi\#(a)?m going to (?=(be|go|get|do|make|sleep|eat|call|text|head|leave|try|see|take|tell|ask|send|pull|grab|start|stop|work|study|shower|come|check|buy|play|watch|have|say|look|find|keep|put|run|drive|walk|pick|book|bring|hit|wait|stay|finish|cook|help|use|show|meet|talk|lock|kill|cry|die|need)\b)"#, "imma "),
        (#"\ba lot of\b(?! (it|them|us|those|these|that|this|which|what|him|her)\b)"#, "hella"),
        (#"\b(i|u|you|we|they|just|really|still|prolly|probably|gonna|will|i\#(a)?ll|u\#(a)?ll|you\#(a)?ll|we\#(a)?ll) need to\b"#, "$1 needa"),
        (#"\btomorrow\b"#, "tomo"),
        (#"\bprobably\b"#, "prolly"),
        (#"\bactually\b"#, "acc"),
        (#"\bbecause\b"#, "cause"),
        (#"\bbruh\b"#, "bru"),
        (#"\byeah\b"#, "yea"),
        (#"\byou\#(a)?re\b"#, "ur"),
        (#"\byour\b"#, "ur"),
        (#"\byou\b(?!\#(a))"#, "u"), // leaves "you'll" and "you've" alone
    ]
    /// Periods that aren't sentence ends: "dr.", "e.g.", initials ("j.").
    private static let abbreviations: Set<String> = ["dr", "mr", "mrs", "ms", "st", "vs", "etc", "jr", "sr", "e.g", "i.e", "no", "approx"]

    static func texting(_ text: String) -> String {
        // Links, emails and acronyms are swapped out for placeholders so no rule can touch them.
        var kept: [String] = []
        func keep(_ t: String) -> String { kept.append(t); return "\u{E000}\(kept.count - 1)\u{E001}" }
        func tokens(_ s: String, _ f: (String) -> String) -> String {
            s.split(separator: "\n", omittingEmptySubsequences: false).map { line in
                line.split(separator: " ", omittingEmptySubsequences: false).map { f(String($0)) }.joined(separator: " ")
            }.joined(separator: "\n")
        }
        var s = tokens(text) { word in
            var core = word, tail = ""
            while let last = core.last, ".,!?;:)".contains(last), core.count > 1 { tail = String(last) + tail; core.removeLast() }
            let isLink = core.contains("@") || core.contains("://") || core.hasPrefix("www.")
                || core.range(of: #"[a-zA-Z0-9]\.(com|org|net|io|dev|edu|gov|ai|app|co|me|us|ly|gg|tv)(/|$)"#, options: .regularExpression) != nil
            let isAcronym = core.split(whereSeparator: { !$0.isLetter }).contains { $0.count >= 2 && $0 == $0.uppercased() && $0 != $0.lowercased() }
            return isLink || isAcronym ? keep(core) + tail : word.lowercased()
        }
        for (pattern, short) in swaps { s = s.replacingOccurrences(of: pattern, with: short, options: .regularExpression) }
        s = s.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let words = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            return words.enumerated().map { i, w -> String in
                var w = w
                // keep commas between numbers: "pick 1, 2, or 3"
                if w.hasSuffix(","), !w.hasSuffix(",,"), !(w.count > 1 && w.dropLast().allSatisfy(\.isNumber)) { w.removeLast() }
                guard w.hasSuffix("."), !w.hasSuffix("..") else { return w }
                let stem = String(w.dropLast())
                let listNumber = i == 0 && stem.allSatisfy(\.isNumber) && !stem.isEmpty // "1. eggs"
                let initial = stem.count == 1 && stem.first?.isLetter == true
                return listNumber || initial || abbreviations.contains(stem) ? w : stem
            }.joined(separator: " ")
        }.joined(separator: "\n")
        s = s.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]+\n"#, with: "\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for (i, t) in kept.enumerated().reversed() { s = s.replacingOccurrences(of: "\u{E000}\(i)\u{E001}", with: t) }
        return s
    }

    #if DEBUG
    /// `--casualtest`: fixed cases for the style pass (no model involved). Returns the number of failures.
    static func selfTest() -> Int {
        let cases: [(String, String)] = [
            ("Hey, are you free right now? I wanted to see if you want to get food tomorrow.", "hey are u free rn? i wanted to see if u want to get food tomo"),
            ("Bruh, I'm driving right now. I'll call you back in like 10 minutes.", "bru i'm driving rn i'll call u back in like 10 minutes"),
            ("I don't know if I'm going to make it, I have a lot of homework. Let me know when you're leaving.", "idk if imma make it i have hella homework lmk when ur leaving"),
            ("I'm going to the store, do you need anything?", "i'm going to the store do u need anything?"),
            ("It's all right now, pick 1, 2, or 3.", "it's all right now pick 1, 2, or 3"),
            ("You should tell your manager, you'll be fine.", "u should tell ur manager you'll be fine"),
            ("What time is the NASA meeting? It costs $1,000.", "what time is the NASA meeting? it costs $1,000"),
            ("Wait... that's actually crazy. Check google.com.", "wait... that's acc crazy check google.com"),
            ("Yeah, probably because I need to sleep.", "yea prolly cause i needa sleep"),
            ("Your house is near mine.\nSee you tomorrow.", "ur house is near mine\nsee u tomo"),
            ("Email you@gmail.com or your-name@x.com, see www.you.com and https://tomorrow.io/a,b.", "email you@gmail.com or your-name@x.com see www.you.com and https://tomorrow.io/a,b"),
            ("I'm going to Chicago, then I'm going to ask her.", "i'm going to chicago then imma ask her"),
            ("I don't know John. I don't know, man.", "i don't know john idk man"),
            ("No need to worry, I need to leave. A lot of it is fine.", "no need to worry i needa leave a lot of it is fine"),
            ("Dr. Smith said e.g. this.\n1. eggs\n2. milk", "dr. smith said e.g. this\n1. eggs\n2. milk"),
            ("This AI-powered app is from J. Cole.", "this AI-powered app is from j. cole"),
        ]
        var failed = 0
        for (input, want) in cases {
            let got = texting(input)
            if got != want { failed += 1; print("FAIL \(input)\n  want: \(want)\n  got:  \(got)") }
        }
        print("CASUAL selftest: \(cases.count - failed)/\(cases.count) passed")
        return failed
    }
    #endif
}
