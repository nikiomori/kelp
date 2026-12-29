import Core
import DesignKit
import Foundation
import KelpKit
import UniformTypeIdentifiers

/// What a server's page says of a file there, and how much of it it shows.
enum HostFileWords {
    /// A file past this opens at its end, with its last `end` bytes: a log is read from there, and a server can be far.
    static let long = 5 << 20, end = 1 << 20

    /// What the page shows of a file.
    enum Shown: Equatable {
        /// All of it, as a tab does.
        case whole
        /// Its last lines: a long log.
        case end
        /// What it is, because there is nothing to read in it: an archive, a device, a link to nothing.
        case nothing
        /// That the user signed in can't open it.
        case locked
    }

    static func shown(_ entry: HostListing.Entry) -> Shown {
        guard entry.readable else { return .locked }
        guard entry.kind == .file else { return .nothing }
        let kind = type(entry)
        // Too big to open anywhere in Kelp: a film is then only named, and a text shown from its end.
        if previews(entry) { return entry.bytes <= Unopenable.openLimit ? .whole : .nothing }
        if binary(kind) { return .nothing }
        return entry.bytes > long ? .end : .whole
    }

    private static func type(_ entry: HostListing.Entry) -> UTType? {
        let ending = (entry.name as NSString).pathExtension.lowercased()
        return ending == "bin" ? nil : UTType(filenameExtension: ending)   // macOS takes it for an old Mac archive
    }
    /// What there is nothing to read in: an archive, or a film this Mac doesn't play. (A 3D scene may be both film and
    /// text.)
    private static func binary(_ type: UTType?) -> Bool {
        type?.conforms(to: .text) != true
            && [.archive, .diskImage, .database, .audiovisualContent].contains { type?.conforms(to: $0) == true }
    }
    /// Whether a file shows as it is though it isn't text: a picture, a PDF, a film, a document.
    static func previews(_ entry: HostListing.Entry) -> Bool { FilePreviews.kind(entry.name) != nil }

    // MARK: words

    /// "/etc/fail2ban · 612 bytes · changed 3 Dec, 14:22 · root, everyone can read"; in a `narrow` tab without the
    /// folder and who can read it.
    static func facts(
        _ node: HostNode, narrow: Bool = false, now: Date = .now, locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String {
        let entry = node.entry
        let changed = String(localized: "changed \(date(entry, now: now, locale: locale, timeZone: timeZone))")
        let middle = [bytes(entry.bytes, file: true), changed]
        return
            (narrow
            ? middle + [entry.owner]
            : [(node.path as NSString).deletingLastPathComponent] + middle + [access(entry)]).joined(separator: " · ")
    }

    /// When it changed, as a listing says it: the day and time this year, else the day and year.
    static func date(
        _ entry: HostListing.Entry, now: Date = .now, locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String {
        let date = Date(timeIntervalSince1970: entry.modified)
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        var style = Date.FormatStyle(locale: locale, timeZone: timeZone).day().month(.abbreviated)
        style =
            calendar.isDate(date, equalTo: now, toGranularity: .year) ? style.hour().minute() : style.year()
        return date.formatted(style)
    }

    /// "root, everyone can read": whose it is, and who else may look.
    static func access(_ entry: HostListing.Entry) -> String {
        if entry.mode & 0o004 != 0 { return String(localized: "\(entry.owner), everyone can read") }
        if entry.mode & 0o040 != 0 { return String(localized: "\(entry.owner), group \(entry.group) can read") }
        return String(localized: "only \(entry.owner) can read")
    }

    /// "Only root Can Read This"; a log of a group (root:adm) names the group too.
    static func locked(_ entry: HostListing.Entry) -> String {
        entry.mode & 0o040 != 0 && entry.group != entry.owner
            ? String(localized: "Only \(entry.owner) and Group \(entry.group) Can Read This")
            : String(localized: "Only \(entry.owner) Can Read This")
    }

    /// "An archive, 1.2 GB, made today at 17:28."
    static func noPreview(_ entry: HostListing.Entry) -> String {
        guard entry.kind == .file else {
            return String(localized: "It isn’t a file: a device, a pipe, or a link that leads nowhere.")
        }
        let formatter = DateFormatter()
        (formatter.dateStyle, formatter.timeStyle) = (.medium, .short)
        formatter.doesRelativeDateFormatting = true
        formatter.formattingContext = .middleOfSentence
        let made = formatter.string(from: Date(timeIntervalSince1970: entry.modified))
        let size = bytes(entry.bytes, file: true)
        return type(entry)?.conforms(to: .archive) == true
            ? String(localized: "An archive, \(size), made \(made).")
            : String(localized: "Not text, \(size), changed \(made).")
    }

    /// Whether what is typed over the tree is a path to go to, not a name to look for.
    static func isPath(_ typed: String) -> Bool { typed.hasPrefix("/") || typed == "~" || typed.hasPrefix("~/") }
}
