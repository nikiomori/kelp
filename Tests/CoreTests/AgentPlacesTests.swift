import Testing

@testable import Core

/// A busy Mac still lets one task run, and with nothing deciding it there is always a place.
@Test(
    arguments: [
        (5, false, 0, 5), (5, false, 3, 2), (5, false, 6, 0), (5, true, 0, 1), (5, true, 1, 0), (5, true, 3, 0),
        (nil, false, 9, Int.max)
    ] as [(Int?, Bool, Int, Int)])
func placesLeftOnAMachine(most: Int?, busy: Bool, working: Int, free: Int) {
    #expect(AgentPlaces(most: most, isBusy: busy, working: working).free == free)
}

@Test(arguments: [(4, 2), (8, 2), (10, 3), (16, 5), (32, 8)])
func aMacHasPlacesByItsCores(cores: Int, places: Int) { #expect(AgentPlaces.most(cores: cores) == places) }

@Test(arguments: [(31, 1, false), (33, 1, true), (4, 2, true), (4, 4, true)] as [(Double, Int32, Bool)])
func aMacIsBusyByItsLoadAndItsMemory(load: Double, pressure: Int32, busy: Bool) {
    #expect(ThisMacLoad.isBusy(load: load, cores: 16, pressure: pressure) == busy)
}
