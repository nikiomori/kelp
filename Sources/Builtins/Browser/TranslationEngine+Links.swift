// Finds a sentence's links and code in its translation.
import Foundation

extension TranslationEngine {
    /// The parts as one text, its links marked with their number, which the translation keeps on the words they became.
    static func join(_ sentence: [Part], all: Bool = false) -> AttributedString {
        sentence.reduce(into: AttributedString()) { whole, part in
            var text = AttributedString(part.text)
            if all || part.held { text.link = URL(string: "kelp:\(part.index)") }
            whole += text
        }
    }

    static func number(_ link: URL?) -> Int? {
        link?.absoluteString.split(separator: ":").last.flatMap { Int($0) }
    }

    /// The parts in the translation's order, or nil when one that is held isn't found. `alone`: what those that have no
    /// mark say by themselves. `all`: each part was marked. `guess`: one that isn't found is about where it was.
    static func split(
        _ text: AttributedString, as sentence: [Part], alone: [Int: String] = [:], all: Bool = false,
        guess: Bool = false
    ) -> [Part]? {
        let letters = Array(text.characters)
        var marks: [Int: [Range<Int>]] = [:], at = 0
        for run in text.runs {
            let end = at + text.characters[run.range].count
            if let index = number(run.link) { marks[index, default: []].append(at..<end) }
            at = end
        }
        var owner = [Int?](repeating: nil, count: letters.count)
        let held = sentence.filter(\.held)
        for part in held.filter(\.fixed) + held.filter({ !$0.fixed }) {   // what stays as it is can be found for sure
            let marked = whole(marks[part.index] ?? [])
            let place =
                part.fixed
                ? find(
                    Array(part.text), in: letters, near: marked?.lowerBound ?? expected(part, sentence, letters), owner)
                    ?? marked.map { mark in
                        let from = mark.first { !letters[$0].isWhitespace } ?? mark.lowerBound
                        return from..<max(from + 1, (mark.last { !letters[$0].isWhitespace } ?? from) + 1)
                    }
                : marked.map { words($0, letters, part.text) }
                    ?? alone[part.index].flatMap {
                        like($0, in: letters, near: expected(part, sentence, letters), owner)
                    }
                    ?? (all ? lost(part, sentence, marks, letters) : nil)
                    ?? (guess ? near(expected(part, sentence, letters), part, letters, owner) : nil)
            // Another in its midst leaves it the larger half.
            let free = (place ?? 0..<0).split { owner[$0] != nil }.max { $0.count < $1.count }
            guard let free, !free.isEmpty else { return nil }
            for index in free { owner[index] = part.index }
        }
        return pieces(letters, owner, held)
    }

    private static func pieces(_ letters: [Character], _ owner: [Int?], _ held: [Part]) -> [Part]? {
        var parts: [Part] = [], told = Set<Int>(), at = 0
        while at < letters.count {
            let end = owner[at...].firstIndex { $0 != owner[at] } ?? letters.count, text = String(letters[at..<end])
            if let part = held.first(where: { $0.index == owner[at] }) {
                guard told.insert(part.index).inserted else { return nil }
                parts.append(place(part, part.fixed ? part.text : text))
            } else {
                parts.append(Part(text: text))
            }
            at = end
        }
        return parts
    }

    /// A link's marks as one. Words that came between them are the link's too, unless they are more than it.
    private static func whole(_ marks: [Range<Int>]) -> Range<Int>? {
        guard let first = marks.first, let last = marks.last else { return nil }
        let all = first.lowerBound..<last.upperBound, marked = marks.reduce(0) { $0 + $1.count }
        return all.count <= marked * 2 ? all : marks.max { $0.count < $1.count }
    }

    /// The mark over whole words: it can be some letters off, or have the space and the full stop after them.
    private static func words(_ mark: Range<Int>, _ letters: [Character], _ was: String) -> Range<Int> {
        func isWord(_ index: Int) -> Bool {
            letters.indices.contains(index) && (letters[index].isLetter || letters[index].isNumber)
        }
        let said = was.trimmingCharacters(in: .whitespacesAndNewlines)
        func isEdge(_ index: Int, _ edge: Character?) -> Bool {
            !isWord(index) && letters[index] != edge
        }
        var start = mark.lowerBound, end = mark.upperBound
        while start < end, isEdge(start, said.first) { start += 1 }
        while end > start, isEdge(end - 1, said.last) { end -= 1 }
        guard start < end else { return mark }
        while isWord(start), isWord(start - 1) { start -= 1 }
        while isWord(end - 1), isWord(end) { end += 1 }
        return start..<end
    }

