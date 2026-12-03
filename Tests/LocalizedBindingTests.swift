import AppKit
import XCTest
@testable import HyperHelper

final class LocalizedBindingTests: XCTestCase {
    @MainActor
    func testExistingRuleRelocalizesInPlaceAndKeepsItsStoredIdentifiers() throws {
        let suite = "HyperHelperTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let previous = L10n.language
        let previousLocale = L10n.resolvedLanguage.rawValue
        defer {
            L10n.select(previous, in: defaults, preferences: [previousLocale])
            defaults.removePersistentDomain(forName: suite)
        }

        L10n.select(.simplifiedChinese, in: defaults)
        let preferences = RulePreferences(defaults: defaults)
        preferences.capsBindings = [CapsBinding(source: 43, action: .forwardDelete)]
        let view = CapsBindingsView()
        view.render(bindings: preferences.capsBindings, capsEnabled: true)
        view.onChange = { preferences.capsBindings = $0 }
        let row = try XCTUnwrap(view.arrangedSubviews.first as? NSStackView)
        let edit = try XCTUnwrap(row.arrangedSubviews.compactMap { $0 as? NSButton }.first)
        let toggle = try XCTUnwrap(row.arrangedSubviews.compactMap { $0 as? NSSwitch }.first)
        let output = try XCTUnwrap(row.arrangedSubviews.compactMap { $0 as? NSTextField }
            .first { $0.stringValue == "向前删除" })
        XCTAssertEqual(edit.title, "编辑…")
        XCTAssertEqual(toggle.accessibilityLabel(), "启用 Caps Lock 加逗号，向前删除")

        L10n.select(.english, in: defaults)
        view.relocalize()
        XCTAssertTrue(view.arrangedSubviews.first === row)
        XCTAssertEqual(output.stringValue, "Delete Forward")
        XCTAssertEqual(edit.title, "Edit…")
        XCTAssertEqual(edit.accessibilityLabel(), "Edit Caps Lock plus Comma")
        XCTAssertEqual(toggle.accessibilityLabel(), "Enable Caps Lock plus Comma for Delete Forward")
        XCTAssertEqual(toggle.state, .on)
        toggle.state = .off
        XCTAssertTrue(toggle.sendAction(toggle.action, to: toggle.target))
        let stored = try XCTUnwrap((defaults.array(forKey: "capsBindings") as? [[String: Any]])?.first)
        XCTAssertEqual(stored["source"] as? Int, 43)
        XCTAssertEqual(stored["action"] as? String, "forwardDelete")
        XCTAssertEqual(RulePreferences(defaults: defaults).capsBindings,
                       [CapsBinding(source: 43, action: .forwardDelete, enabled: false)])
    }
}
