import Foundation

/// Extractive fallback and bounded evidence for a second, generative pass.
/// All displayed text is copied from the original, including code switches.
struct KeySentences: Sendable {
    let title: String
    let excerpts: [TranscriptSegment]
    let context: String

    private struct Sentence {
        let source: TranscriptSegment
        let terms: Set<String>
        var score: Double
    }

    init?(paragraphs: [TranscriptSegment]) {
        var sentences: [Sentence] = []
        var frequency: [String: Int] = [:]
        var seen: Set<[String]> = []
        for paragraph in paragraphs {
            if Task.isCancelled { return nil }
            for text in Self.split(paragraph.text) {
                guard let last = text.last, !",;:—–-…".contains(last), !text.hasSuffix("...") else { continue }
                let words = Self.words(text)
                guard words.count >= 2, seen.insert(words).inserted else { continue }
                let content = words.filter { !Self.stop.contains($0) && $0.contains(where: \.isLetter) }
                guard !content.isEmpty else { continue }
                let greeting = words.contains { Self.greetings.contains($0) }
                    || (words[0] == "good" && ["morning", "evening", "afternoon"].contains(words[1]))
                    || words[0] == "dear" || words[0] == "പ്രിയപ്പെട്ട"
                if greeting && content.count < 5 { continue }
                let terms = Set(content.map(Self.key))
                for term in terms { frequency[term, default: 0] += 1 }
                // Prefer complete statements over fragments, rhetorical questions,
                // very short reactions and sentences that depend on prior context.
                var quality = min(1, Double(words.count) / 4, 24 / Double(words.count))
                if greeting || Self.dependent.contains(words[0]) { quality *= 0.55 }
                if !".!।’”'\"".contains(last) { quality *= 0.72 }
                let source = TranscriptSegment(start: paragraph.start, text: text)
                sentences.append(Sentence(source: source, terms: terms, score: quality))
            }
        }
        guard !sentences.isEmpty, !Task.isCancelled else { return nil }
        sentences.sort { $0.source.start < $1.source.start }

        // Project each sparse sentence vector onto the speech's centroid.
        // Sublinear term weights limit the effect of a repeated refrain.
        let peak = log(Double(frequency.values.max() ?? 1) + 1)
        for i in sentences.indices {
            if Task.isCancelled { return nil }
            let terms = sentences[i].terms
            let weight = terms.sorted().reduce(0.0) { $0 + log(Double(frequency[$1] ?? 0) + 1) / peak }
            sentences[i].score *= 0.5 + weight / sqrt(Double(terms.count + 3))
        }
        let highest = sentences.map(\.score).max() ?? 1
        let start = sentences.first!.source.start
        let span = max(1, sentences.last!.source.start - start)
        var chosen: [Int] = []
        var usedBytes = 0

        // Maximal marginal relevance. Reward new topics and distant portions
        // of the recording. Excerpt links must have distinct playback times.
        func select(from pool: [Int], target: Int, forDisplay: Bool) {
            while chosen.count < target {
                var best: Int?
                var bestValue = -Double.infinity
                for i in pool {
                    if Task.isCancelled { return }
                    let candidate = sentences[i]
                    if usedBytes + candidate.source.text.utf8.count + 1 > 5_000 || chosen.contains(i) { continue }
                    var distance = 1.0
                    var similarity = 0.0
                    for j in chosen {
                        let other = sentences[j]
                        distance = min(distance, abs(candidate.source.start - other.source.start) / span)
                        let common = candidate.terms.intersection(other.terms).count
                        similarity = max(similarity, Double(2 * common) / Double(candidate.terms.count + other.terms.count))
                    }
                    if (forDisplay && distance == 0) || similarity >= 0.75 { continue }
                    let coverage = min(1, distance * Double(max(1, chosen.count)))
                    let value = candidate.score / highest - 0.6 * similarity + coverage * (forDisplay ? 0.4 : 0.8)
                    if value > bestValue { best = i; bestValue = value }
                }
                guard let best else { return }
                chosen.append(best)
                usedBytes += sentences[best].source.text.utf8.count + 1
            }
        }

        let indices = Array(sentences.indices)
        select(from: indices, target: min(4, 1 + sentences.count / 3), forDisplay: true)
        guard let first = chosen.first, !Task.isCancelled else { return nil }
        excerpts = chosen.sorted().map { sentences[$0].source }

        // Restrict extra context selection to two strong candidates per
        // timeline section so long recordings never need a pairwise matrix.
        var sections = Array(repeating: [Int](), count: 16)
        for i in indices {
            if Task.isCancelled { return nil }
            let slot = min(15, i * 16 / indices.count)
            sections[slot].append(i)
            sections[slot].sort { sentences[$0].score > sentences[$1].score }
            if sections[slot].count > 2 { sections[slot].removeLast() }
        }
        select(from: sections.flatMap { $0 }, target: 18, forDisplay: false)
        guard !Task.isCancelled else { return nil }
        context = chosen.sorted().map { sentences[$0].source.text }.joined(separator: "\n")
        let leading = sentences[first].source.text.trimmingCharacters(in: .punctuationCharacters)
        if let heading = Self.heading(chosen.map { sentences[$0] }, frequency: frequency) {
            title = heading
        } else if leading.count <= 64 {
            title = leading
        } else {
            // Do not cut a clause in half just to fit a title label.
            let fallback = leading.split(whereSeparator: \.isWhitespace)
                .map { $0.trimmingCharacters(in: .punctuationCharacters) }
                .filter { !Self.stop.contains($0.lowercased()) && (2...64).contains($0.count)
                    && $0.contains(where: \.isLetter) }
                .max { (frequency[Self.key($0.lowercased())] ?? 0) < (frequency[Self.key($1.lowercased())] ?? 0) }
            guard let fallback else { return nil }
            title = fallback
        }
    }

