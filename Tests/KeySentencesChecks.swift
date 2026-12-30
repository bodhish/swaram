import Foundation

@main
struct KeySentencesChecks {
    static func main() async {
        precondition(KeySentences(paragraphs: []) == nil)
        let greetings = paragraphs([
            "നമസ്കാരം. പ്രിയ സുഹൃത്തുക്കളേ, എല്ലാവർക്കും സ്വാഗതം!", "നന്ദി.",
            "Good morning everyone. Dear friends, welcome!", "Thank you very much."
        ])
        precondition(KeySentences(paragraphs: greetings) == nil)

        let school = paragraphs([
            "കുട്ടികളുടെ വിദ്യാഭ്യാസം സമൂഹത്തിന്റെ അടിത്തറയാണ്.",
            "വിദ്യാഭ്യാസത്തിലൂടെ നമ്മുടെ സമൂഹം വളരുന്നു.",
            "ഓരോ കുട്ടിക്കും പഠിക്കാൻ അവസരം നൽകണം.",
            "കുട്ടികളുടെ വിദ്യാഭ്യാസം സമൂഹത്തിന്റെ അടിത്തറയാണ്.",
            "എല്ലാവർക്കും നന്ദി."
        ])
        let overview = checked(school)
        precondition(overview.title == "കുട്ടികളുടെ വിദ്യാഭ്യാസം")
        precondition(overview.excerpts.first == school.first)
        precondition(!overview.context.contains("നന്ദി"))
        precondition(overview.context.components(separatedBy: school[0].text).count == 2)

        let mixed = paragraphs([
            "പ്രിയ സുഹൃത്തുക്കളേ, നമസ്കാരം.",
            "നമ്മുടെ ഇന്നത്തെ വിഷയം കുട്ടികളുടെ മാനസികാരോഗ്യം.",
            "Mental health എന്നത് കേവലം രോഗമില്ലാത്ത അവസ്ഥയല്ല.",
            "കുട്ടികൾക്ക് സ്വന്തം അഭിപ്രായം പറയാനുള്ള സ്വാതന്ത്ര്യം നൽകണം.",
            "Welcome to the annual meeting. Thank you."
        ])
        let bilingual = checked(mixed)
        precondition(bilingual.title == "കുട്ടികളുടെ മാനസികാരോഗ്യം")
        precondition(bilingual.context.contains("Mental health എന്നത്"))

        let english = paragraphs([
            "Good morning. Digital literacy helps children learn.",
            "Dr. George requested 2.5 million books for school libraries.",
            "Digital literacy helps families access public services.",
            "Thank you very much."
        ])
        let library = checked(english)
        precondition(library.title == "Digital literacy")
        precondition(library.context.contains(english[1].text))
        precondition(!library.context.contains("Good morning"))

        let rows = paragraphs((0..<24).map { number in
            let labels = (0..<22).map { "വിദ്യാലയം\(number)ക്ലാസ്\($0)" }.joined(separator: " ")
            return "പട്ടികയിലെ \(labels) പരിശോധിച്ചു."
        })
        let limited = checked(Array(rows.reversed()))
        precondition(limited.context.utf8.count > 3_500)
        let lines = limited.context.split(separator: "\n").map(String.init)
        let times = lines.compactMap { line in rows.first(where: { $0.text == line })?.start }
        precondition(times.count == lines.count && times == times.sorted())

        // Four shifts in subject over more than six hours, with intentionally
        // repetitive wording inside each section. No recording is required.
        let themes = [
            "മഴവെള്ള സംഭരണം ഗ്രാമത്തിലെ കുടിവെള്ള ക്ഷാമം പരിഹരിക്കാൻ സഹായിക്കും.",
            "പുതിയ സ്കൂളുകളിൽ ശാസ്ത്ര പഠനത്തിന് പരീക്ഷണശാലകൾ ഒരുക്കണം.",
            "ആശുപത്രികളിലെ നഴ്സുമാർ രോഗികൾക്ക് ആവശ്യമായ പരിചരണം നൽകുന്നു.",
            "കർഷകരുടെ കൂട്ടായ്മ പ്രാദേശിക വിപണിയിൽ പച്ചക്കറികൾ എത്തിക്കും."
        ]
        let long = paragraphs((0..<2_400).map { "പദ്ധതി\($0) പ്രകാരം " + themes[$0 / 600] })
        let start = Date.now
        let summary = checked(long)
        precondition(summary.excerpts.count == 4)
        precondition(themes.allSatisfy { summary.context.contains($0) })
        print("Analyzed \(long.count) paragraphs in \(Date.now.timeIntervalSince(start))s")
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return KeySentences(paragraphs: long)
        }.value
        precondition(cancelled == nil)
        print("Key sentences passed")
    }

    private static func paragraphs(_ text: [String]) -> [TranscriptSegment] {
        text.enumerated().map { TranscriptSegment(start: Double($0.offset) * 10, text: $0.element) }
    }

    private static func checked(_ input: [TranscriptSegment]) -> KeySentences {
        guard let result = KeySentences(paragraphs: input) else { fatalError("Missing summary") }
        precondition((1...4).contains(result.excerpts.count))
        precondition((2...64).contains(result.title.count))
        precondition(result.context.utf8.count <= 5_000)
        precondition(input.contains { $0.text.contains(result.title) })
        precondition(zip(result.excerpts, result.excerpts.dropFirst()).allSatisfy { $0.start < $1.start })
        for excerpt in result.excerpts {
            precondition(input.contains { $0.start == excerpt.start && $0.text.contains(excerpt.text) })
            precondition(result.context.contains(excerpt.text))
        }
        return result
    }
}
