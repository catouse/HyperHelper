import AppKit
import XCTest
@testable import HyperHelper

final class RuleStatusTests: XCTestCase {
    @MainActor
    func testRecoveryActionsAreAvailableOnceFromEveryPage() throws {
        let settings = SettingsWindow()
        let window = try XCTUnwrap(settings.window)
        var requests: [String] = []
        settings.onRetry = { requests.append("retry") }
        settings.onTogglePause = { requests.append("resume") }

        for page: SettingsPage in [.chords, .input, .general] {
            settings.selectPage(page)
            func checkAction(_ title: String, _ callback: String, paused: Bool = false,
                             needsAccess: Bool = false, issue: String? = nil,
                             recovery: CapsRecoveryAction? = nil, showMenuBarIcon: Bool = false) throws {
                settings.render(rules: [.caps], paused: paused, issue: issue, needsAccess: needsAccess,
                                login: .notRegistered, loginError: nil, showMenuBarIcon: showMenuBarIcon, recovery: recovery)
                let content = try XCTUnwrap(window.contentView)
                let titles = ["恢复全部规则", "修复 Caps 映射", "重试恢复 Caps Lock"]
                let actions = visibleViews(in: content).compactMap { $0 as? NSButton }.filter { titles.contains($0.title) }
                XCTAssertEqual(actions.map(\.title), [title])
                let button = try XCTUnwrap(actions.first)
                XCTAssertNil(button.enclosingScrollView)
                let count = requests.count
                XCTAssertTrue(button.sendAction(button.action, to: button.target))
                XCTAssertEqual(requests.count, count + 1)
                XCTAssertEqual(requests.last, callback)
            }

            try checkAction("恢复全部规则", "resume", paused: true)
            try checkAction("恢复全部规则", "resume", paused: true, showMenuBarIcon: true)
            try checkAction("修复 Caps 映射", "retry", issue: "映射失败", recovery: .repair)
            try checkAction("重试恢复 Caps Lock", "retry", paused: true, issue: "恢复失败", recovery: .restore)
            try checkAction("重试恢复 Caps Lock", "retry", needsAccess: true, issue: "恢复失败", recovery: .restore)
        }
    }

    @MainActor
    func testPermissionStatusAndActionAreConfinedToGeneralAndIndependentOfRules() throws {
        let settings = SettingsWindow()
        let content = try XCTUnwrap(settings.window?.contentView)
        var requests = 0
        settings.onAccess = { requests += 1 }
        for rules: Set<KeyRule> in [[.caps], []] {
            for paused in [false, true] {
                for needsAccess in [true, false] {
                    settings.render(rules: rules, paused: paused, issue: nil, needsAccess: needsAccess,
                                    login: .notRegistered, loginError: nil, showMenuBarIcon: true)
                    for page in SettingsPage.allCases {
                        settings.selectPage(page)
                        let views = visibleViews(in: content)
                        let labels = views.compactMap { ($0 as? NSTextField)?.stringValue }
                        XCTAssertEqual(labels.contains("辅助功能权限"), page == .general)
                        XCTAssertEqual(labels.contains("未授权"), page == .general && needsAccess)
                        XCTAssertEqual(labels.contains("已授权"), page == .general && !needsAccess)
                        let actions = views.compactMap { $0 as? NSButton }.filter { $0.title == "前往辅助功能设置…" }
                        XCTAssertEqual(actions.count, page == .general && needsAccess ? 1 : 0)
                        if let action = actions.first {
                            XCTAssertNotNil(action.enclosingScrollView)
                            let before = requests
                            XCTAssertTrue(action.sendAction(action.action, to: action.target))
                            XCTAssertEqual(requests, before + 1)
                        }
                    }
                }
            }
        }
    }

    @MainActor
    func testShortGeneralPaneFitsBelowTheVisibleRecoveryButton() throws {
        let settings = SettingsWindow()
        let content = try XCTUnwrap(settings.window?.contentView)
        settings.selectPage(.general)
        settings.render(rules: [.caps], paused: true, issue: "无法恢复 Caps 映射", needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true, recovery: .restore)
        let scroll = try XCTUnwrap(visibleViews(in: content).compactMap { $0 as? NSScrollView }.first)
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertLessThanOrEqual(document.frame.height, scroll.contentSize.height + 1)
    }

