import EditorKit
import Foundation

/// Where the values of a table's column come when it's sorted: numbers by their value, then words as the Finder sorts
/// them. To compare words that way is slow (half a second for 80,000 of them), so each value's place is kept. Sorted
/// again, after a row was deleted or an agent wrote one, a column looks its values up and compares only the new ones.
struct RowsOrder: Sendable {
    /// More new values than this are placed off the main thread (`placing`): these take some hundredths of a second.
    static let few = 2000

    private struct Value: Sendable {
        let text: String, number: Double?
        init(_ text: String) { (self.text, number) = (text, RowsGrid.number(text)) }
        static func < (a: Value, b: Value) -> Bool {
            switch (a.number, b.number) {
            case (let one?, let other?): one < other
            case (nil, nil): a.text.localizedStandardCompare(b.text) == .orderedAscending
            case (let one, _): one != nil
            }
        }
    }

    private var values: [Value] = []
    private(set) var places: [String: Int] = [:]

    init() {}

    private init(sorted values: [Value]) {
        self.values = values
        places.reserveCapacity(values.count)
        var place = 0
        for (index, value) in values.enumerated() {
            // A number written in two ways (7 and 7.0) has one place.
            if index > 0, value.number == nil || value.number != values[index - 1].number { place += 1 }
            places[value.text] = place
        }
    }

    /// The places of the values of `cells`, the new ones' found off the main thread.
    @concurrent func placing(_ cells: [String]) async -> RowsOrder {
        let all = Set(cells).subtracting([""]), new = all.filter { places[$0] == nil }.map(Value.init)
        let known = values.filter { all.contains($0.text) }
        return RowsOrder(sorted: Self.merged(known, await Self.sorted(new[...])))
    }

    /// Puts `order`, indexes of `cells`, in the order of those cells, up or down, the empty ones last either way. Cells
    /// of one place stay in the order they had. Returns false and leaves it when more than `few` of them are new here.
    mutating func sort(_ order: inout [Int], by cells: [String], ascending: Bool) -> Bool {
        var new = Set<String>()
        for cell in cells where places[cell] == nil && !cell.isEmpty {
            new.insert(cell)
            if new.count > Self.few { return false }
        }
        if !new.isEmpty {
            // Those that went are let go now and then, as a column written anew each second has only new ones.
            if values.count > 2 * cells.count + Self.few {
                let all = Set(cells)
                values.removeAll { !all.contains($0.text) }
            }
            place(new.map(Value.init).sorted(by: <))
        }
        let keys = cells.map { cell in places[cell].map { ascending ? $0 : -$0 } ?? .max }
        order.sort { keys[$0] < keys[$1] }
        return true
    }

    /// Puts a few among the many known, looking up where each goes.
    private mutating func place(_ new: [Value]) {
        var all: [Value] = [], rest = values[...]
        all.reserveCapacity(values.count + new.count)
        for value in new {
            let at = rest.partitionPoint { $0 < value }
            all += rest[..<at]
            all.append(value)
            rest = rest[at...]
        }
        self = RowsOrder(sorted: all + rest)
    }

    /// Sorts each half on a core of its own and puts the two together.
    private static func sorted(_ values: ArraySlice<Value>) async -> [Value] {
        if Task.isCancelled { return [] }
        guard values.count > few else { return values.sorted(by: <) }
        let middle = values.startIndex + values.count / 2
        async let first = sorted(values[..<middle]), second = sorted(values[middle...])
        return await merged(first, second)
    }

    private static func merged(_ a: [Value], _ b: [Value]) -> [Value] {
        var all: [Value] = [], i = 0, j = 0
        all.reserveCapacity(a.count + b.count)
        while i < a.count, j < b.count {
            if b[j] < a[i] {
                all.append(b[j])
                j += 1
            } else {
                all.append(a[i])
                i += 1
            }
        }
        return all + a[i...] + b[j...]
    }
}
