extension Sequence<String> {
    /// Each value once, the most frequent first, then by name: a list's projects, kinds or tags.
    public func byCount() -> [String] {
        Dictionary(map { ($0, 1) }, uniquingKeysWith: +).sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    }
}
