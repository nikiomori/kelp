import AppKit
import Core
import DesignKit

/// How a table's columns look: their widths, the ones hidden, and the order its rows are read in. The tab keeps it per
/// database and table (`DatabaseTab.keepLook`), so a table opened again looks as it was left.
struct ColumnsLook: Codable, Equatable {
    struct Order: Codable, Equatable {
        var column: String, ascending: Bool
    }
    var widths: [String: Double] = [:]
    var hidden: [String] = []
    var orders: [Order] = []
}

extension ResultGrid {
    var look: ColumnsLook {
        var look = ColumnsLook(orders: orders)
        for (name, column) in named {
            look.widths[name] = Double(column.width)
            if column.isHidden { look.hidden.append(name) }
        }
        return look
    }

    /// Gives the columns the widths `look` has for them, and hides the ones it hid. A column it doesn't know keeps
    /// the width it was given.
    func apply(_ look: ColumnsLook) {
        for (name, column) in named {
            if let width = look.widths[name] { column.width = CGFloat(width) }
            column.isHidden = look.hidden.contains(name)
        }
    }

    /// The result's columns by name, without the rows' numbers.
    private var named: [(String, NSTableColumn)] {
        table.tableColumns.compactMap { column in
            Int(column.identifier.rawValue).flatMap { columns.indices.contains($0) ? (columns[$0], column) : nil }
        }
    }

    /// Gives the result's column at `index` its header and tooltip.
    func head(_ column: NSTableColumn, _ index: Int) {
        column.headerCell.attributedStringValue = header(columns[index], right: numeric.contains(index))
        column.headerToolTip = describe(columns[index])
    }

    /// The column's header: its name, and a key's mark for a primary key. The type, NOT NULL and what the column
    /// refers to are in its tooltip and in Structure.
    private func header(_ name: String, right: Bool) -> NSAttributedString {
        let text = NSMutableAttributedString(
            string: name,
            attributes: [
                .font: NSFont.ui(TextSize.caption, weight: .semibold), .foregroundColor: NSColor.labelColor,
                .paragraphStyle: Self.aligned(right ? .right : .left)
            ])
        if let target = info[name]?.target {   // where the key leads, quieter than the name
            text.append(
                NSAttributedString(
                    string: " → " + target.table,
                    attributes: [
                        .font: NSFont.ui(TextSize.caption), .foregroundColor: NSColor.secondaryLabelColor,
                        .paragraphStyle: Self.aligned(right ? .right : .left)
                    ]))
        }
        if info[name]?.primary == true {
            let mark = NSTextAttachment()
            mark.image = NSImage.symbol("key.fill", String(localized: "primary key")).withSymbolConfiguration(
                .chrome(TextSize.of(Metrics.iconTiny)).applying(.init(hierarchicalColor: .secondaryLabelColor)))
            text.append(NSAttributedString(string: " "))
            text.append(NSAttributedString(attachment: mark))
        }
        return text
    }

    private func describe(_ name: String) -> String {
        guard let column = info[name] else { return name }
        return [
            "\(name): \(column.type)", column.nullable ? nil : "NOT NULL",
            column.primary ? String(localized: "primary key") : nil,
            column.references.map { String(localized: "refers to \($0)") }
        ].compactMap { $0 }.joined(separator: " · ")
    }
}
