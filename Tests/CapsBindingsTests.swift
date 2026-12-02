import XCTest
@testable import HyperHelper

final class CapsBindingsTests: XCTestCase {
    private let engine = KeyEngine()
    private let caps = KeyEngine.capsProxy
    private let h: UInt16 = 4, j: UInt16 = 38, left: UInt16 = 123
    private var time: TimeInterval = 0

    @discardableResult
    private func send(_ code: UInt16, down: Bool, repeating: Bool = false) -> [KeyOutput] {
        time += 0.01
        return engine.handle(.key(code, down: down, repeating: repeating), physical: [], at: time)
    }

    func testSharedOutputIsHeldUntilBothPhysicalKeysAreReleased() {
        engine.capsBindings = [CapsBinding(source: h, action: .left), CapsBinding(source: j, action: .left)]
        send(caps, down: true)
        XCTAssertEqual(send(h, down: true), [.mappedKey(left, down: true, repeating: false)])
        XCTAssertEqual(send(j, down: true), [])
        XCTAssertEqual(send(h, down: true), [])
        XCTAssertEqual(send(h, down: false), [])
        send(caps, down: false)
        XCTAssertEqual(send(j, down: true, repeating: true), [.mappedKey(left, down: true, repeating: true)])
        XCTAssertEqual(send(j, down: false), [.mappedKey(left, down: false, repeating: false)])
        XCTAssertEqual(send(j, down: true), [.forward([])])
    }

    func testResetReleasesEachTargetOnceAndConsumesRemainingSourceEvents() {
        engine.capsBindings = [CapsBinding(source: h, action: .left), CapsBinding(source: j, action: .left)]
        send(caps, down: true)
        send(h, down: true)
        send(j, down: true)
        XCTAssertEqual(engine.reset(), [.mappedKey(left, down: false, repeating: false)])
        engine.capsBindings = []
        XCTAssertEqual(send(h, down: true, repeating: true), [])
        XCTAssertEqual(send(j, down: false), [])
        XCTAssertEqual(send(h, down: false), [])
        XCTAssertEqual(send(caps, down: false), [])
        send(caps, down: true)
        XCTAssertTrue(send(43, down: true).contains { if case .forward = $0 { return true }; return false })
    }

    func testTrialUsesAnUnboundPartnerAndRetainsConsumedKeyUntilRelease() {
        let binding = CapsBinding(source: j, action: .left)
        engine.capsBindings = [binding]
        var trial = CapsChordTrial()
        trial.waiting = true
        trial.partner = CapsTrialPartner.preferred(for: engine.capsBindings)
        XCTAssertEqual(trial.partner, .space)
        send(caps, down: true)

        func checked(_ code: UInt16, down: Bool, repeating: Bool = false) -> CapsChordTrial.Result {
            let output = send(code, down: down, repeating: repeating)
            return trial.handle(.key(code, down: down, repeating: repeating), capsChord: engine.isCapsChord,
                                outputs: output)
        }
        XCTAssertEqual(checked(j, down: true), .pass)
        XCTAssertEqual(checked(j, down: false), .pass)
        let space = trial.partner.code
        XCTAssertEqual(checked(space, down: true), .recognized)

        engine.capsBindings = []
        trial.waiting = true
        trial.partner = CapsTrialPartner.preferred(for: engine.capsBindings)
        XCTAssertEqual(trial.partner, .j)
        XCTAssertEqual(checked(j, down: true), .recognized)
        send(caps, down: false)
        XCTAssertEqual(checked(space, down: true, repeating: true), .consume)
        XCTAssertEqual(checked(space, down: false), .consume)
        XCTAssertEqual(checked(j, down: false), .consume)
        XCTAssertEqual(checked(space, down: true), .pass)
        XCTAssertEqual(CapsTrialPartner.preferred(for: [CapsBinding(source: j, action: .left, enabled: false)]), .j)
    }

    func testOnlyListedEnabledSourcePositionsAreCaptured() {
        let invalid = CapsBinding(source: caps, action: .f13)
        let disabled = CapsBinding(source: j, action: .block, enabled: false)
        let duplicate = CapsBinding(source: j, action: .left)
        let key = CapsBinding(source: h, action: .block)
        XCTAssertEqual(CapsBinding.validated([invalid, disabled, duplicate, key]), [disabled, key])
        engine.capsBindings = [disabled, key]
        send(caps, down: true)
        XCTAssertEqual(send(h, down: true), [])
        XCTAssertEqual(send(h, down: false), [])
        let output = send(j, down: true)
        XCTAssertTrue(output.contains { if case .forward = $0 { return true }; return false })
    }
}
