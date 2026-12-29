import AppKit

/// Finding and replacing in a text. Every search is a regular expression, with plain text just escaped.
public struct FindOptions: Equatable, Sendable {
    public var matchCase = false, wholeWord = false, regex = false, preserveCase = false
    public init() {}
}

/// Why a search has no matches to give, in the words the find bar and Replace in Files say.
enum PatternError: LocalizedError {
    case invalid, slow

    var errorDescription: String? {
        switch self {
        case .invalid: String(localized: "Not a valid pattern")
        case .slow: String(localized: "Pattern too slow")
        }
    }
}

enum TextSearch {
    /// A word like `the` can match a lot of a 5 MB file, so past this many matches the bar says so and doesn't keep
    /// them all.
    static let mostMatches = 10_000
    /// The most time a pattern may take on a text of `length`, in nanoseconds of the thread's own work, so that a busy
    /// Mac doesn't cut one short. It stops what would never end: `(\w+\s?)+;` tries every way to split a word into
    /// parts, so on one of 40 letters it would hold the window for a day. `.*zz`, the slowest of the ordinary ones,
    /// reads a line again from each of its characters, which takes 0.64 µs a character on code. It has 2 µs.
    /// Limit: that grows with the length of the lines, so from some 300 characters in each `.*zz` is stopped too.
    static func mostTime(_ length: Int) -> UInt64 { UInt64(min(max(length, 500_000), 5_000_000)) * 2_000 }

    static func pattern(_ query: String, _ options: FindOptions) throws -> NSRegularExpression {
        var source = options.regex ? query : NSRegularExpression.escapedPattern(for: query)
        if options.wholeWord { source = "\\b(?:" + source + ")\\b" }
        do {
            return try NSRegularExpression(pattern: source, options: options.matchCase ? [] : [.caseInsensitive])
        } catch { throw PatternError.invalid }
    }

    /// Throws when the search takes longer than `mostTime`, because what it found by then is only a part, which Replace
    /// All mustn't take for every match.
    static func matches(
        _ regex: NSRegularExpression, _ options: FindOptions, in string: NSString, within scope: NSRange? = nil
    ) throws -> [NSTextCheckingResult] {
        let range = scope ?? NSRange(location: 0, length: string.length)
        var out: [NSTextCheckingResult] = [], calls = 0, slow = false
        let end = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) + mostTime(range.length)
        // `reportProgress` calls the block without a match too, all along the text and inside a long match, so a search
        // can be stopped anywhere. Plain text matches in one way only, and without those calls it takes a third of the
        // time.
        regex.enumerateMatches(in: string as String, options: options.regex ? .reportProgress : [], range: range) {
            match, _, stop in
            calls += 1
            // Reading the clock takes longer than a call.
            if calls.isMultiple(of: 100), clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) > end {
                slow = true
                stop.pointee = true
            }
            guard let match, match.range.length > 0 else { return }
            out.append(match)
            if out.count >= mostMatches { stop.pointee = true }
        }
        if slow { throw PatternError.slow }
        return out
    }

    /// What `match` becomes: `$1` and the like filled in from a regex's template, or `template` as it stands otherwise.
    static func replacement(
        _ match: NSTextCheckingResult, _ regex: NSRegularExpression, in string: NSString, template: String,
        _ options: FindOptions
    ) -> String {
        let text =
            options.regex
            ? regex.replacementString(for: match, in: string as String, offset: 0, template: template) : template
        return options.preserveCase ? likeIt(text, string.substring(with: match.range)) : text
    }

    /// Puts `text` in the case `found` was in: all capitals, or a capital first.
    static func likeIt(_ text: String, _ found: String) -> String {
        if found.count > 1, found == found.uppercased(), found != found.lowercased() { return text.uppercased() }
        if found.first?.isUppercase == true { return text.prefix(1).uppercased() + text.dropFirst() }
        return text
    }
}

/// One match of a replacement across files: what the line was and will be, and what goes where.
public struct ReplaceMatch: Equatable, Sendable {
    public let range: NSRange, text: String, line: Int, before: String, after: String
}

public enum ReplaceInText {
    /// Every match of `query` in `text` with what `template` makes of it. Throws on a pattern that isn't one, or takes
    /// too long; the error's description says which.
    public static func plan(_ text: String, query: String, options: FindOptions, template: String) throws
        -> [ReplaceMatch]
    {
        let regex = try TextSearch.pattern(query, options), string = text as NSString
        var line = 1, scanned = 0
        return try TextSearch.matches(regex, options, in: string).map { match in
            for index in scanned..<match.range.location where string.character(at: index) == 10 { line += 1 }
            scanned = match.range.location
            let new = TextSearch.replacement(match, regex, in: string, template: template, options)
            let whole = string.lineRange(for: match.range),
                head = NSRange(location: whole.location, length: match.range.location - whole.location)
            let tail = NSRange(location: NSMaxRange(match.range), length: NSMaxRange(whole) - NSMaxRange(match.range))
            let before = string.substring(with: whole),
                after = string.substring(with: head) + new + string.substring(with: tail)
            return ReplaceMatch(
                range: match.range, text: new, line: line,
                before: before.trimmingCharacters(in: .whitespacesAndNewlines),
                after: after.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Applies the matches in one pass from the start, because replacing in place moved the rest of the file once per
    /// match (10k matches in 3.8 MB took 5.5 s).
    public static func applying(_ matches: [ReplaceMatch], to text: String) -> String {
        let string = text as NSString, out = NSMutableString(capacity: string.length)
        var at = 0
        for match in matches.sorted(by: { $0.range.location < $1.range.location }) where match.range.location >= at {
            out.append(string.substring(with: NSRange(location: at, length: match.range.location - at)))
            out.append(match.text)
            at = NSMaxRange(match.range)
        }
        out.append(string.substring(from: at))
        return out as String
    }
}
