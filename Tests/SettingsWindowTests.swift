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

    func testLegacyPunctuationSelectionsFollowCapsAcrossRelaunch() throws {
        let suite = "HyperHelperTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["caps", "tab", "rightControl", "leftCommand", "rightCommand", "period"], forKey: "disabledRules")
        let prefs = RulePreferences(defaults: defaults)
        XCTAssertEqual(prefs.rules, [.comma])
        XCTAssertTrue(prefs.rules.effectiveRules.isEmpty)
        prefs.rules.insert(.caps)
        XCTAssertEqual(prefs.rules.effectiveRules, [.caps, .comma])
        prefs.rules.remove(.caps)
        let reopened = RulePreferences(defaults: defaults)
        XCTAssertEqual(reopened.rules, [.comma])
        XCTAssertTrue(reopened.rules.effectiveRules.isEmpty)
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
    func testPunctuationKeepsItsSelectionAndCommandMenusUseStableIDs() throws {
        let settings = SettingsWindow()
        let views = descendants(of: try XCTUnwrap(settings.window?.contentView))
        let switches = views.compactMap { $0 as? NSSwitch }
        let comma = try XCTUnwrap(switches.first { $0.accessibilityLabel() == "Caps + 逗号 → F13" })
        let period = try XCTUnwrap(switches.first { $0.accessibilityLabel() == "屏蔽 Caps + 句号" })
        let options = ["a", "b"].map { InputSourceOption(id: $0, name: "同名键盘", languages: ["en"]) }
        settings.renderInputSources(options, leftID: "missing", rightID: "b")
        settings.render(rules: [.comma, .leftCommand, .rightCommand], paused: false, issue: nil,
                        needsAccess: false, login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        XCTAssertFalse(comma.isEnabled)
        XCTAssertFalse(period.isEnabled)
        XCTAssertEqual(comma.state, .on)
        XCTAssertEqual(period.state, .off)
        let menus = views.compactMap { $0 as? NSPopUpButton }
        let left = try XCTUnwrap(menus.first { $0.accessibilityLabel() == "左 Command 输入源" })
        let right = try XCTUnwrap(menus.first { $0.accessibilityLabel() == "右 Command 输入源" })
        XCTAssertEqual(left.titleOfSelectedItem, "已选输入源不可用")
        XCTAssertEqual(right.selectedItem?.representedObject as? String, "b")
        XCTAssertEqual(right.numberOfItems, 2)
        var choice: String?
        settings.onInputSourceChange = { rule, id in
            XCTAssertEqual(rule, .leftCommand)
            choice = id
        }
        left.selectItem(at: 1)
        XCTAssertTrue(left.sendAction(left.action, to: left.target))
        XCTAssertEqual(choice, "a")
        settings.renderInputSources(options, leftID: nil, rightID: "a")
        XCTAssertEqual(left.titleOfSelectedItem, "选择输入源…")
        settings.render(rules: [.caps, .comma], paused: false, issue: nil,
                        needsAccess: false, login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        XCTAssertTrue(comma.isEnabled)
        XCTAssertEqual(comma.state, .on)
        XCTAssertFalse(left.isEnabled)
    }

    @MainActor
    func testAccessTrialCancellationAndPauseRecovery() throws {
        let settings = SettingsWindow()
        let window = try XCTUnwrap(settings.window)
        let views = descendants(of: try XCTUnwrap(window.contentView))
        let buttons = views.compactMap { $0 as? NSButton }
        let trial = try XCTUnwrap(buttons.first { $0.title == "试键" })
        let retry = try XCTUnwrap(buttons.first { $0.title == "重试恢复 Caps Lock" })
        let labels = views.compactMap { $0 as? NSTextField }
        func visibleText(_ text: String) -> Bool {
            labels.contains { !$0.isHiddenOrHasHiddenAncestor && $0.stringValue.contains(text) }
        }
        var trials: [Bool] = []
        settings.onTryKeysChange = { trials.append($0) }
        settings.render(rules: [.caps], paused: false, issue: "需要辅助功能权限", needsAccess: true,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        XCTAssertTrue(visibleText("转换本机组合键"))
        XCTAssertTrue(trial.isHidden)
        settings.render(rules: [.caps], paused: false, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true, canTryKeys: true)
        XCTAssertTrue(visibleText("权限已生效"))
        XCTAssertFalse(trial.isHidden)
        XCTAssertTrue(trial.sendAction(trial.action, to: trial.target))
        XCTAssertTrue(visibleText("半秒内按下 J"))
        settings.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: window))
        settings.didRecognizeTestChord()
        XCTAssertFalse(visibleText("已识别"))
        XCTAssertEqual(trials, [true, false])
        XCTAssertTrue(trial.sendAction(trial.action, to: trial.target))
        settings.didRecognizeTestChord()
        XCTAssertTrue(visibleText("已识别 ⇧⌃⌥⌘ + J"))
        XCTAssertEqual(trials, [true, false, true, false])
        XCTAssertTrue(trial.sendAction(trial.action, to: trial.target))
        let error = "无法恢复「外接键盘」的 Caps 映射"
        settings.render(rules: [.caps], paused: true, issue: error, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true, canRetry: true)
        XCTAssertTrue(visibleText(error))
        XCTAssertFalse(visibleText("全部规则已暂停"))
        XCTAssertTrue(trial.isHidden)
        XCTAssertEqual(trials.last, false)
        XCTAssertFalse(retry.isHidden)
        var retried = false
        settings.onRetry = { retried = true }
        XCTAssertTrue(retry.sendAction(retry.action, to: retry.target))
        XCTAssertTrue(retried)
        settings.render(rules: [.caps], paused: true, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        XCTAssertTrue(retry.isHidden)
        XCTAssertTrue(visibleText("全部规则已暂停"))
    }

    @MainActor
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
