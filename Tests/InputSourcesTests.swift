import XCTest
@testable import HyperHelper

final class InputSourcesTests: XCTestCase {
    func testCommandBindingsSurviveSourceChangesAndRelaunch() throws {
        let suite = "HyperHelperTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let abc = InputSourceOption(id: "com.apple.keylayout.ABC", name: "ABC", languages: ["en"])
        let english = InputSourceOption(id: "uk", name: "British", languages: ["en-GB"])
        let pinyin = InputSourceOption(id: "pinyin", name: "拼音", languages: ["zh-Hans"])
        let kana = InputSourceOption(id: "kana", name: "かな", languages: ["ja"])
        var available = [english, abc, pinyin, kana]
        var selected = kana.id
        var enumerations = 0
        let load: () -> [InputSources.Entry] = {
            enumerations += 1
            return available.map { option in (option, { selected = option.id; return true }) }
        }
        let sources = InputSources(defaults: defaults, load: load)
        XCTAssertEqual(sources.targetID(for: .leftCommand), abc.id)
        XCTAssertEqual(sources.targetID(for: .rightCommand), pinyin.id)

        sources.bind(english.id, to: .leftCommand)
        for _ in 0..<2 {
            XCTAssertTrue(sources.select(for: .leftCommand))
            XCTAssertEqual(selected, english.id)
        }
        XCTAssertTrue(sources.select(for: .rightCommand))
        XCTAssertEqual(selected, pinyin.id)
        XCTAssertEqual(enumerations, 1)

        available.removeAll { $0.id == english.id }
        let reopened = InputSources(defaults: defaults, load: load)
        XCTAssertEqual(reopened.targetID(for: .leftCommand), english.id)
        XCTAssertFalse(reopened.select(for: .leftCommand))
        XCTAssertEqual(selected, pinyin.id)
        available.append(english)
        reopened.refresh()
        XCTAssertTrue(reopened.select(for: .leftCommand))
        XCTAssertEqual(selected, english.id)
    }

    func testAmbiguousOrMissingLanguageRequiresAChoice() throws {
        let suite = "HyperHelperTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sources = InputSources(defaults: defaults) {
            ["A", "B"].map { (InputSourceOption(id: $0, name: $0, languages: ["zh-Hant"]), { true }) }
        }
        XCTAssertNil(sources.targetID(for: .leftCommand))
        XCTAssertNil(sources.targetID(for: .rightCommand))
        XCTAssertFalse(sources.select(for: .rightCommand))
        sources.bind("B", to: .rightCommand)
        XCTAssertEqual(sources.targetID(for: .rightCommand), "B")
    }
}
