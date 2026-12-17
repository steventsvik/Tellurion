#if os(macOS)
import Foundation
import NaturalLanguage

/// An installed skill that suits a described piece of work.
struct SkillSuggestion: Identifiable, Equatable {
    let skill: InstalledSkill
    let score: Double
    /// The words of the description it answers to, as they were written.
    let matched: [String]

    var id: String { skill.id }
}

/// Picks the installed skills that suit a description of some work, by comparing its words
/// with each skill's name and description. It runs on this Mac and asks nothing of a model.
enum SkillAdvisor {
    /// Words that say nothing about what the work is.
    static let fillers: Set<String> = [
        "a", "an", "and", "are", "as", "at", "be", "been", "but", "by", "can", "do", "does", "for", "from", "has", "have", "how",
        "i", "if", "im", "in", "into", "is", "it", "its", "ive", "just", "like", "me", "my", "need", "needs", "of", "on", "or",
        "our", "so", "some", "that", "the", "their", "them", "then", "there", "these", "this", "to", "up", "us", "use", "used",
        "uses", "using", "want", "wants", "was", "we", "what", "when", "where", "which", "who", "will", "with", "would", "you",
        "your", "also", "any", "all", "should", "could", "about", "new", "make", "making", "made", "get", "more", "not", "no",
        "one", "out", "very", "than", "too", "via", "etc", "such", "user", "users", "skill", "skills", "project", "projects",
        "before", "after", "each", "every", "thing", "things", "work", "working", "works", "help", "helps", "going", "trying", "try", "build", "building", "built",
    ]

    /// A word cut back so "tests", "tested" and "testing" are one word.
    static func stem(_ word: String) -> String {
        if word.count > 4, word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if word.count > 5, word.hasSuffix("ing") { return String(word.dropLast(3)) }
        if word.count > 4, word.hasSuffix("ed") { return String(word.dropLast(2)) }
        if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss") { return String(word.dropLast()) }
        return word
    }

    /// The text's words in order, lowercased, split at anything that isn't a letter or digit.
    static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// What a text is about: its telling words, and each pair of neighbours joined, so
    /// "Next.js" and "nextjs" meet. Each term comes with the word it was written as.
    static func terms(_ text: String) -> [(term: String, written: String)] {
        let all = words(text)
        var result: [(String, String)] = []
        for (index, word) in all.enumerated() {
            if word.count >= 2, !fillers.contains(word) { result.append((stem(word), word)) }
            if index + 1 < all.count, word.count + all[index + 1].count >= 4 {
                result.append((word + all[index + 1], word + " " + all[index + 1]))
            }
        }
        return result
    }

    private static func termSet(_ text: String) -> Set<String> { Set(terms(text).map(\.term)) }

    /// The installed skills that suit `description`, best first. A word in a skill's name
    /// counts three times one in its description, and a word few skills mention counts for
    /// more than one most of them do. A skill has to answer to a fair share of what was
    /// described (a quarter, by that weight), so one that only shares a common word such as
    /// "web" or "test" isn't offered; skills far behind the best are left out too.
    static func suggest(for description: String, from skills: [InstalledSkill], limit: Int = 12) -> [SkillSuggestion] {
        var asked: [(term: String, written: String)] = []
        var seen = Set<String>()
        for entry in terms(description) where seen.insert(entry.term).inserted { asked.append(entry) }
        guard !asked.isEmpty else { return [] }

        // One row per name: a skill linked or copied into several agents is suggested once.
        var names = Set<String>()
        let unique = skills.filter { names.insert($0.name.lowercased()).inserted }
        let indexed = unique.map { (skill: $0, name: termSet($0.name), summary: termSet($0.summary)) }

        var weight: [String: Double] = [:]
        // Everything described, by weight; a word no skill mentions counts as the rarest.
        var whole = 0.0
        for entry in asked {
            let found = indexed.filter { $0.name.contains(entry.term) || $0.summary.contains(entry.term) }.count
            if found > 0 { weight[entry.term] = log(1 + Double(indexed.count) / Double(found)) }
            if !entry.written.contains(" ") { whole += weight[entry.term] ?? log(1 + Double(indexed.count)) }
        }

        var result: [SkillSuggestion] = []
        for row in indexed {
            var score = 0.0
            var answered = 0.0
            var matched: [String] = []
            for entry in asked {
                guard let value = weight[entry.term] else { continue }
                if row.name.contains(entry.term) {
                    score += value * 3
                } else if row.summary.contains(entry.term) {
                    score += value
                } else {
                    continue
                }
                if !entry.written.contains(" ") { answered += value }
                if !matched.contains(entry.written) { matched.append(entry.written) }
            }
            guard whole > 0, answered / whole >= 0.25 else { continue }
            // A joined pair is only worth showing when neither of its words matched alone.
            let singles = Set(matched.filter { !$0.contains(" ") })
            matched = matched.filter { !$0.contains(" ") || $0.split(separator: " ").allSatisfy { !singles.contains(String($0)) } }
            if score > 0 { result.append(SkillSuggestion(skill: row.skill, score: score, matched: matched)) }
        }
        result.sort { $0.score != $1.score ? $0.score > $1.score : $0.skill.name < $1.skill.name }
        guard let best = result.first?.score else { return [] }
        return Array(result.filter { $0.score >= best * 0.2 }.prefix(limit))
    }

    /// The description's words that describe or act rather than name something ("slow",
    /// "authorized", "fixing"), which make poor search words.
    static func describingWords(_ text: String) -> Set<String> {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        let dropped: Set<NLTag> = [.verb, .adjective, .adverb, .pronoun, .determiner, .preposition, .conjunction, .particle]
        var result = Set<String>()
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
                             options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            if let tag, dropped.contains(tag) { result.formUnion(words(String(text[range]))) }
            return true
        }
        return result
    }

    /// The description's most telling words, to look for more skills with: the things it
    /// names that the fewest installed skills mention, in the order they were written.
    static func keywords(for description: String, from skills: [InstalledSkill], limit: Int = 2) -> [String] {
        let all = words(description)
        let describing = describingWords(description)
        var seen = Set<String>()
        var singles = all.filter { $0.count >= 3 && !fillers.contains($0) && !describing.contains($0) }
        if singles.isEmpty { singles = all.filter { $0.count >= 3 && !fillers.contains($0) } }
        singles = singles.filter { seen.insert(stem($0)).inserted }
        let indexed = skills.map { termSet($0.name + " " + $0.summary) }
        func found(_ word: String) -> Int { indexed.filter { $0.contains(stem(word)) }.count }
        let ranked = singles.enumerated().map { (at: $0.offset, word: $0.element, found: found($0.element)) }
            .sorted { $0.found != $1.found ? $0.found < $1.found : $0.at < $1.at }
        return ranked.prefix(limit).sorted { $0.at < $1.at }.map(\.word)
    }

    /// A first message for an agent: the work, and the skills to do it with.
    static func prompt(for description: String, using suggestions: [SkillSuggestion]) -> String {
        let work = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !suggestions.isEmpty else { return work }
        return work + "\n\nUse these skills where they fit: " + suggestions.map(\.skill.name).joined(separator: ", ") + "."
    }
}
#endif
