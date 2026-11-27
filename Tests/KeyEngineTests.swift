import XCTest
@testable import HyperHelper

final class KeyEngineTests: XCTestCase {
    private let engine = KeyEngine()
    private let caps = KeyEngine.capsProxy
    private let hyper: KeyModifiers = [.rightControl, .rightShift, .rightOption, .rightCommand]

    private func key(_ code: UInt16, _ down: Bool, _ time: TimeInterval,
                     _ physical: KeyModifiers = [], repeating: Bool = false,
                     language: String = "en") -> [KeyOutput] {
        engine.handle(.key(code, down: down, repeating: repeating),
                      physical: physical, at: time, language: language)
    }

    private func tapSpace() -> [KeyOutput] {
        [.modifier(59, modifiers: .leftControl),
         .key(49, down: true, repeating: false, modifiers: .leftControl),
         .key(49, down: false, repeating: false, modifiers: .leftControl),
         .modifier(59, modifiers: [])]
    }

    func testCapsSoloThresholdsAndOverlap() {
        XCTAssertEqual(key(caps, true, 0), [])
        XCTAssertEqual(engine.nextDeadline, 0.5)
        XCTAssertEqual(key(caps, false, 0.499), tapSpace())
        XCTAssertNil(engine.nextDeadline)

        XCTAssertEqual(key(caps, true, 2), [])
        XCTAssertEqual(engine.advance(to: 2.5), [.toggleCapsLock])
        XCTAssertEqual(key(caps, false, 2.7), tapSpace())

        XCTAssertEqual(key(caps, true, 4), [])
        XCTAssertEqual(key(caps, false, 5), [.toggleCapsLock])
        XCTAssertNil(engine.nextDeadline)
    }

    func testHyperUsesRightSidesAndReleasesBeforePartner() {
        _ = key(caps, true, 0)
        let chord = key(8, true, 0.08)
        XCTAssertEqual(chord.last, .forward(hyper))
        XCTAssertEqual(chord.dropLast().count, 4)
        XCTAssertNil(engine.nextDeadline)
        XCTAssertEqual(key(8, true, 0.4, repeating: true), [.forward(hyper)])
        let restore = key(caps, false, 0.6)
        XCTAssertEqual(restore.last, .modifier(54, modifiers: []))
        XCTAssertEqual(key(8, false, 0.7), [.forward([])])
        XCTAssertEqual(engine.advance(to: 1), [])
    }

    func testPunctuationRulesKeepThePartnerKeyUntilRelease() {
        _ = key(caps, true, 0)
        XCTAssertEqual(key(43, true, 0.1), [.key(105, down: true, repeating: false, modifiers: [])])
        _ = key(caps, false, 0.2)
        XCTAssertEqual(key(43, true, 0.3, repeating: true), [.key(105, down: true, repeating: true, modifiers: [])])
        XCTAssertEqual(key(43, false, 0.4), [.key(105, down: false, repeating: false, modifiers: [])])
        XCTAssertEqual(key(43, true, 0.45), [.forward([])])

        _ = key(caps, true, 1)
        XCTAssertEqual(key(47, true, 1.05), [])
        XCTAssertEqual(key(47, true, 1.06, repeating: true), [])
        XCTAssertEqual(key(caps, false, 1.15), [])
        XCTAssertEqual(key(47, false, 1.16), [])
        XCTAssertEqual(key(47, true, 1.17), [.forward([])])
    }

    func testPunctuationWithAnAlreadyPublishedHyperLayer() {
        _ = key(caps, true, 0)
        _ = key(8, true, 0.02)
        let result = key(43, true, 0.03)
        let bare = KeyOutput.key(105, down: true, repeating: false, modifiers: [])
        XCTAssertEqual(result.firstIndex(of: bare), 4)
        XCTAssertEqual(result.last, .modifier(54, modifiers: hyper))
        XCTAssertEqual(key(8, false, 0.04), [.forward(hyper)])
        XCTAssertTrue(key(43, false, 0.05).contains(.key(105, down: false, repeating: false, modifiers: [])))
    }

    func testIndependentPunctuationSwitchesAndPlainPhysicalCombos() {
        engine.enabled.remove(.comma)
        _ = key(caps, true, 0)
        XCTAssertEqual(key(43, true, 0.03).last, .forward(hyper))
        XCTAssertEqual(key(43, false, 0.04), [.forward(hyper)])
        _ = key(caps, false, 0.05)
        _ = key(caps, true, 1)
        XCTAssertEqual(key(47, true, 1.1), [])
        _ = key(47, false, 1.15)
        _ = key(caps, false, 1.2)
        XCTAssertEqual(key(43, true, 2, hyper), [.forward(hyper)])
    }

