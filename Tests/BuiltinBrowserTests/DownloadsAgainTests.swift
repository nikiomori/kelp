import AppKit
import Core
import Foundation
import KelpKit
import Network
import TestSupport
import Testing
import os

@testable import AppTestKit
@testable import BuiltinBrowser

/// What a download says while it comes: how much of it is there and how long the rest takes at its pace.
@MainActor
@Test(
    arguments: [
        (156_000_000, 340_000_000, 92, "156 of 340 MB, 2 min left"),
        (1_200_000_000, 3_400_000_000, 1, "1.2 of 3.4 GB, 1 sec left"),
        (0, 340_000_000, nil, "0 of 340 MB"), (156_000_000, 0, nil, "156 MB"), (0, 0, nil, nil)
    ] as [(Int64, Int64, Int64?, String?)])
func howFarADownloadIs(size: Int64, total: Int64, seconds: Int64?, says: String?) {
    let item = Downloads.Item(URL(fileURLWithPath: "/x/a.zip")), start = Date(timeIntervalSinceReferenceDate: 0)
    (item.size, item.total) = (size, total)
    if let seconds {
        item.pace.came(0, at: start)
        item.pace.came((total - size) / seconds, at: start + 1)
    }
    #expect(item.line == says)
}

/// A pause or a burst moves the time that is left a little, not all of the way.
@MainActor @Test func aPaceIsEvenedOut() {
    var pace = Pace()
    let start = Date(timeIntervalSinceReferenceDate: 0)
    pace.came(0, at: start)
    #expect(pace.left(1000) == nil)
    pace.came(50, at: start + 0.5)   // too soon to say
    #expect(pace.left(1000) == nil)
    pace.came(100, at: start + 1)
    #expect(pace.left(1000) == 10)
    pace.came(100, at: start + 2)
    #expect(pace.left(1000) == 13)
}

