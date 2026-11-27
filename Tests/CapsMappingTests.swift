import XCTest
@testable import HyperHelper

final class CapsMappingTests: XCTestCase {
    func testChooseUnusedFunctionKeyAcrossMappings() {
        let choices = CapsProxy.candidates
        let occupied: CapsProxy.Pairs = [
            [CapsProxy.source: choices[0].usage, CapsProxy.destination: UInt64(8)],
            [CapsProxy.source: UInt64(9), CapsProxy.destination: choices[1].usage],
        ]
        XCTAssertEqual(CapsProxy.available(in: occupied)?.key, choices[2].key)
        XCTAssertNil(CapsProxy.available(in: occupied + [CapsProxy.pair(choices[2].usage)]))
    }

    func testAvoidsHardwareKeysAndSystemShortcuts() {
        let choices = CapsProxy.candidates
        XCTAssertNil(CapsProxy.available(in: [], functionKeyCount: 20))
        XCTAssertNil(CapsProxy.available(in: [], functionKeyCount: 19, reservedKeys: [choices[0].key]))
        XCTAssertEqual(CapsProxy.available(in: [], functionKeyCount: 18, reservedKeys: [choices[0].key])?.key, choices[1].key)
    }

    func testRestoresOnlyOurSinglePair() {
        let proxy = CapsProxy.candidates[0].usage
        let external: [String: Any] = [CapsProxy.source: UInt64(123), CapsProxy.destination: UInt64(456)]
        let current = [external, CapsProxy.pair(proxy)]
        let removed = CapsProxy.removingOwned(proxy, from: current)
        XCTAssertTrue((removed as NSArray).isEqual(to: [external]))
        XCTAssertFalse(CapsProxy.hasCaps(removed))
        XCTAssertTrue((CapsProxy.removingOwned(nil, from: current) as NSArray).isEqual(to: current))
    }

    func testExternalCapsReplacementSurvivesCleanup() {
        let original = CapsProxy.candidates[0].usage
        let external = [CapsProxy.pair(CapsProxy.candidates[1].usage)]
        let remaining = CapsProxy.removingOwned(original, from: external)
        XCTAssertTrue(CapsProxy.hasCaps(remaining))
        XCTAssertTrue((remaining as NSArray).isEqual(to: external))
    }
}
