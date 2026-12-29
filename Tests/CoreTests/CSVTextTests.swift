import Foundation
import Testing

@testable import Core

private func made(_ edits: [CSVText.Edit], in text: String) -> String {
    edits.reversed().reduce(text as NSString) {
        $0.replacingCharacters(in: $1.range, with: $1.text) as NSString
    } as String
}

/// What splits the cells: the first row's, outside its quotes; a .tsv file's is a tab where it has one.
@Test(
    arguments: [
        ("a,b\n1,2", false, ","), ("a;b\n1;2", false, ";"), ("a\tb\n1\t2", false, "\t"), ("a;b,c\n", false, ","),
        ("\"a,b\"\tc\n", false, "\t"), ("\"a;b\"\n1", false, ","), ("5\" pipe;size\n", false, ";"),
        ("Name, first\tCity\n", true, "\t"), ("one\nx,y\n", true, "\t"), ("a,b\n1,2", true, ","), ("", false, ",")
    ] as [(String, Bool, Character)])
func aCSVsSeparatorIsItsFirstRows(text: String, tabs: Bool, separator: Character) {
    #expect(CSVText(text, tabs: tabs).separator == separator)
}

/// A quote inside a cell is one: only a cell that starts with it is in quotes. It took the rows after it in.
@Test(arguments: [
    ("a,b\n5\" pipe,3\n6\" pipe,4\n", [["a", "b"], ["5\" pipe", "3"], ["6\" pipe", "4"]]),
    ("a,b\n1, \"x,y\"\n", [["a", "b"], ["1", " x,y"]]),
    ("a,b\r1,2\r", [["a", "b"], ["1", "2"]]),   // an old Mac's line breaks
    ("a,b\n\n,\n\"two\r\nlines\",\"\"\n", [["a", "b"], ["", ""], ["two\nlines", ""]])
])
func aCSVsCellsAreReadAsWritten(text: String, rows: [[String]]) {
    #expect(CSVText(text).rows == rows)
}

/// A cell changed changes that cell in the text and nothing else of the file.
@Test(arguments: [
    ("a,b\n\"1\",\"2\"\n\n3,4", 1, 1, "x", "a,b\n\"1\",\"x\"\n\n3,4"),   // its quotes, a blank line, no last line break
    ("\u{FEFF}a;b\r\n1;2\r\n3;4\r\n", 2, 0, "x;y", "\u{FEFF}a;b\r\n1;2\r\n\"x;y\";4\r\n"),
    ("a\tb\n1, 2\t3\n", 1, 1, "x, y", "a\tb\n1, 2\tx, y\n"),
    ("a,b,c\n1\n2,3,4\n", 1, 2, "x", "a,b,c\n1,,x\n2,3,4\n"),   // a row shorter than the names
    ("a,b\n\"one\r\ntwo\",2\r\n", 1, 0, "one\nthree", "a,b\n\"one\r\nthree\",2\r\n"),
    ("a,b\n👩‍👩‍👧,2\nя,4\n", 2, 1, "say \"hi\"", "a,b\n👩‍👩‍👧,2\nя,\"say \"\"hi\"\"\"\n"),
    ("a\n1\n2\n", 1, 0, "", "a\n\"\"\n2\n"),   // not a blank line, which is no row
    // A name with another separator goes in quotes: it says what splits the cells.
    ("a;b\n1;2\n", 0, 1, "Price, EUR", "a;\"Price, EUR\"\n1;2\n"),
    ("\u{FEFF}a,b\r\n1,2,3\r\n", 0, 2, "x", "\u{FEFF}a,b,x\r\n1,2,3\r\n")   // a name for cells past the names
])
func aCellChangedChangesOnlyItself(text: String, row: Int, column: Int, value: String, after: String) throws {
    var file = CSVText(text)
    let edit = file.set(value, row: row, column: column, in: text)
    #expect(made([try #require(edit)], in: text) == after)
    #expect(CSVText(after).rows == file.rows)
    let again = file.set(value, row: row, column: column, in: after)
    #expect(again == nil, "it has it already")
    // The rows under it are found where they are now.
    let next = file.set("end", row: file.rows.count - 1, column: 0, in: after)
    #expect(CSVText(made([try #require(next)], in: after)).rows == file.rows)
}

