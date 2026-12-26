// What the lists of tabs are locked with in the folder the Macs share (OtherMacs.swift). The first Mac there makes the
// key and the user carries it to the others as a code, so whoever keeps the folder has nothing to read.
import Core
import CryptoKit
import Foundation

struct TabsKey: Equatable, Sendable {
    /// 16 random bytes.
    private let secret: Data

    init() { secret = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) } }

    /// Letters and digits that can't be taken for one another, as they are read from one screen and typed on another.
    private static let letters = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    /// The key as the user sees it: `7K2M-…`, 26 letters of 5 bits.
    var code: String {
        let bits = Self.bits(of: secret, each: 8) + [0, 0]
        let all = Self.numbers(bits, each: 5).map { Self.letters[Int($0)] }
        return stride(from: 0, to: all.count, by: 4).map { String(all[$0..<min($0 + 4, all.count)]) }
            .joined(separator: "-")
    }

    /// A code as it was typed: in small letters, with spaces, an O for a zero.
    init?(code: String) {
        var bits: [UInt8] = []
        for letter in code.uppercased() where letter != "-" && !letter.isWhitespace {
            let meant: Character = letter == "O" ? "0" : "IL".contains(letter) ? "1" : letter
            guard let value = Self.letters.firstIndex(of: meant), bits.count < 130 else { return nil }
            bits += Self.bits(of: [UInt8(value)], each: 5)
        }
        guard bits.count == 130, bits.suffix(2) == [0, 0] else { return nil }
        secret = Data(Self.numbers(bits.dropLast(2), each: 8))
    }

    /// The bits of some numbers, the highest first, and back.
    private static func bits(of numbers: some Sequence<UInt8>, each count: Int) -> [UInt8] {
        numbers.flatMap { number in (0..<count).reversed().map { (number >> UInt8($0)) & 1 } }
    }
    private static func numbers(_ bits: [UInt8], each count: Int) -> [UInt8] {
        stride(from: 0, to: bits.count, by: count).map { at in bits[at..<at + count].reduce(0) { $0 << 1 | $1 } }
    }

    private var key: SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: secret), info: Data("kelp browser tabs".utf8), outputByteCount: 32)
    }

    /// Locks a Mac's list. It opens only as that Mac's, so nobody can put one Mac's list in another's place.
    func lock(_ list: Data, of mac: String) throws -> Data {
        guard let sealed = try AES.GCM.seal(list, using: key, authenticating: Data(mac.utf8)).combined else {
            throw CryptoKitError.incorrectParameterSize
        }
        return sealed
    }
    /// Nil when it was locked with another key, or changed since.
    func open(_ sealed: Data, of mac: String) -> Data? {
        let opened = Result { try AES.GCM.open(.init(combined: sealed), using: key, authenticating: Data(mac.utf8)) }
        guard case .success(let list) = opened else { return nil }   // which of the two it is can't be told
        return list
    }

    // MARK: this Mac's own, in its keychain

    /// By the Mac's id, which Kelp and a copy of it for trying things out each have their own of.
    private static func account(_ mac: String) -> String { "browser.tabs." + mac }
    static func kept(_ mac: String) throws -> TabsKey? { try Keychain.find(account(mac)).flatMap(TabsKey.init(code:)) }
    func keep(_ mac: String) throws { try Keychain.set(code, account: Self.account(mac)) }
    static func forget(_ mac: String) { Keychain.delete(account(mac)) }
}
