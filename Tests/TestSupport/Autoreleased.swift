import Foundation

/// The bytes `work` left autoreleased: what a pool around it frees as it ends. Only the moment of that drain is
/// measured, not the whole of `work`, so what tests running beside it allocate meanwhile hardly counts.
public func autoreleasedBytes(_ work: () -> Void) -> Int {
    func inUse() -> Int {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return stats.size_in_use
    }
    var held = 0
    autoreleasepool {
        work()
        held = inUse()
    }
    return held - inUse()
}
