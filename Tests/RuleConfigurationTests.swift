import XCTest
@testable import HyperHelper

final class RuleConfigurationTests: XCTestCase {
    func testAllNonemptyChordsHaveDistinctLabelsAndLeftAndRightOutputs() {
        let choices = ModifierChord.allCases
        XCTAssertEqual(Set(choices.map(\.rawValue)), Set(1...15))
        XCTAssertEqual(Set(choices.map(\.symbols)).count, 15)
        XCTAssertEqual(Set(choices.map(\.keyNames)).count, 15)
        for trigger in ChordTrigger.allCases {
            let outputs = choices.map { $0.keyModifiers(for: trigger) }
            let allowed: KeyModifiers = trigger == .caps
                ? [.rightShift, .rightControl, .rightOption, .rightCommand]
                : [.leftShift, .leftControl, .leftOption, .leftCommand]
            XCTAssertEqual(Set(outputs.map(\.rawValue)).count, 15)
            XCTAssertTrue(outputs.allSatisfy { !$0.isEmpty && $0.isSubset(of: allowed) })
        }
    }

    func testSavingAndRestoringOneChordKeepsOtherPreferences() throws {
        let suite = "HyperHelperTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["tab"], forKey: "disabledRules")
        let inputs = ["rightCommand": "test.input.source"]
        defaults.set(inputs, forKey: "commandInputSourceIDs")
        let prefs = RulePreferences(defaults: defaults)
        prefs.configuration[.caps] = .controlCommand
        prefs.configuration[.tab] = .option
        prefs.paused = true
        let reopened = RulePreferences(defaults: defaults)
        XCTAssertEqual(reopened.configuration[.tab], .option)
        XCTAssertEqual(reopened.configuration[.caps], .controlCommand)
        XCTAssertEqual(reopened.configuration[.rightControl], ChordTrigger.rightControl.defaultChord)
        XCTAssertFalse(reopened.rules.contains(.tab))
        XCTAssertTrue(reopened.paused)
        reopened.configuration[.tab] = ChordTrigger.tab.defaultChord
        XCTAssertEqual(defaults.dictionary(forKey: "chordOutputs") as? [String: [String]],
                       ["caps": ["Control", "Command"]])
        XCTAssertEqual(defaults.dictionary(forKey: "commandInputSourceIDs") as? [String: String], inputs)
    }

    func testInvalidOrFutureChordFallsBackForJustThatTrigger() {
        let config = RuleConfiguration(stored: ["caps": [], "tab": ["Option"],
                                                "rightControl": ["Command", "Unknown"], "later": true])
        XCTAssertEqual(config[.caps], ChordTrigger.caps.defaultChord)
        XCTAssertEqual(config[.tab], .option)
        XCTAssertEqual(config[.rightControl], ChordTrigger.rightControl.defaultChord)
    }

    func testEngineUsesConfiguredSidesAndReleasesBeforePartnerUp() {
        let engine = KeyEngine()
        var config = RuleConfiguration()
        config[.caps] = .controlCommand
        config[.tab] = .option
        config[.rightControl] = .shift
        engine.configuration = config
        let cases: [(UInt16, KeyModifiers, KeyModifiers)] = [
            (KeyEngine.capsProxy, [], [.rightControl, .rightCommand]), (48, [], .leftOption),
            (62, .rightControl, .leftShift)
        ]
        for (source, physical, output) in cases {
            XCTAssertEqual(engine.handle(.key(source, down: true, repeating: false), physical: physical, at: 0), [])
            XCTAssertEqual(engine.handle(.key(38, down: true, repeating: false), physical: physical, at: 0.05).last,
                           .forward(output))
            let release = engine.handle(.key(source, down: false, repeating: false), physical: [], at: 0.1)
            XCTAssertEqual(release.count, output.rawValue.nonzeroBitCount)
            XCTAssertEqual(engine.handle(.key(38, down: false, repeating: false), physical: [], at: 0.15), [.forward([])])
        }
    }

    func testTrialVerifiesCurrentCapsOutput() {
        var trial = CapsChordTrial()
        trial.waiting = true
        let input = KeyInput.key(38, down: true, repeating: false)
        XCTAssertEqual(trial.handle(input, capsChord: true, outputs: [.forward(.rightOption)],
                                    expectedModifiers: .rightControl), .pass)
        XCTAssertTrue(trial.waiting)
        XCTAssertEqual(trial.handle(input, capsChord: true, outputs: [.forward(.rightControl)],
                                    expectedModifiers: .rightControl), .recognized)
    }

    func testEditingDuringRecognizedTrialReleasesOldModifiersAndFinishesConsumedJ() {
        let engine = KeyEngine()
        var trial = CapsChordTrial()
        trial.waiting = true
        func sendJ(down: Bool, repeating: Bool, at time: TimeInterval) -> CapsChordTrial.Result {
            let input = KeyInput.key(38, down: down, repeating: repeating)
            let outputs = engine.handle(input, physical: [], at: time)
            return trial.handle(input, capsChord: engine.isCapsChord, outputs: outputs,
                                expectedModifiers: engine.configuration[.caps].keyModifiers(for: .caps))
        }
        engine.configuration[.caps] = .option
        _ = engine.handle(.key(KeyEngine.capsProxy, down: true, repeating: false), physical: [], at: 0)
        XCTAssertEqual(sendJ(down: true, repeating: false, at: 0.02), .recognized)
        XCTAssertEqual(engine.reset(), [.modifier(61, modifiers: [])])
        engine.configuration[.caps] = .control
        XCTAssertEqual(sendJ(down: true, repeating: true, at: 0.11), .consume)
        XCTAssertEqual(sendJ(down: false, repeating: false, at: 0.12), .consume)
        XCTAssertEqual(engine.handle(.key(KeyEngine.capsProxy, down: false, repeating: false),
                                     physical: [], at: 0.13), [])
        XCTAssertEqual(sendJ(down: true, repeating: false, at: 0.14), .pass)
    }
}
