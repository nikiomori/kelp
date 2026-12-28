import Foundation
import Testing

@testable import Core

/// What a panel or a terminal says of an error: its words. Foundation's own errors, printed as they are, showed a dump
/// (`Error Domain=NSCocoaErrorDomain Code=4 … UserInfo={…}`) in a panel's error state.
@Test func anErrorIsSaidInWords() throws {
    struct Own: Error, CustomStringConvertible { let description = "gh isn’t signed in" }
    #expect(RPCError.internalError("no such project").rpcMessage == "no such project")
    #expect(Own().rpcMessage == "gh isn’t signed in")
    let missing = URL(fileURLWithPath: "/nonexistent/kelp-words")
    let read = #expect(throws: (any Error).self) { try Data(contentsOf: missing) }
    let run = #expect(throws: (any Error).self) { try Process.run(missing, arguments: []) }
    let foundation: [any Error] = try [
        #require(read), #require(run), CocoaError(.fileNoSuchFile), POSIXError(.ENOENT), URLError(.timedOut)
    ]
    for error in foundation {
        let words = error.rpcMessage
        #expect(!words.contains("Domain=") && !words.contains("UserInfo") && !words.contains("_nsError"), "\(words)")
        #expect(words == error.localizedDescription)
    }
    // One that says what was wrong with the JSON keeps saying it: Foundation's sentence for it names no field.
    let decoding = #expect(throws: DecodingError.self) { try JSONDecoder().decode([Int].self, from: Data("{}".utf8)) }
    #expect(try #require(decoding).rpcMessage == "\(try #require(decoding))")
}