/// The list as it was, but for private files and those still coming.
@MainActor @Test func theListOfDownloadsIsKept() throws {
    let list = FileManager.default.temporaryDirectory.appendingPathComponent("list-\(UUID().uuidString).plist")
    defer { unlink(list.path) }
    let downloads = Downloads(list: list), names = ["done", "failed", "private", "coming"],
        ids = names.map { _ in NSObject() }
    for (name, id) in zip(names, ids) {
        downloads.began(ObjectIdentifier(id), Progress(), to: URL(fileURLWithPath: "/x/\(name)")) {}
        downloads.items[0].isPrivate = name == "private"
    }
    downloads.items[2].source = URL(string: "https://a.example/failed")
    for (at, why) in [(0, nil), (1, "No room"), (2, nil)] { downloads.ended(ObjectIdentifier(ids[at]), size: 9, why) }
    func kept() -> [Downloads.Item] { Downloads(list: list).items }
    #expect(kept().map(\.file.lastPathComponent) == ["failed", "done"])
    #expect(kept().map(\.state) == [.failed("No room"), .done] && kept().map(\.canGoOn) == [true, false])
    let mode = try FileManager.default.attributesOfItem(atPath: list.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
    for _ in 0..<Downloads.most {
        let id = NSObject()
        downloads.began(ObjectIdentifier(id), Progress(), to: URL(fileURLWithPath: "/x/more")) {}
        downloads.ended(ObjectIdentifier(id), size: 1)
    }
    #expect(kept().count == Downloads.most && !kept().contains { $0.file.lastPathComponent == "done" })
    downloads.clear()
    #expect(kept().isEmpty && downloads.items.map(\.file.lastPathComponent) == ["coming"])
}

private let half = String(repeating: "a", count: 1_000_000), rest = String(repeating: "b", count: 1_000_000)

extension OneAtATime {
    @MainActor @Suite(.serialized) struct DownloadsAgainTests {
        /// What the site does once the user asks for the file again.
        enum Site: CaseIterable, Sendable { case goesOn, startsOver, isNew, isGone, asksToSignIn, nameIsTaken }

        /// A file whose connection is lost goes on from there after Kelp starts again, or comes from the start.
        @Test(.timeLimit(minutes: 1), arguments: Site.allCases) func aLostDownloadComesAgain(_ site: Site) async throws
        {
            let asked = OSAllocatedUnfairLock<[String]>(initialState: [])
            let tag = site == .startsOver ? "" : "ETag: \"v1\"\r\nAccept-Ranges: bytes\r\n"
            func file(_ status: String, _ body: String, of size: Int, more: String = "") -> String {
                "HTTP/1.1 \(status)\r\nContent-Type: application/zip\r\nContent-Length: \(size)\r\n"
                    + "Content-Disposition: attachment; filename=a.zip\r\n\(more)Connection: close\r\n\r\n" + body
            }
            let whole = half + rest
            let (first, lost) = (file("200 OK", half, of: 2_000_000, more: tag), file("200 OK", whole, of: 2_000_000))
            let going = file(
                "206 Partial Content", rest, of: 1_000_000,
                more: tag + "Content-Range: bytes 1000000-1999999/2000000\r\n")
            let new = file("200 OK", whole + "new", of: 2_000_003)
            let (server, address) = try await serving { request in
                let count = asked.withLock {
                    $0.append(request)
                    return $0.count
                }
                if count == 1 { return first }
                return switch site {
                case .goesOn: going
                case .startsOver, .nameIsTaken: lost
                case .isNew: new
                case .isGone: http("<title>Gone</title>", status: "403 Forbidden")
                case .asksToSignIn: http("<title>Sign In</title>")
                }
            }
            defer { server.cancel() }
            let rig = try AskRig(), place = rig.place, folder = tmp()
            defer {
                rig.window.orderOut(nil)
                try? FileManager.default.removeItem(at: folder)
            }
            rig.app.settings.set(SettingKeys.downloads, folder.path)
            BrowserTab.downloadsAllowed.insert("localhost")
            place.open(address)
            let list = try #require(Downloads.of(rig.app).list), before = Downloads.of(rig.app)
            #expect(try await waitFor { before.items.first.map { $0.state != .coming } == true })
            #expect(before.items.first?.state == .failed("Connection lost at 1 of 2 MB"))
            let to = folder.appendingPathComponent("a.zip")
            // The half stays only while something can go on from it.
            #expect(FileManager.default.fileExists(atPath: to.path) == (site != .startsOver))

            // As after Kelp starts again.
            let item = try #require(Downloads(list: list).items.first), all = Downloads.of(rig.app)
            all.items = [item]
            #expect(item.canGoOn)
            if site == .nameIsTaken { try Data("mine".utf8).write(to: to) }   // the half made way for the user's own
            all.again(item, in: place)
            #expect(item.state == .coming && !item.canGoOn)
            #expect(try await waitFor { item.state != .coming })
            if site == .nameIsTaken { #expect(try Data(contentsOf: to) == Data("mine".utf8)) }
            #expect(item.file.lastPathComponent == (site == .nameIsTaken ? "a-2.zip" : "a.zip"))
            let came = FileManager.default.contents(atPath: item.file.path).map { String(decoding: $0, as: UTF8.self) }
            let ranges = asked.withLock { $0.dropFirst().map { $0.contains("bytes=1000000-") } }
            switch site {
            case .goesOn: #expect(ranges == [true])
            case .startsOver, .nameIsTaken: #expect(ranges == [false])
            default: #expect(ranges == [true, false])   // what came wasn't the rest of the file
            }
            let isWhole = came == (site == .isNew ? whole + "new" : whole), isThere = came != nil
            if [.isGone, .asksToSignIn].contains(site) {
                #expect(item.state == .failed("The site doesn’t have this file any more") && !isThere)
            } else {
                #expect(item.state == .done && isWhole)
            }
            #expect(all.items.count == 1 && Downloads(list: list).items.first?.state == item.state)
        }

        /// Stopped before the site has answered, it stays stopped.
        @Test(.timeLimit(minutes: 1)) func oneAskedForAgainCanBeStopped() async throws {
            let (server, address) = try await serving { _ in
                http("words").replacing("text/html", with: "application/zip")
            }
            defer { server.cancel() }
            let rig = try AskRig(), all = Downloads.of(rig.app), folder = tmp()
            defer {
                rig.window.orderOut(nil)
                try? FileManager.default.removeItem(at: folder)
            }
            let item = Downloads.Item(folder.appendingPathComponent("a.zip"))
            (item.state, item.source) = (.failed("Stopped"), URL(string: address))
            all.items = [item]
            all.again(item, in: rig.place)
            all.stop(item)
            #expect(item.state == .failed("Stopped") && item.canGoOn)
            all.again(item, in: rig.place)
            #expect(try await waitFor { item.state == .done })
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["a.zip"])
        }
    }
}
