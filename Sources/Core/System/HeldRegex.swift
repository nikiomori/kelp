/// A regex made once and kept, for a line that runs often. A literal written where it's used is parsed again each time
/// that line runs: ResetTime's clock took 477 µs that way against 13 µs to match a held one (release build).
public struct HeldRegex<Output>: @unchecked Sendable {
    public let regex: Regex<Output>
    public init(_ regex: Regex<Output>) { self.regex = regex }
}
