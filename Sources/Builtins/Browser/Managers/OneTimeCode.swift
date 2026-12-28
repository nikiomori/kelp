import CryptoKit
import Foundation

/// The codes an authenticator app shows (RFC 6238), from what a password manager keeps with a login: the bare secret,
/// or the `otpauth:` address of the site's QR code.
/// Limit: Steam's codes, which are letters, aren't made.
struct OneTimeCode: Equatable, Sendable {
    private enum Hash: String { case sha1 = "SHA1", sha256 = "SHA256", sha512 = "SHA512" }
    private var secret = Data(), hash = Hash.sha1, digits = 6, period = 30

    init?(_ text: String) {
        var words = text
        if text.contains(":") {
            guard let address = URLComponents(string: text), address.scheme?.lowercased() == "otpauth",
                address.host?.lowercased() == "totp"
            else { return nil }
            let said = Dictionary((address.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") }) { $1 }
            words = said["secret"] ?? ""
            guard let hash = Hash(rawValue: said["algorithm"]?.uppercased() ?? "SHA1"),
                let digits = Int(said["digits"] ?? "6"), let period = Int(said["period"] ?? "30"),
                (6...8).contains(digits), (1...300).contains(period)
            else { return nil }
            (self.hash, self.digits, self.period) = (hash, digits, period)
        }
        guard let secret = Self.base32(words), !secret.isEmpty else { return nil }
        self.secret = secret
    }

    func code(at time: Date) -> String {
        let step = withUnsafeBytes(of: UInt64(time.timeIntervalSince1970 / Double(period)).bigEndian) { Data($0) }
        let key = SymmetricKey(data: secret)
        let mac =
            switch hash {
            case .sha1: Array(HMAC<Insecure.SHA1>.authenticationCode(for: step, using: key))
            case .sha256: Array(HMAC<SHA256>.authenticationCode(for: step, using: key))
            case .sha512: Array(HMAC<SHA512>.authenticationCode(for: step, using: key))
            }
        let at = Int(mac[mac.count - 1] & 0xF)
        let number = mac[at..<at + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } & 0x7FFF_FFFF
        let text = String(number)
        return String((String(repeating: "0", count: digits) + text).suffix(digits))
    }

    /// The seconds until the next code.
    func left(at time: Date) -> TimeInterval {
        Double(period) - time.timeIntervalSince1970.truncatingRemainder(dividingBy: Double(period))
    }

    /// Spaces and dashes are there for the eye. nil when there is another character that isn't base32's.
    private static func base32(_ text: String) -> Data? {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var data = Data(), held: UInt32 = 0, bits = 0
        for character in text.uppercased() where !" -=".contains(character) {
            guard let value = letters.firstIndex(of: character) else { return nil }
            held = held << 5 | UInt32(value)
            bits += 5
            guard bits >= 8 else { continue }
            bits -= 8
            data.append(UInt8(truncatingIfNeeded: held >> UInt32(bits)))
            held &= 1 << UInt32(bits) - 1
        }
        return data
    }
}
