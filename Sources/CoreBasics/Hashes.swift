import CryptoKit
import Foundation

extension Data {
    /// The data's SHA-256, as hex.
    public var sha256: String { SHA256.hash(data: self).hex }
}

extension Sequence where Element == UInt8 {
    /// The bytes as hex, the way `shasum` writes them.
    public var hex: String { map { String(format: "%02x", $0) }.joined() }
}
