import Core
import DesignKit
import SwiftUI

/// "Worktrees 20.1 GB" above the biggest worktrees. Worktrees inside the project are named by their path in it
/// (`.claude/worktrees/…`).
@_spi(Window) public struct WorktreeSizes: View {
    let items: [RepoWorktreeSizes.Item]?, root: String
    package init(items: [RepoWorktreeSizes.Item]?, root: String) { (self.items, self.root) = (items, root) }
    public var body: some View {
        if let items, !items.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                HStack {
                    Text("Worktrees")
                    Spacer(minLength: Metrics.gapWide)
                    Text(Self.size(items.reduce(0) { $0 + $1.bytes })).monospacedDigit()
                }.font(.ui(TextSize.row))
                ForEach(items.prefix(8), id: \.path) { worktree in
                    HStack(spacing: Metrics.gap) {
                        Text(Self.name(worktree.path, root: root)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: Metrics.gapWide)
                        Text(Self.size(worktree.bytes)).monospacedDigit()
                    }.font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                }
                if items.count > 8 {
                    Text("\(items.count - 8) more").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                }
            }
        } else {
            (items == nil ? Text("Measuring worktrees…") : Text("No other git worktrees")).font(.ui(TextSize.caption))
                .foregroundStyle(.secondary)
        }
    }
    static func name(_ path: String, root: String) -> String {
        Paths.relative(path, to: root) ?? (path as NSString).abbreviatingWithTildeInPath
    }
    static func size(_ bytes: Int) -> String {
        DesignKit.bytes(bytes, file: true)
    }
}