/// A row added goes under the last and one deleted goes with its line; the file ends as it did.
@Test(arguments: [
    ("a,b\n1,2\n3,4\n", [1], "a,b\n3,4\n", "a,b\n3,4\n,\n"),
    ("a,b\r\n1,2\r\n3,4", [1, 2], "a,b", "a,b\n,"),   // no line break left to go by
    ("a,b\r\n\"1\",2\r\n3,4\r\n5,6", [2], "a,b\r\n\"1\",2\r\n5,6", "a,b\r\n\"1\",2\r\n5,6\r\n,"),
    ("a\n1\n\n2\n", [2], "a\n1\n\n", "a\n1\n\"\"\n\n"),
    ("a,b\n1,2\n", [0], "a,b\n1,2\n", "a,b\n1,2\n,\n")   // the names stay
])
func aRowComesAndGoesWithItsLine(text: String, gone: [Int], deleted: String, added: String) throws {
    var file = CSVText(text)
    let edits = file.delete(IndexSet(gone), in: text)
    #expect(made(edits, in: text) == deleted)
    #expect(CSVText(deleted).rows == file.rows)
    let edit = file.add(in: deleted)
    #expect(made([try #require(edit)], in: deleted) == added)
    #expect(CSVText(added).rows == file.rows)
}

/// `file` is what `edits` make of `text`, and knows where each of its rows is in it.
private func check(_ file: CSVText, _ edits: [CSVText.Edit], in text: String, make after: String) throws {
    #expect(made(edits, in: text) == after)
    #expect(CSVText(after).rows == file.rows && CSVText(after).separator == file.separator)
    for row in file.rows.indices {
        var next = file
        let edit = next.set("end", row: row, column: 0, in: after)
        #expect(CSVText(made([try #require(edit)], in: after)).rows == next.rows)
    }
}

/// A column put in adds a separator to each row that reaches it, and nothing else of the file changes: later cells stay
/// under their names, and a short row stays short.
@Test(
    arguments: [
        ("a,b\n1,2\n3\n", "n", 0, "a,n,b\n1,,2\n3\n"), ("a,b\n1,2\n3\n", "n", 1, "a,b,n\n1,2,\n3\n"),
        ("\u{FEFF}\"a\";b\r\n\r\n\"1;\";\"2\"\r\n3;4", "n", 0, "\u{FEFF}\"a\";n;b\r\n\r\n\"1;\";;\"2\"\r\n3;;4"),
        ("a,b\n1,2,3\n", "n", 1, "a,b,n\n1,2,,3\n"),   // the cell past the names stays past them
        ("a\n1,2,3\n4\n", "n", 2, "a,,,n\n1,2,3,\n4\n"),   // after a column without a name
        ("a\n\"\"\n\"x\"\"\ny\"\n", "n", 0, "a,n\n\"\",\n\"x\"\"\ny\",\n"),
        ("a;b\n1;2\n", "Price, EUR", 1, "a;b;\"Price, EUR\"\n1;2;\n")
    ] as [(String, String, Int, String)])
func aColumnPutInChangesOnlyItsPlace(text: String, name: String, column: Int, after: String) throws {
    var file = CSVText(text)
    let edits = file.insertColumn(name, after: column, in: text)
    try check(file, edits, in: text, make: after)
}

/// A column deleted goes with one separator a row. A row too short for it stays, and one left without a cell stays a
/// row. A cell that would be split once no name shows the separator goes in quotes.
@Test(
    arguments: [
        ("a,b,c\n1,2,3\n4\n", 1, "a,c\n1,3\n4\n"),
        ("\u{FEFF}a;\"b\"\r\n\r\n1;\"2;\"\r\n3", 1, "\u{FEFF}a\r\n\r\n1\r\n3"),
        ("a,b\n1\n,2\n\"\"\n", 0, "b\n\"\"\n2\n\"\"\n"), ("a,b\n,2\n1,\n", 1, "a\n\"\"\n1\n"),
        ("a,b\n1,2,3\n", 2, "a,b\n1,2\n"), ("a,b\n1,2,3\n", 1, "a\n1,3\n"),
        ("a;b\n1,5;2\n\"3,5\";4\n6,7\n", 1, "a\n\"1,5\"\n\"3,5\"\n\"6,7\"\n"), ("a\tx;b\n1;2\n", 1, "\"a\tx\"\n1\n")
    ] as [(String, Int, String)])
func aColumnDeletedGoesWithItsSeparator(text: String, column: Int, after: String) throws {
    var file = CSVText(text)
    let edits = file.deleteColumn(column, in: text)
    try check(file, edits, in: text, make: after)
}