    /// About where a part is, if the translation goes as the page does.
    private static func expected(_ part: Part, _ sentence: [Part], _ letters: [Character]) -> Int {
        let before = sentence.prefix { $0.index != part.index }.reduce(0) { $0 + $1.text.count }
        return before * letters.count / max(1, sentence.reduce(0) { $0 + $1.text.count })
    }

    /// Where a text is, the nearest to `mark` of its places.
    private static func find(
        _ text: [Character], in letters: [Character], near mark: Int, _ owner: [Int?]
    ) -> Range<Int>? {
        guard !text.isEmpty, text.count <= letters.count else { return nil }
        return (0...(letters.count - text.count)).filter {
            letters[$0..<($0 + text.count)].elementsEqual(text)
                && owner[$0..<($0 + text.count)].allSatisfy { $0 == nil }
        }.min { abs($0 - mark) < abs($1 - mark) }.map { $0..<($0 + text.count) }
    }

    private static func isWord(_ letter: Character) -> Bool { letter.isLetter || letter.isNumber }

    /// Where the words of `said` are, or most of them: there they may have other endings.
    private static func like(
        _ said: String, in letters: [Character], near place: Int, _ owner: [Int?]
    ) -> Range<Int>? {
        let exact = Array(said.trimmingCharacters(in: CharacterSet(charactersIn: ".。 ")))
        if let found = find(exact, in: letters, near: place, owner) { return found }   // also with no spaces
        let sought = said.lowercased().split { !isWord($0) }.map(Array.init)
        var best: (range: Range<Int>, fit: Int)?
        for range in runs(of: sought.count, in: letters, owner) {
            let there = String(letters[range]).lowercased().split { !isWord($0) }.map(Array.init)
            let fit = zip(there, sought).filter(isLike).count
            guard fit > 0, fit * 2 >= sought.count else { continue }
            if let best, best.fit > fit || best.fit == fit && off(best.range, place) <= off(range, place) { continue }
            best = (range, fit)
        }
        return best?.range
    }

    /// "ксилема" and "ксилеме", "Japan" and "Japanese".
    private static func isLike(_ one: [Character], _ other: [Character]) -> Bool {
        let short = min(one.count, other.count), long = max(one.count, other.count)
        if short >= 5, one.prefix(short) == other.prefix(short), short * 2 > long { return true }
        let same = (one.count + other.count - one.difference(from: other).count) / 2
        return Double(same) >= 0.7 * Double(long)
    }

    /// As many words as a part has, the free ones nearest to where it was: not a "the" or a number, if there are
    /// others.
    private static func near(_ place: Int, _ part: Part, _ letters: [Character], _ owner: [Int?]) -> Range<Int>? {
        let count = part.text.split { !isWord($0) }.count
        return (1...max(1, count)).reversed().lazy.compactMap { count in
            let all = runs(of: count, in: letters, owner)
            let telling = all.filter { range in
                let words = letters[range].split { !isWord($0) }
                return [words.first, words.last].allSatisfy { ($0?.count(where: \.isLetter) ?? 0) > 3 }
            }
            return (telling.isEmpty ? all : telling).min { off($0, place) < off($1, place) }
        }.first
    }

    private static func off(_ range: Range<Int>, _ place: Int) -> Int { abs(range.lowerBound - place) }

    /// Every `count` words that stand side by side and are in no link yet.
    private static func runs(of count: Int, in letters: [Character], _ owner: [Int?]) -> [Range<Int>] {
        let words = letters.indices.split { !isWord(letters[$0]) }
        guard count > 0, count <= words.count else { return [] }
        return (0...(words.count - count)).map { words[$0].startIndex..<words[$0 + count - 1].endIndex }
            .filter { owner[$0].allSatisfy { $0 == nil } }
    }

    /// A link that has no mark: as many words as it had, at the end of the part before it.
    private static func lost(
        _ part: Part, _ sentence: [Part], _ marks: [Int: [Range<Int>]], _ letters: [Character]
    ) -> Range<Int>? {
        guard let at = sentence.firstIndex(where: { $0.index == part.index }), at > 0, !sentence[at - 1].held,
            let before = whole(marks[sentence[at - 1].index] ?? []).map({ words($0, letters, "a") })
        else { return nil }
        var start = before.upperBound, left = part.text.split(separator: " ").count
        while start > before.lowerBound {
            if letters[start - 1].isWhitespace {
                left -= 1
                if left == 0 { break }
            }
            start -= 1
        }
        return start > before.lowerBound ? start..<before.upperBound : nil
    }
}
