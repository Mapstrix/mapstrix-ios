import XCTest
@testable import MapstrixMaps

final class OfflineProgressTests: XCTestCase {
    private func part(_ completed: UInt64, _ required: UInt64, size: UInt64 = 0, tiles: UInt64 = 0, precise: Bool = true) -> PartStatus {
        PartStatus(completed: completed, required: required, size: size, tileSize: tiles, precise: precise, complete: completed == required)
    }

    func testStylesThatHaveNotStartedCountAsTheLargestKnownOne() {
        let p = PartStatus.combine([part(50, 100), nil])
        XCTAssertEqual(p.completedResourceCount, 50)
        XCTAssertEqual(p.requiredResourceCount, 200)
    }

    func testProgressDoesNotGoBackwardsWhenTheNextStyleStarts() {
        let before = PartStatus.combine([part(100, 100), nil])
        let after = PartStatus.combine([part(100, 100), part(1, 2, precise: false)])
        XCTAssertEqual(before.requiredResourceCount, 200)
        XCTAssertEqual(after.requiredResourceCount, 200)
        XCTAssertEqual(after.completedResourceCount, 101)
    }

    func testSharedTilesCountOnceInTheSize() {
        let p = PartStatus.combine([part(10, 10, size: 1_100, tiles: 1_000), part(10, 10, size: 1_200, tiles: 1_000)])
        XCTAssertEqual(p.completedResourceSize, 1_300)
        XCTAssertEqual(p.completedResourceCount, p.requiredResourceCount)
    }

    func testNothingKnownYet() {
        let p = PartStatus.combine([nil, nil])
        XCTAssertEqual(p.requiredResourceCount, 0)
        XCTAssertFalse(p.isRequiredResourceCountPrecise)
    }
}
