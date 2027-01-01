import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser

/// The codes RFC 6238 lists for its three secrets, in base32, and the time each is for.
@Test(arguments: [
    ("SHA1", "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", 59, "94287082"),
    ("SHA1", "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", 1_111_111_109, "07081804"),
    ("SHA1", "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", 20_000_000_000, "65353130"),
    ("SHA256", "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZA", 59, "46119246"),
    (
        "sha512",
        "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNA",
        59, "90693936"
    )
])
func aCodeIsTheOneAnAuthenticatorShows(hash: String, secret: String, time: Double, code: String) throws {
    let address = "otpauth://totp/Shop:robin?issuer=Shop&secret=\(secret)&algorithm=\(hash)&digits=8&period=30"
    #expect(try #require(OneTimeCode(address)).code(at: Date(timeIntervalSince1970: time)) == code)
}

/// A bare secret, as people paste it, gives six digits every half a minute.
@Test func aBareSecretMakesCodesToo() throws {
    let code = try #require(OneTimeCode("gezd gnbv gy3t-qojq gezd gnbv gy3t qojq="))
    #expect(code.code(at: Date(timeIntervalSince1970: 59)) == "287082")
    #expect(code.left(at: Date(timeIntervalSince1970: 59)) == 1)
    #expect(code == OneTimeCode("otpauth://totp/x?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"))
}

@Test(arguments: [
    "", "not base32!", "steam://GEZDGNBV", "otpauth://hotp/x?secret=GEZDGNBV&counter=1", "otpauth://totp/x",
    "otpauth://totp/x?secret=GEZDGNBV&algorithm=MD5", "otpauth://totp/x?secret=GEZDGNBV&digits=40",
    "otpauth://totp/x?secret=GEZDGNBV&period=0"
])
func whatMakesNoCodesIsLeftOut(text: String) { #expect(OneTimeCode(text) == nil) }
