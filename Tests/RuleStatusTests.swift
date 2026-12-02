import AppKit
import XCTest
@testable import HyperHelper

final class RuleStatusTests: XCTestCase {
    @MainActor
    func testPausedRulesCanResumeInsideSettingsWithEitherMenuBarChoice() throws {
        let settings = SettingsWindow()
        let content = try XCTUnwrap(settings.window?.contentView)
        var requests = 0
        settings.onTogglePause = { requests += 1 }

        for showMenuBarIcon in [true, false] {
            settings.render(rules: [.tab], paused: true, issue: nil, needsAccess: false,
                            login: .notRegistered, loginError: nil, showMenuBarIcon: showMenuBarIcon)
            let buttons = visibleViews(in: content).compactMap { $0 as? NSButton }
            let resume = buttons.filter { $0.title == "恢复全部规则" }
            XCTAssertEqual(resume.count, 1)
            let action = try XCTUnwrap(resume.first)
            XCTAssertTrue(action.sendAction(action.action, to: action.target))
        }
        XCTAssertEqual(requests, 2)
    }

    @MainActor
    func testEmptyRulesOfferAnActionUntilAnEffectiveRuleIsEnabled() throws {
        let settings = SettingsWindow()
        let content = try XCTUnwrap(settings.window?.contentView)
        for rules: Set<KeyRule> in [[], [.comma, .period], [.tab]] {
            settings.render(rules: rules, paused: false, issue: nil, needsAccess: false,
                            login: .notRegistered, loginError: nil, showMenuBarIcon: true)
            let labels = visibleViews(in: content).compactMap { $0 as? NSTextField }
            XCTAssertEqual(labels.contains { $0.stringValue.contains("开启下方任一按键规则") }, !rules.contains(.tab))
        }
    }

    @MainActor
    private func visibleViews(in view: NSView) -> [NSView] {
        view.subviews.filter { !$0.isHidden }.flatMap { [$0] + visibleViews(in: $0) }
    }
}
