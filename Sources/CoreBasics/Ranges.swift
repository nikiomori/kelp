import Foundation

extension NSRange {
    /// This range, `by` further on.
    package func moved(_ by: Int) -> NSRange { NSRange(location: location + by, length: length) }

    /// This range with another start.
    package func from(_ start: Int) -> NSRange { NSRange(location: start, length: NSMaxRange(self) - start) }

    /// `ranges` top to bottom, those that touch or overlap as one.
    package static func joined(_ ranges: [NSRange]) -> [NSRange] {
        ranges.sorted { $0.location < $1.location }.reduce(into: []) { out, range in
            if let last = out.last, range.location <= NSMaxRange(last) {
                out[out.count - 1] = NSUnionRange(last, range)
            } else {
                out.append(range)
            }
        }
    }
}

extension [NSRange] {
    /// The parts of these ranges between two places.
    package func cut(_ from: Int, _ to: Int) -> [NSRange] {
        compactMap { range in
            let start = Swift.max(range.location, from), end = Swift.min(NSMaxRange(range), to)
            return start < end ? NSRange(location: start, length: end - start) : nil
        }
    }

    /// The range around them all. nil for none.
    package func reduceUnion() -> NSRange? {
        guard let first else { return nil }
        return dropFirst().reduce(first, NSUnionRange)
    }
}

extension NSString {
    /// A part of it, as a String of Swift's own: one over a text view's text gives its characters one by one, and a key
    /// asks for every table's.
    package func copied(_ range: NSRange) -> String {
        var units = [unichar](repeating: 0, count: range.length)
        getCharacters(&units, range: range)
        return String(decoding: units, as: UTF16.self)
    }

    /// Whether the range holds only spaces, tabs and line ends.
    package func isBlank(_ range: NSRange) -> Bool {
        (range.location..<NSMaxRange(range)).allSatisfy { [9, 10, 13, 32].contains(character(at: $0)) }
    }
}

extension RandomAccessCollection {
    /// Returns the first index whose element isn't `isBefore`, by binary search: every element that is comes first.
    package func partitionPoint(_ isBefore: (Element) -> Bool) -> Index {
        var low = startIndex, count = count
        while count > 0 {
            let half = count / 2, middle = index(low, offsetBy: half)
            if isBefore(self[middle]) {
                low = index(after: middle)
                count -= half + 1
            } else {
                count = half
            }
        }
        return low
    }
}