    @MainActor
    func testEmptyRulesLinkFromGeneralToAnEditableRule() throws {
        let settings = SettingsWindow()
        let window = try XCTUnwrap(settings.window)
        settings.selectPage(.general)
        settings.render(rules: [], paused: false, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        let choose = try XCTUnwrap(visibleViews(in: try XCTUnwrap(window.contentView)).compactMap { $0 as? NSButton }
            .first { $0.title == "选择组合键" })
        let statusRow = try XCTUnwrap(choose.superview)
        XCTAssertTrue(choose.sendAction(choose.action, to: choose.target))
        let caps = try XCTUnwrap(visibleViews(in: try XCTUnwrap(window.contentView)).compactMap { $0 as? NSSwitch }
            .first { $0.identifier?.rawValue == "caps" })
        XCTAssertEqual(caps.state, .off)
        XCTAssertTrue(caps.isEnabled)
        XCTAssertTrue(window.firstResponder === caps)

        settings.render(rules: [.caps], paused: false, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        XCTAssertTrue(statusRow.isHiddenOrHasHiddenAncestor)
    }

    @MainActor
    func testTrialEndsOnPageChangeOrCloseAndIgnoresLateRecognition() throws {
        let settings = SettingsWindow()
        let window = try XCTUnwrap(settings.window)
        var trials: [Bool] = []
        settings.onTryKeysChange = { trials.append($0) }
        settings.render(rules: [.caps], paused: false, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true, canTryKeys: true)
        let trial = try XCTUnwrap(visibleViews(in: try XCTUnwrap(window.contentView)).compactMap { $0 as? NSButton }
            .first { $0.title == "试键" })
        XCTAssertTrue(trial.sendAction(trial.action, to: trial.target))
        settings.selectPage(.input)
        XCTAssertEqual(trials, [true, false])
        settings.didRecognizeTestChord()
        settings.selectPage(.chords)
        let content = try XCTUnwrap(window.contentView)
        XCTAssertFalse(visibleViews(in: content).compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("已识别") })
        XCTAssertEqual(trial.title, "试键")

        XCTAssertTrue(trial.sendAction(trial.action, to: trial.target))
        settings.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
        settings.didRecognizeTestChord()
        XCTAssertEqual(trials, [true, false, true, false])
        XCTAssertFalse(visibleViews(in: content).compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("已识别") })
    }

    @MainActor
    func testBackgroundRefreshKeepsFocusedInputMenuAndSelectedPage() throws {
        let settings = SettingsWindow()
        let window = try XCTUnwrap(settings.window)
        let source = InputSourceOption(id: "en", name: "ABC", languages: ["en"])
        settings.renderInputSources([source], leftID: source.id, rightID: source.id)
        settings.render(rules: [.leftCommand], paused: false, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        settings.selectPage(.input)
        let menu = try XCTUnwrap(visibleViews(in: try XCTUnwrap(window.contentView)).compactMap { $0 as? NSPopUpButton }
            .first { $0.accessibilityLabel() == "左 Command 输入源" })
        XCTAssertTrue(window.makeFirstResponder(menu))
        let selected = try XCTUnwrap(window.toolbar?.selectedItemIdentifier)
        settings.renderInputSources([source], leftID: source.id, rightID: nil)
        settings.render(rules: [.leftCommand], paused: false, issue: nil, needsAccess: false,
                        login: .requiresApproval, loginError: "正在等待许可", showMenuBarIcon: true)
        XCTAssertEqual(window.toolbar?.selectedItemIdentifier, selected)
        XCTAssertTrue(window.firstResponder === menu)
    }

    @MainActor
    private func visibleViews(in view: NSView) -> [NSView] {
        view.subviews.filter { !$0.isHidden }.flatMap { [$0] + visibleViews(in: $0) }
    }
}