    func testTabTapChordAndDelayedRepeat() {
        _ = key(48, true, 0)
        XCTAssertEqual(key(48, false, 0.1), [.key(48, down: true, repeating: false, modifiers: []),
                                              .key(48, down: false, repeating: false, modifiers: [])])
        _ = key(48, true, 1)
        let superFlags: KeyModifiers = [.leftCommand, .leftOption, .leftControl]
        XCTAssertEqual(key(37, true, 1.01).last, .forward(superFlags))
        XCTAssertEqual(key(48, true, 1.6, repeating: true), [])
        XCTAssertEqual(key(37, false, 1.7), [.forward(superFlags)])
        XCTAssertEqual(key(48, false, 1.8).count, 3)

        engine.repeatDelay = 0.25
        engine.repeatInterval = 0.05
        _ = key(48, true, 2)
        XCTAssertEqual(engine.advance(to: 2.5), [.key(48, down: true, repeating: false, modifiers: [])])
        XCTAssertEqual(key(48, true, 2.55, repeating: true), [])
        XCTAssertEqual(engine.advance(to: 2.75), [.key(48, down: true, repeating: true, modifiers: [])])
        XCTAssertEqual(engine.nextDeadline, 2.8)
        XCTAssertEqual(key(48, false, 2.78), [.key(48, down: false, repeating: false, modifiers: []),
                                               .key(48, down: true, repeating: false, modifiers: []),
                                               .key(48, down: false, repeating: false, modifiers: [])])
        XCTAssertNil(engine.nextDeadline)
    }

    func testTypingAfterLongTabStopsTabRepeating() {
        _ = key(48, true, 0)
        _ = engine.advance(to: 0.5)
        XCTAssertNotNil(engine.nextDeadline)
        XCTAssertEqual(key(8, true, 0.7), [.forward([])])
        XCTAssertNil(engine.nextDeadline)
        XCTAssertEqual(engine.advance(to: 1.1), [])
        XCTAssertEqual(key(48, false, 1.2), [.key(48, down: false, repeating: false, modifiers: [])])
    }

    func testRightControlTapHoldAndChordUseDifferentSides() {
        _ = key(62, true, 0, .rightControl)
        XCTAssertEqual(key(62, false, 0.1), [.modifier(62, modifiers: .rightControl), .modifier(62, modifiers: [])])
        _ = key(62, true, 1, .rightControl)
        XCTAssertEqual(engine.advance(to: 1.5), [.modifier(62, modifiers: .rightControl)])
        XCTAssertEqual(key(0, true, 1.6, .rightControl), [.forward(.rightControl)])
        XCTAssertEqual(key(62, false, 1.8), [.modifier(62, modifiers: [])])

        _ = key(62, true, 2, .rightControl)
        let chord: KeyModifiers = [.leftControl, .leftShift, .leftCommand]
        XCTAssertEqual(key(0, true, 2.1, .rightControl).last, .forward(chord))
        XCTAssertEqual(key(62, false, 2.2).count, 3)
        XCTAssertEqual(key(0, false, 2.3), [.forward([])])
    }

    func testLeftAndRightCommandUseLanguageAtPress() {
        _ = key(55, true, 0, .leftCommand, language: "zh-Hans")
        XCTAssertEqual(key(55, false, 0.1), tapSpace())
        _ = key(55, true, 0.2, .leftCommand, language: "en-US")
        XCTAssertEqual(key(55, false, 0.3), [])
        _ = key(54, true, 0.4, .rightCommand, language: "en")
        XCTAssertEqual(key(54, false, 0.5), tapSpace())
        _ = key(54, true, 0.6, .rightCommand, language: "zh-Hans")
        XCTAssertEqual(key(54, false, 0.7), [])
    }

    func testCommandCopyClickAndScrollCancelTap() {
        for partner in [KeyInput.key(8, down: true, repeating: false),
                        .pointer(engages: true)] {
            _ = key(55, true, 0, .leftCommand, language: "zh")
            XCTAssertEqual(engine.handle(partner, physical: .leftCommand, at: 0.1, language: "zh"),
                           [.modifier(55, modifiers: .leftCommand), .forward(.leftCommand)])
            XCTAssertEqual(engine.handle(.pointer(engages: false), physical: .leftCommand, at: 0.12, language: "zh"),
                           [.forward(.leftCommand)])
            XCTAssertEqual(key(55, false, 0.2), [.modifier(55, modifiers: [])])
        }
    }

