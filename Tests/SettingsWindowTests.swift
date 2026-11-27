import AppKit
import XCTest
@testable import HyperHelper

final class SettingsWindowTests: XCTestCase {
    func testRuleAndMenuBarChoicesSurvivePauseAndRelaunch() throws {
        let suite = "HyperHelperTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = RulePreferences(defaults: defaults)
        XCTAssertEqual(prefs.rules, Set(KeyRule.allCases))
        XCTAssertFalse(prefs.paused)
        XCTAssertTrue(prefs.showMenuBarIcon)
        prefs.rules.remove(.rightControl)
        prefs.paused = true
        prefs.showMenuBarIcon = false
        let reopened = RulePreferences(defaults: defaults)
        XCTAssertTrue(reopened.paused)
        XCTAssertFalse(reopened.showMenuBarIcon)
        XCTAssertEqual(reopened.rules, Set(KeyRule.allCases).subtracting([.rightControl]))
        reopened.showMenuBarIcon = true
        reopened.paused = false
        let restored = RulePreferences(defaults: defaults)
        XCTAssertEqual(restored.rules, reopened.rules)
        XCTAssertTrue(restored.showMenuBarIcon)
    }

    @MainActor
    func testSwitchesAndPermissionActionsReflectTheModel() throws {
        let settings = SettingsWindow()
        let content = try XCTUnwrap(settings.window?.contentView)
        let rules = Set(KeyRule.allCases).subtracting([.rightControl])
        settings.render(rules: rules, paused: true, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        XCTAssertFalse(try XCTUnwrap(settings.window).isVisible)

        let switches = descendants(of: content).compactMap { $0 as? NSSwitch }
        XCTAssertEqual(switches.count, 9)
        content.layoutSubtreeIfNeeded()
        for control in switches {
            XCTAssertTrue(content.bounds.contains(control.convert(control.bounds, to: content)))
        }
        let rightControl = try XCTUnwrap(switches.first { $0.accessibilityLabel()?.hasPrefix("右 Control") == true })
        let login = try XCTUnwrap(switches.first { $0.accessibilityLabel() == "登录时自动启动" })
        let menuBarIcon = try XCTUnwrap(switches.first { $0.accessibilityLabel() == "显示菜单栏图标" })
        XCTAssertEqual(rightControl.state, .off)
        XCTAssertEqual(login.state, .off)
        XCTAssertEqual(menuBarIcon.state, .on)
        XCTAssertEqual(switches.filter { $0.state == .on }.count, 7)

        var requestedVisibility: Bool?
        settings.onMenuBarIconChange = { requestedVisibility = $0 }
        menuBarIcon.state = .off
        XCTAssertTrue(menuBarIcon.sendAction(menuBarIcon.action, to: menuBarIcon.target))
        XCTAssertEqual(requestedVisibility, false)

        var selectedRule: KeyRule?
        settings.onRuleChange = { rule, enabled in
            selectedRule = rule
            XCTAssertTrue(enabled)
        }
        rightControl.state = .on
        XCTAssertTrue(rightControl.sendAction(rightControl.action, to: rightControl.target))
        XCTAssertEqual(selectedRule, .rightControl)

        settings.render(rules: rules, paused: false, issue: "需要辅助功能权限", needsAccess: true,
                        login: .requiresApproval, loginError: nil, showMenuBarIcon: false)
        let buttons = descendants(of: content).compactMap { $0 as? NSButton }.filter { !$0.isHiddenOrHasHiddenAncestor }
        XCTAssertTrue(buttons.contains { $0.title == "前往辅助功能设置…" })
        XCTAssertTrue(buttons.contains { $0.title == "在系统设置中允许登录时启动…" })
        XCTAssertEqual(login.state, .on)
        XCTAssertEqual(rightControl.state, .off)
        XCTAssertEqual(menuBarIcon.state, .off)
    }

    @MainActor
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