    private static func split(_ text: String) -> [String] {
        var result: [String] = []
        var pending = ""
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { part, _, _, stop in
            if Task.isCancelled { stop = true; return }
            pending += part ?? ""
            let trimmed = pending.trimmingCharacters(in: .whitespacesAndNewlines)
            let last = trimmed.split(whereSeparator: \.isWhitespace).last?.lowercased() ?? ""
            if ["dr.", "prof.", "mr.", "mrs.", "ms.", "rev.", "ഡോ.", "പ്രൊഫ.", "ശ്രീ."].contains(last)
                || (last.count == 2 && last.last == ".") { return }
            if !trimmed.isEmpty { result.append(trimmed) }
            pending = ""
        }
        if !pending.isEmpty { result.append(pending.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return result
    }

    private static func words(_ text: String) -> [String] {
        var result: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, _, _, _ in
            if let word { result.append(word.lowercased()) }
        }
        return result
    }

    /// A light inflection key for ranking only. For instance, വിദ്യാഭ്യാസം
    /// and വിദ്യാഭ്യാസത്തിന്റെ share evidence but always keep their surface forms.
    private static func key(_ word: String) -> String {
        guard word.unicodeScalars.first.map({ (0x0D00...0x0D7F).contains($0.value) }) == true else { return word }
        for ending in ["ത്തിലൂടെ", "ത്തിന്റെ", "ത്തിന്", "ത്തിൽ", "ങ്ങളുടെ", "കളുടെ", "കൾക്ക്", "യാണ്", "മാണ്", "യുടെ", "യിൽ", "യും", "വും"] {
            if word.hasSuffix(ending), word.count > ending.count + 1 {
                return String(word.dropLast(ending.count))
            }
        }
        if word.unicodeScalars.last == "ം" { return String(word.unicodeScalars.dropLast()) }
        return word
    }

    /// Rank whole noun phrases between grammatical boundaries. In Malayalam
    /// a possessive followed by its head noun is a strong title candidate.
    private static func heading(_ candidates: [Sentence], frequency: [String: Int]) -> String? {
        var best: String?
        var bestValue = -Double.infinity
        for (rank, sentence) in candidates.enumerated() {
            let text = sentence.source.text
            var group: [(key: String, range: Range<String.Index>)] = []
            func close() {
                defer { group.removeAll(keepingCapacity: true) }
                guard let first = group.first, let last = group.last,
                      group.count <= 5, !isPossessive(last.key) else { return }
                let phrase = String(text[first.range.lowerBound..<last.range.upperBound])
                guard (2...64).contains(phrase.count) else { return }
                let support = group.reduce(0.0) { $0 + log(Double(frequency[key($1.key)] ?? 0) + 1) }
                var value = support / Double(group.count) + 1.0 / Double(rank + 1)
                if group.count == 2 || group.count == 3 { value += 0.8 }
                if group.contains(where: { isPossessive($0.key) }) { value += 1.6 }
                if last.key.unicodeScalars.last == "ം" || last.key.hasSuffix("കൾ") { value += 0.5 }
                if value > bestValue { best = phrase; bestValue = value }
            }
            text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, range, _, _ in
                guard let token = word?.lowercased() else { return }
                if let end = group.last?.range.upperBound, !text[end..<range.lowerBound].allSatisfy(\.isWhitespace) {
                    close()
                }
                if isPossessive(token), group.count >= 2 { close() }
                // A copula, or a case marker following a plural noun, can be
                // removed without rewriting the noun itself.
                if let ending = ["യാണ്", "ക്ക്", "ക്കായി"].first(where: {
                    token.hasSuffix($0) && ($0 == "യാണ്" || token.dropLast($0.count).hasSuffix("ൾ"))
                }), token.count >= ending.count + 2 {
                    let end = text.index(range.upperBound, offsetBy: -ending.count)
                    group.append((String(token.dropLast(ending.count)), range.lowerBound..<end))
                    close()
                } else if stop.contains(token) || titleBreaks.contains(token)
                    || predicateEndings.contains(where: { token.hasSuffix($0) }) || !token.contains(where: \.isLetter) {
                    close()
                } else {
                    group.append((token, range))
                }
            }
            close()
        }
        return best
    }

