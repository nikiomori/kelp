import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinFiles
@testable import EditorKit
@_spi(Window) @testable import KelpKit

private let sums = "Имя;Сумма\r\nИванов;100\r\n"

/// `text` in Windows Cyrillic, or in UTF-16 as Excel saves its Unicode Text.
private func windows(_ text: String) throws -> Data { try #require(text.data(using: .windowsCP1251)) }
private func unicodeText(_ text: String) throws -> Data {
    Data([0xFF, 0xFE]) + (try #require(text.data(using: .utf16LittleEndian)))
}

/// What the status bar of `tab` says after the file's kind: Read Only, its encoding and the button, those shown.
@MainActor private func said(_ tab: FileTab) -> [String] {
    guard let bar = tab.statusBar else { return [] }
    let labels = bar.allSubviews(of: NSTextField.self).filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.stringValue)
    let known = ["Read Only", "Windows Cyrillic", "KOI8-R", "UTF-16", "Shift JIS", "UTF-8"]
    return labels.filter(known.contains) + (convert(in: tab) == nil ? [] : ["Convert to UTF-8"])
}
@MainActor private func convert(in tab: FileTab) -> PointerButton? {
    tab.statusBar?.allSubviews(of: PointerButton.self).first {
        $0.title == "Convert to UTF-8" && !$0.isHiddenOrHasHiddenAncestor
    }
}

/// A text file that isn't UTF-8 opens to read, is written by nothing but Convert to UTF-8, and is an ordinary file from
/// then on.
extension AppOfItsOwn {
    /// A tab on a new file, in a window that's never shown.
    private func opened(_ name: String, _ data: Data, in rig: AppRig) async throws -> FileTab {
        let path = rig.repo + "/" + name
        try data.write(to: URL(fileURLWithPath: path))
        let tab = FileTab(uri: TabURI.file(path), app: rig.app)
        await tab.loading?.value
        let holder = NSViewController()
        holder.view = tab.view
        rig.show(holder, 700, 400)
        // The daemon tells of the version there is, too: a tab still reading it would take it for a new one later on.
        #expect(try await waitFor { rig.app.latest(FileEvent.self, path) != nil && !tab.reading })
        return tab
    }
    private func onDisk(_ tab: FileTab) throws -> Data { try Data(contentsOf: tab.url) }

    /// It opens in the view of its kind, and the click makes that same tab one to edit, its line breaks kept.
    @Test func aFileInAnotherEncodingOpensToReadAndConverts() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        for (name, data, encoding) in [
            ("sums.csv", try windows(sums), "Windows Cyrillic"), ("sums.txt", try unicodeText(sums), "UTF-16"),
            ("sums.md", try #require(sums.data(using: .init(rawValue: 0x8000_0A02))), "KOI8-R")
        ] {
            let tab = try await opened(name, data, in: rig), editor = try #require(tab.editor)
            #expect(editor.text == sums && !editor.isEditable, "\(name)")
            #expect(said(tab) == ["Read Only", encoding, "Convert to UTF-8"], "\(name)")
            #expect(try onDisk(tab) == data, "\(name)")
            try #require(convert(in: tab)).onClick?()
            #expect(try await waitFor { editor.isEditable }, "\(name)")
            #expect(try onDisk(tab) == Data(sums.utf8) && said(tab) == [], "\(name)")
            #expect(tab.editor === editor && editor.text == sums && !tab.isEdited, "\(name)")
            editor.setText(sums + "Петров;5\r\n")
            #expect(await tab.save(), "\(name)")
            #expect(try onDisk(tab) == Data((sums + "Петров;5\r\n").utf8), "\(name)")
        }
    }

    /// A CSV's table takes typing in its cells once the file is converted, the cells already shown too.
    @Test func aConvertedTablesCellsCanBeTypedIn() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let tab = try await opened("sums.csv", try windows(sums), in: rig), csv = try #require(tab.csv)
        await csv.reading?.value
        #expect(csv.grid.rows == [["Имя", "Сумма"], ["Иванов", "100"]])
        func isEditable() -> Bool? {
            let cell = csv.grid.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView
            return cell?.textField?.isEditable
        }
        #expect(isEditable() == false)
        await tab.convert()
        #expect(isEditable() == true && csv.grid.rows == [["Имя", "Сумма"], ["Иванов", "100"]])
    }

    /// Saving, autosave and closing leave the file as it is, spaces at its lines' ends too.
    @Test func nothingElseWritesAFileInAnotherEncoding() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        rig.app.settings.set(SettingKeys.autoSave, true)
        defer { rig.app.settings.set(SettingKeys.autoSave, false) }
        let data = try windows("Договор подписан  \r\nСумма указана")
        let tab = try await opened("notes.txt", data, in: rig)
        #expect(!tab.autosave)
        #expect(await tab.save())
        #expect(await tab.autosaveNow())
        #expect(await tab.close())
        #expect(try onDisk(tab) == data && !tab.isEdited && tab.other != nil)
    }

    /// A version saved since the file was read isn't written over: the tab shows it, and that one converts.
    @Test func aVersionSavedMeanwhileIsReadAgainNotWrittenOver() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let tab = try await opened("sums.csv", try windows(sums), in: rig)
        let later = sums + "Петров;200\r\n", data = try windows(later)
        try data.write(to: tab.url, options: .atomic)
        await tab.convert()   // before the tab could hear of the new version
        #expect(try onDisk(tab) == data)
        #expect(tab.editor?.text == later && tab.editor?.isEditable == false)
        #expect(said(tab) == ["Read Only", "Windows Cyrillic", "Convert to UTF-8"])
        await tab.convert()
        #expect(try onDisk(tab) == Data(later.utf8) && tab.editor?.isEditable == true)
    }

    /// A file that wouldn't come back byte for byte opens to read, with nothing to click.
    @Test func aFileThatWouldLoseSomethingIsNotConverted() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        // The second code Shift JIS has for ≒.
        let data = try #require("名前,値段\r\n".data(using: .shiftJIS)) + [0x87, 0x90, 0x0D, 0x0A]
        let tab = try await opened("prices.txt", data, in: rig)
        #expect(tab.editor?.text == "名前,値段\r\n≒\r\n" && said(tab) == ["Read Only", "Shift JIS"])
        await tab.convert()
        #expect(try onDisk(tab) == data && tab.editor?.isEditable == false)
    }

    /// An agent's new version shows as it does in any tab. In UTF-8 it makes the tab an ordinary one, and in another
    /// encoding one to read.
    @Test func aNewVersionDecidesWhetherTheTabIsToRead() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let tab = try await opened("sums.txt", try windows(sums), in: rig)
        let versions: [(text: String, data: Data, said: [String])] = [
            ("Имя;Сумма\n", try windows("Имя;Сумма\n"), ["Read Only", "Windows Cyrillic", "Convert to UTF-8"]),
            ("Итого;7\n", Data("Итого;7\n".utf8), []),
            ("Имя\tСумма\n", try unicodeText("Имя\tСумма\n"), ["Read Only", "UTF-16", "Convert to UTF-8"])
        ]
        for version in versions {
            try version.data.write(to: tab.url, options: .atomic)
            #expect(try await waitFor { tab.editor?.text == version.text }, "\(version.text)")
            #expect(said(tab) == version.said && !tab.isEdited, "\(version.text)")
            #expect(tab.editor?.isEditable == version.said.isEmpty, "\(version.text)")
        }
    }

    /// Text a crash left behind waits while the file is only read, and comes back once it can be edited.
    @Test func unsavedTextComesBackOnceTheFileIsConverted() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let uri = TabURI.file(rig.repo + "/sums.txt"), kept = UnsavedBackup(app: rig.app, uri: uri)
        kept.keep("Мой текст\n")
        kept.waiting.flush()
        #expect(try await waitFor { kept.text != nil })
        let tab = try await opened("sums.txt", try windows(sums), in: rig)
        #expect(tab.editor?.text == sums && !tab.isEdited && tab.backup.text == "Мой текст\n")
        await tab.convert()
        #expect(tab.editor?.text == "Мой текст\n" && tab.isEdited)
        #expect(try onDisk(tab) == Data(sums.utf8))
    }

    /// A kind of file this Mac shows by itself is left to its preview, whatever encoding would take its bytes.
    @Test func aFileWithAPreviewIsNotReadInAnotherEncoding() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let path = rig.repo + "/scan.tga"
        try windows(sums).write(to: URL(fileURLWithPath: path))
        do {
            _ = try await FileTab.text(of: path, app: rig.app)
            Issue.record("read as text")
        } catch { #expect(Unopenable(error) == .binary) }
    }
}
