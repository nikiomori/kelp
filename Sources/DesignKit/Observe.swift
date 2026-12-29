import Foundation
import Observation

/// Calls `changed` now (unless `now` is false, because the first value is already shown) and whenever `value` changes.
/// This is Observation for AppKit code. With an `owner` (a tab, say), it stops once the owner is gone.
@MainActor
public func track<T: Equatable>(
    owner: AnyObject? = nil, now: Bool = true, _ value: @escaping @MainActor () -> T,
    changed: @escaping @MainActor (T) -> Void
) {
    Tracker(owner: owner, value: value, changed: changed, quiet: !now).run()
}

/// Several values `track`ed as one, for what is done the same whichever of them changed:
/// `track { Values(app.repos, app.worktrees) } changed: { _ in refresh() }`.
public struct Values<each T: Equatable>: Equatable {
    let values: (repeat each T)
    public init(_ values: repeat each T) { self.values = (repeat each values) }
    public static func == (a: Self, b: Self) -> Bool {
        for (l, r) in repeat (each a.values, each b.values) { guard l == r else { return false } }
        return true
    }
}

/// A value worked out from others, kept until they change: for what each row of a list asks anew. It follows nothing
/// itself: a `track` that asks for it follows what it is asked `from`.
@MainActor
public final class Kept<From: Equatable, Value> {
    private var last: (from: From, value: Value)?
    public init() {}

    public func value(from: From, _ make: () -> Value) -> Value {
        if let last, last.from == from { return last.value }
        let value = make()
        last = (from, value)
        return value
    }
}

/// One `track`. Its owner keeps it, so it goes with its owner, along with what `value` reads: kept by the observation,
/// it would keep an app's model for as long as a value of the model didn't change. With no owner, the observation does.
@MainActor
private final class Tracker<T: Equatable> {
    weak var owner: AnyObject?
    let owned: Bool
    let value: @MainActor () -> T, changed: @MainActor (T) -> Void
    var last: T?
    var quiet: Bool

    init(owner: AnyObject?, value: @escaping @MainActor () -> T, changed: @escaping @MainActor (T) -> Void, quiet: Bool)
    {
        self.owner = owner
        owned = owner != nil
        self.value = value
        self.changed = changed
        self.quiet = quiet
        if let owner {
            // A key of its own: an owner tracks many values.
            objc_setAssociatedObject(owner, Unmanaged.passUnretained(self).toOpaque(), self, .OBJC_ASSOCIATION_RETAIN)
        }
    }

    func run() {
        if owned, owner == nil { return }
        let unowned = owned ? nil : self
        // onChange runs on whatever thread made the change, so the next look happens on main, on the next run-loop
        // turn.
        let current = withObservationTracking {
            value()
        } onChange: { [weak self] in
            DispatchQueue.main.async { (self ?? unowned)?.run() }
        }
        if current != last {
            last = current
            if quiet { quiet = false } else { changed(current) }
        }
    }
}