    private static func isPossessive(_ word: String) -> Bool {
        ["യുടെ", "ന്റെ", "ളുടെ", "ത്തിലെ", "യിലെ"].contains { word.hasSuffix($0) }
    }

    private static let greetings: Set<String> = [
        "നമസ്കാരം", "നമസ്‌കാരം", "നന്ദി", "സ്വാഗതം", "വന്ദനം", "സുപ്രഭാതം", "സുഖമാണോ",
        "welcome", "hello", "hi", "thanks", "thank", "greetings"
    ]
    private static let dependent: Set<String> = [
        "ഇത്", "അത്", "എന്നാൽ", "അതുകൊണ്ട്", "അതായത്", "പക്ഷേ", "കാരണം", "അതിന്റെ",
        "and", "but", "because", "this", "that", "it", "they", "so"
    ]
    private static let stop = dependent.union(greetings).union([
        "ഒരു", "ഈ", "ആ", "ഞാൻ", "നാം", "ഞങ്ങൾ", "നമ്മൾ", "നമ്മുടെ", "നിങ്ങൾ", "നിങ്ങളുടെ", "എന്റെ",
        "നമുക്ക്", "ഇന്ന്", "ഇന്നത്തെ", "ഇവിടെ", "അവിടെ", "അവർ", "അവരുടെ", "എന്ന്", "എന്ന",
        "എന്നാണ്", "വളരെ", "ഒന്ന്", "ആണ്", "ഉണ്ട്", "വേണ്ടി", "പിന്നെ", "തന്നെ", "ഉം", "ഓ", "അങ്ങനെ",
        "എല്ലാവർക്കും", "പ്രിയ", "സുഹൃത്തുക്കളേ", "സഹോദരങ്ങളേ", "സുഹൃത്തുക്കളെ", "വിഷയം", "ഞാനിന്ന്",
        "a", "an", "and", "are", "as", "at", "be", "by", "can", "for", "from", "has", "have", "i", "if", "in",
        "is", "me", "my", "of", "on", "or", "our", "the", "their", "to", "us", "was", "we", "will", "with",
        "you", "your", "today", "dear", "friends", "um", "uh"
    ])
    private static let titleBreaks: Set<String> = [
        "സംസാരിക്കുന്നത്", "പറയുന്നത്", "വേണം", "അല്ല", "ഓരോ", "എല്ലാ", "എന്താണ്", "എങ്ങനെ",
        "പറഞ്ഞു", "ചെയ്യുക", "കൂടി", "മാത്രം", "വഴി", "കുറിച്ച്", "കുറിച്ചാണ്", "പ്രസംഗം", "ഇതിന്",
        "മറ്റു", "നിന്ന്", "കൂടുതൽ", "മറ്റുള്ള", "എന്നത്", "പ്രിയപ്പെട്ട", "ആഗ്രഹിക്കുന്ന", "കാര്യം", "പറയാൻ",
        "must", "not", "should", "would", "do", "does", "need", "needs", "helps", "makes", "about"
    ]
    private static let predicateEndings = [
        "യാണ്", "മാണ്", "രാണ്", "താണ്", "ന്നു", "ക്കണം", "ട്ടെ", "യുണ്ട്", "മുണ്ട്", "ത്തിന്", "ക്ക്", "ത്തിൽ", "യിൽ",
        "യും", "യിലും", "യെക്കാൾ", "രുത്", "ത്തെ", "ങ്ങളിൽ", "ക്കാം", "കണം", "യണം"
    ]
}
