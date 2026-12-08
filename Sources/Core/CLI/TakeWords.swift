/// A command's words, read the way `kelp` reads its flags: a flag is taken out wherever it stands, the first one first.
extension [String] {
    /// Returns whether `name` was there, and takes it out.
    public mutating func take(_ name: String) -> Bool {
        guard let index = firstIndex(of: name) else { return false }
        remove(at: index)
        return true
    }

    /// Returns the word after `name`, and takes both out; nil when `name` is missing or last (then nothing is taken).
    public mutating func take(after name: String) -> String? {
        guard let index = firstIndex(of: name), index + 1 < count else { return nil }
        defer { removeSubrange(index...index + 1) }
        return self[index + 1]
    }
}
