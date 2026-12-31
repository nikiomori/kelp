import Foundation

/// Pure split-tree for a tab. UI is rebuilt from it, so it is easy to test and persist.
public indirect enum LayoutNode: Codable, Equatable, Sendable {
    case pane(String)
    case split(vertical: Bool, children: [LayoutNode])   // vertical = side-by-side

    public var sessions: [String] {
        switch self {
        case .pane(let session): [session]
        case .split(_, let children): children.flatMap(\.sessions)
        }
    }

    public func removing(_ id: String) -> LayoutNode? {
        switch self {
        case .pane(let session): return session == id ? nil : self
        case .split(let vertical, let children):
            let kept = children.compactMap { $0.removing(id) }
            if kept.isEmpty { return nil }
            return kept.count == 1 ? kept[0] : .split(vertical: vertical, children: kept)
        }
    }

    /// Put `new` next to `target`. `vertical` = side-by-side; `before` places it left/top.
    public func inserting(_ new: String, beside target: String, vertical: Bool, before: Bool) -> LayoutNode {
        switch self {
        case .pane(let session):
            guard session == target else { return self }
            let pair: [LayoutNode] = before ? [.pane(new), self] : [self, .pane(new)]
            return .split(vertical: vertical, children: pair)
        case .split(let splitVertical, let children):
            if splitVertical == vertical, let index = children.firstIndex(of: .pane(target)) {
                var newChildren = children
                newChildren.insert(.pane(new), at: before ? index : index + 1)
                return .split(vertical: splitVertical, children: newChildren)
            }
            return .split(
                vertical: splitVertical,
                children: children.map { $0.inserting(new, beside: target, vertical: vertical, before: before) })
        }
    }

    /// The pane on the right of `id`: the first pane of what follows it in the nearest side-by-side split. Nil when
    /// nothing is on its right.
    public func pane(rightOf id: String) -> String? {
        guard case .split(let vertical, let children) = self,
            let i = children.firstIndex(where: { $0.sessions.contains(id) })
        else { return nil }
        if let inner = children[i].pane(rightOf: id) { return inner }
        return vertical && i + 1 < children.count ? children[i + 1].sessions.first : nil
    }

    /// The pane on the left of `id`: the last pane of what is before it in the nearest side-by-side split.
    public func pane(leftOf id: String) -> String? {
        guard case .split(let vertical, let children) = self,
            let i = children.firstIndex(where: { $0.sessions.contains(id) })
        else { return nil }
        if let inner = children[i].pane(leftOf: id) { return inner }
        return vertical && i > 0 ? children[i - 1].sessions.last : nil
    }

    /// The pane that takes the room of `id` once that is gone: the next one in its split, or the one before. Nil when
    /// it is the only one.
    public func pane(inPlaceOf id: String) -> String? {
        guard case .split(_, let children) = self,
            let i = children.firstIndex(where: { $0.sessions.contains(id) })
        else { return nil }
        return children[i].pane(inPlaceOf: id) ?? children.dropFirst(i + 1).first?.sessions.first
            ?? children.prefix(i).last?.sessions.last
    }

    /// One key per split, made from its children's first panes, under which the UI keeps divider positions.
    public var splitKeys: Set<String> {
        guard case .split(_, let children) = self else { return [] }
        return children.reduce(into: [Self.splitKey(children)]) { $0.formUnion($1.splitKeys) }
    }
    public static func splitKey(_ children: [LayoutNode]) -> String {
        children.compactMap(\.sessions.first).joined(separator: ",")
    }
}