    func testCommandTabAndShiftTabDeliverAtTabDown() {
        _ = key(55, true, 0, .leftCommand, language: "zh")
        XCTAssertEqual(key(48, true, 0.1, .leftCommand),
                       [.modifier(55, modifiers: .leftCommand), .forward(.leftCommand)])
        XCTAssertEqual(key(55, false, 0.11), [.modifier(55, modifiers: [])])
        XCTAssertEqual(key(48, false, 0.12), [.forward([])])
        XCTAssertEqual(key(56, true, 1, .leftShift), [.forward(.leftShift)])
        XCTAssertEqual(key(48, true, 1.1, .leftShift), [.forward(.leftShift)])
        XCTAssertEqual(key(48, false, 1.2, .leftShift), [.forward(.leftShift)])
        XCTAssertEqual(key(56, false, 1.3), [.forward([])])
    }

    func testCommandPressedWithOtherPhysicalModifiersPassesThrough() {
        _ = key(56, true, 0, .leftShift)
        XCTAssertEqual(key(54, true, 0.1, [.leftShift, .rightCommand], language: "en"),
                       [.forward([.leftShift, .rightCommand])])
        XCTAssertEqual(key(54, false, 0.2, .leftShift), [.forward(.leftShift)])
    }

    func testPhysicalAndMappedSidesHaveIndependentOwnership() {
        _ = key(48, true, 0)
        _ = key(0, true, 0.1)
        XCTAssertEqual(key(59, true, 0.15, .leftControl), [])
        let releases = key(48, false, 0.2, .leftControl)
        XCTAssertEqual(releases.last, .modifier(55, modifiers: .leftControl))
        XCTAssertEqual(key(59, false, 0.3), [.forward([])])
    }

    func testResetCancelsHeldTimersAndReleasesSyntheticKeys() {
        _ = key(48, true, 0)
        _ = engine.advance(to: 0.5)
        XCTAssertEqual(engine.reset(), [.key(48, down: false, repeating: false, modifiers: [])])
        XCTAssertNil(engine.nextDeadline)
        XCTAssertEqual(engine.advance(to: 2), [])
        _ = key(caps, true, 3)
        _ = key(43, true, 3.1)
        XCTAssertEqual(engine.reset(), [.key(105, down: false, repeating: false, modifiers: [])])
    }

    func testChangingRulesWithHeldKeysDoesNotLeakOrphanReleases() {
        _ = key(48, true, 0)
        _ = engine.advance(to: 0.5)
        XCTAssertEqual(engine.reset(), [.key(48, down: false, repeating: false, modifiers: [])])
        engine.enabled.remove(.tab)
        XCTAssertEqual(key(48, true, 0.65, repeating: true), [])
        XCTAssertEqual(key(48, false, 0.7), [])
        XCTAssertEqual(key(48, true, 1), [.forward([])])

        _ = key(caps, true, 2)
        _ = key(43, true, 2.1)
        XCTAssertEqual(engine.reset(), [.key(105, down: false, repeating: false, modifiers: [])])
        XCTAssertEqual(key(43, false, 2.2), [])
        XCTAssertEqual(key(caps, false, 2.3), [])
        XCTAssertEqual(key(43, true, 2.4), [.forward([])])
    }

    func testResetUsesCurrentPhysicalModifiersAfterMissedRelease() {
        _ = key(55, true, 0, .leftCommand, language: "zh")
        _ = key(8, true, 0.1, .leftCommand)
        XCTAssertEqual(engine.reset(physical: []), [.modifier(55, modifiers: [])])
        XCTAssertEqual(engine.reset(physical: .rightOption), [])
        XCTAssertEqual(key(8, false, 2, .rightOption), [.forward(.rightOption)])
    }

    func testDisabledSourcesAndUntouchedRealCapsAreForwarded() {
        engine.enabled.removeAll()
        XCTAssertEqual(key(57, true, 0), [.forward([])])
        XCTAssertEqual(key(48, true, 0.1), [.forward([])])
        XCTAssertEqual(key(62, true, 0.2, .rightControl), [.forward(.rightControl)])
        XCTAssertEqual(key(62, false, 0.3), [.forward([])])
        XCTAssertEqual(key(55, true, 0.4, .leftCommand), [.forward(.leftCommand)])
        XCTAssertEqual(key(55, false, 0.5), [.forward([])])
    }
}
