import CoreGraphics
import XCTest
@testable import HyperHelper

final class EventAdapterTests: XCTestCase {
    func testTrialRecognizesOnlyTheActualCapsChordAndConsumesTheWholeJPress() {
        let engine = KeyEngine()
        var trial = CapsChordTrial()
        var time: TimeInterval = 0
        func send(_ input: KeyInput, physical: KeyModifiers = []) -> CapsChordTrial.Result {
            time += 0.01
            let outputs = engine.handle(input, physical: physical, at: time)
            return trial.handle(input, capsChord: engine.isCapsChord, outputs: outputs)
        }
        let jDown = KeyInput.key(38, down: true, repeating: false)
        let jUp = KeyInput.key(38, down: false, repeating: false)
        let hyper: KeyModifiers = [.rightShift, .rightControl, .rightOption, .rightCommand]
        trial.waiting = true
        XCTAssertEqual(send(jDown, physical: hyper), .pass)
        XCTAssertEqual(send(jUp), .pass)
        XCTAssertTrue(trial.waiting)
        XCTAssertEqual(send(.key(KeyEngine.capsProxy, down: true, repeating: false)), .pass)
        XCTAssertEqual(send(jDown), .recognized)
        XCTAssertFalse(trial.waiting)
        XCTAssertEqual(send(.key(KeyEngine.capsProxy, down: false, repeating: false)), .pass)
        XCTAssertEqual(send(.key(38, down: true, repeating: true)), .consume)
        XCTAssertEqual(send(jUp), .consume)
        XCTAssertEqual(send(jDown), .pass)
        XCTAssertEqual(send(jUp), .pass)
    }

    func testWritesBothModifierFamiliesAndSidesPreservingUnrelatedFlags() {
        let base: CGEventFlags = [.maskCommand, .maskNumericPad, .maskAlphaShift, .maskSecondaryFn]
        let target: KeyModifiers = [.leftShift, .rightOption, .rightControl]
        let flags = EventModifiers.writing(target, to: base)
        XCTAssertTrue(flags.contains([.maskShift, .maskAlternate, .maskControl, .maskAlphaShift, .maskSecondaryFn, .maskNumericPad]))
        XCTAssertFalse(flags.contains(.maskCommand))
        XCTAssertEqual(EventModifiers.read(flags, previous: []), target)
    }

    func testFamilyOnlyEventsStillDistinguishRightAndLeftCommand() {
        let right = EventModifiers.read(.maskCommand, previous: [], changed: 54)
        XCTAssertEqual(right, .rightCommand)
        let both = EventModifiers.read(.maskCommand, previous: right, changed: 55)
        XCTAssertEqual(both, [.leftCommand, .rightCommand])
        XCTAssertEqual(EventModifiers.read(.maskCommand, previous: both, changed: 54), .leftCommand)
        XCTAssertEqual(EventModifiers.read([], previous: .leftCommand, changed: 55), [])
    }

    func testF13IsBareAndEventPairsAreTaggedWithoutPostingToDesktop() throws {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = try XCTUnwrap(KeyboardService.keyboardEvent(
                source: source, code: 105, down: down, repeatKey: false, modifier: false,
                sides: [], base: [.maskCommand, .maskShift, .maskAlternate, .maskControl, .maskSecondaryFn], tag: 123, bare: true))
            XCTAssertEqual(event.type, down ? .keyDown : .keyUp)
            XCTAssertEqual(event.flags, [])
            XCTAssertEqual(event.getIntegerValueField(.keyboardEventKeycode), 105)
            XCTAssertEqual(event.getIntegerValueField(.eventSourceUserData), 123)
        }
    }

    func testQuartzModifierEventHasItsSideAndTabRepeatHasItsRepeatBit() throws {
        let command = try XCTUnwrap(KeyboardService.keyboardEvent(
            source: nil, code: 54, down: true, repeatKey: false, modifier: true,
            sides: .rightCommand, base: [], tag: 42))
        XCTAssertEqual(command.type, .flagsChanged)
        XCTAssertEqual(EventModifiers.read(command.flags, previous: []), .rightCommand)
        let tab = try XCTUnwrap(KeyboardService.keyboardEvent(
            source: nil, code: 48, down: true, repeatKey: true, modifier: false,
            sides: [], base: [], tag: 42))
        XCTAssertEqual(tab.getIntegerValueField(.keyboardEventAutorepeat), 1)
    }
}
