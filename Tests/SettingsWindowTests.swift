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
        XCTAssertTrue(prefs.rules.isEmpty)
        let migrated = [CapsBinding(source: 43, action: .f13), CapsBinding(source: 47, action: .block, enabled: false)]
        XCTAssertEqual(prefs.capsBindings, migrated)
        prefs.rules.insert(.caps)
        let reopened = RulePreferences(defaults: defaults)
        XCTAssertEqual(reopened.capsBindings, migrated)
        reopened.capsBindings = [CapsBinding(source: 4, action: .left)]
        XCTAssertEqual(RulePreferences(defaults: defaults).capsBindings, [CapsBinding(source: 4, action: .left)])
        reopened.capsBindings = []
        XCTAssertEqual(RulePreferences(defaults: defaults).capsBindings, [])
    }

    @MainActor
    func testSwitchesAndPermissionActionsReflectTheModel() throws {
        let settings = SettingsWindow()
        let content = try XCTUnwrap(settings.window?.contentView)
        let rules = Set(KeyRule.allCases).subtracting([.rightControl])
        settings.render(rules: rules, paused: true, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        XCTAssertFalse(try XCTUnwrap(settings.window).isVisible)

        content.layoutSubtreeIfNeeded()
        let labels = descendants(of: content).compactMap { $0 as? NSTextField }
        let headerPositions = try ["Hyper 组合键", "切换输入法", "通用"].map { title in
            let header = try XCTUnwrap(labels.first { $0.stringValue == title && !$0.isHiddenOrHasHiddenAncestor })
            return header.convert(header.bounds, to: nil).midY
        }
        XCTAssertGreaterThan(headerPositions[0], headerPositions[1])
        XCTAssertGreaterThan(headerPositions[1], headerPositions[2])

        let rightControl = try ruleSwitch(.rightControl, in: content)
        let switches = descendants(of: content).compactMap { $0 as? NSSwitch }
        let login = try XCTUnwrap(switches.first { $0.accessibilityLabel() == "登录时自动启动" })
        let menuBarIcon = try XCTUnwrap(switches.first { $0.accessibilityLabel() == "显示菜单栏图标" })
        XCTAssertEqual(rightControl.state, .off)
        XCTAssertEqual(login.state, .off)
        XCTAssertEqual(menuBarIcon.state, .on)
        XCTAssertFalse(visibleText("再次打开 HyperHelper", in: content))

        var requestedVisibility: Bool?
        settings.onMenuBarIconChange = { requestedVisibility = $0 }
        menuBarIcon.state = .off
        XCTAssertTrue(menuBarIcon.sendAction(menuBarIcon.action, to: menuBarIcon.target))
        XCTAssertEqual(requestedVisibility, false)

        settings.render(rules: rules, paused: false, issue: "需要辅助功能权限", needsAccess: true,
                        login: .requiresApproval, loginError: nil, showMenuBarIcon: false)
        let buttons = descendants(of: content).compactMap { $0 as? NSButton }.filter { !$0.isHiddenOrHasHiddenAncestor }
        XCTAssertTrue(buttons.contains { $0.title == "前往辅助功能设置…" })
        XCTAssertTrue(buttons.contains { $0.title == "在系统设置中允许登录时启动…" })
        XCTAssertTrue(buttons.contains { $0.title == "暂停全部规则" })
        XCTAssertTrue(buttons.contains { $0.title == "退出 HyperHelper" })
        XCTAssertTrue(visibleText("再次打开 HyperHelper", in: content))
        XCTAssertEqual(login.state, .on)
        XCTAssertEqual(rightControl.state, .off)
        XCTAssertEqual(menuBarIcon.state, .off)
    }

    @MainActor
    func testCapsDisclosureAndRuleActions() throws {
        let settings = SettingsWindow()
        let content = try XCTUnwrap(settings.window?.contentView)
        let rules = Set(KeyRule.allCases)

        func visibleRuleControls() -> [NSSwitch] {
            descendants(of: content).compactMap { $0 as? NSSwitch }
                .filter { !$0.isHiddenOrHasHiddenAncestor && ($0.identifier?.rawValue != nil) }
        }
        let caps = try ruleSwitch(.caps, in: content)
        let tab = try ruleSwitch(.tab, in: content)
        func capsToTabDistance() -> CGFloat {
            content.layoutSubtreeIfNeeded()
            return abs(caps.convert(caps.bounds, to: content).midY - tab.convert(tab.bounds, to: content).midY)
        }
        let disclosure = try capsDisclosure(in: content)
        for canTryKeys in [true, false] {
            settings.render(rules: rules, paused: false, issue: nil, needsAccess: false,
                            login: .notRegistered, loginError: nil, showMenuBarIcon: true, canTryKeys: canTryKeys)
            content.layoutSubtreeIfNeeded()
            let menus = descendants(of: content).compactMap { $0 as? NSPopUpButton }
            let outputX = try ChordTrigger.allCases.map { trigger in
                let popup = try XCTUnwrap(menus.first { $0.identifier?.rawValue == trigger.rawValue + "Chord" })
                XCTAssertEqual(popup.selectedTag(), trigger.defaultChord.rawValue)
                XCTAssertEqual((popup.cell as? NSPopUpButtonCell)?.menuItem?.title, trigger.defaultChord.symbols)
                return popup.convert(popup.bounds, to: content).minX
            }
            XCTAssertEqual(outputX[0], outputX[1], accuracy: 1)
            XCTAssertEqual(outputX[0], outputX[2], accuracy: 1)
            XCTAssertEqual(disclosure.convert(disclosure.bounds, to: content).midY,
                           caps.convert(caps.bounds, to: content).midY, accuracy: 2)
        }
        XCTAssertEqual(visibleRuleControls().count, 5)
        XCTAssertFalse(disclosure.isAccessibilityExpanded())
        XCTAssertFalse(visibleText("切换大写锁定", in: content))
        let collapsedDistance = capsToTabDistance()
        disclosure.performClick(nil)
        XCTAssertEqual(visibleRuleControls().count, 7)
        XCTAssertTrue(disclosure.isAccessibilityExpanded())
        XCTAssertTrue(visibleText("切换大写锁定", in: content))
        XCTAssertGreaterThan(capsToTabDistance(), collapsedDistance + caps.bounds.height)

        var requestedRule: KeyRule?
        var requestedState: Bool?
        settings.onRuleChange = { rule, enabled in
            requestedRule = rule
            requestedState = enabled
        }
        for rule in KeyRule.allCases {
            let control = try ruleSwitch(rule, in: content)
            XCTAssertFalse(try XCTUnwrap(control.accessibilityLabel()).isEmpty)
            XCTAssertEqual(control.state, rules.contains(rule) ? .on : .off)
            control.state = rules.contains(rule) ? .off : .on
            XCTAssertTrue(control.sendAction(control.action, to: control.target))
            XCTAssertEqual(requestedRule, rule)
            XCTAssertEqual(requestedState, !rules.contains(rule))
        }

        let comma = try XCTUnwrap(descendants(of: content).compactMap { $0 as? NSSwitch }
            .first { $0.identifier?.rawValue == "capsBinding43" })
        let period = try XCTUnwrap(descendants(of: content).compactMap { $0 as? NSSwitch }
            .first { $0.identifier?.rawValue == "capsBinding47" })
        for capsEnabled in [false, true] {
            settings.render(rules: capsEnabled ? rules : rules.subtracting([.caps]),
                            paused: false, issue: nil, needsAccess: false,
                            login: .notRegistered, loginError: nil, showMenuBarIcon: true,
                            capsBindings: CapsBinding.presets(disabledRules: ["period"]))
            XCTAssertEqual(comma.isEnabled, capsEnabled)
            XCTAssertEqual(period.isEnabled, capsEnabled)
            XCTAssertEqual(comma.state, .on)
            XCTAssertEqual(period.state, .off)
        }
        disclosure.performClick(nil)
        XCTAssertEqual(visibleRuleControls().count, 5)
        XCTAssertEqual(capsToTabDistance(), collapsedDistance, accuracy: 1)
    }

    @MainActor
    func testEditingChordUpdatesSummaryAndTrialResult() throws {
        let settings = SettingsWindow()
        let content = try XCTUnwrap(settings.window?.contentView)
        var configuration = RuleConfiguration()
        var bindings = CapsBinding.presets()
        func render() {
            settings.render(rules: [.caps], paused: false, issue: nil, needsAccess: false,
                            login: .notRegistered, loginError: nil, showMenuBarIcon: true, canTryKeys: true,
                            configuration: configuration, capsBindings: bindings)
        }
        settings.onChordChange = { trigger, chord in
            configuration[trigger] = chord
            render()
        }
        render()
        let menus = descendants(of: content).compactMap { $0 as? NSPopUpButton }
        let caps = try XCTUnwrap(menus.first { $0.identifier?.rawValue == "capsChord" })
        XCTAssertEqual(caps.itemArray.filter { !$0.isSeparatorItem }.count, 15)
        XCTAssertFalse(try XCTUnwrap(menus.first { $0.identifier?.rawValue == "tabChord" }).isEnabled)
        XCTAssertTrue(caps.selectItem(withTag: ModifierChord.controlOption.rawValue))
        XCTAssertTrue(caps.sendAction(caps.action, to: caps.target))
        XCTAssertEqual(configuration[.caps], .controlOption)
        XCTAssertEqual((caps.cell as? NSPopUpButtonCell)?.menuItem?.title, "⌃⌥")
        XCTAssertEqual(caps.toolTip, "Control + Option")
        let trial = try button("试键", in: content)
        XCTAssertTrue(trial.sendAction(trial.action, to: trial.target))
        settings.didRecognizeTestChord()
        XCTAssertTrue(visibleText("已识别 ⌃⌥ + J", in: content))
        configuration[.caps] = .command
        render()
        XCTAssertFalse(visibleText("已识别", in: content))
        bindings.append(CapsBinding(source: 38, action: .down))
        render()
        XCTAssertTrue(trial.sendAction(trial.action, to: trial.target))
        XCTAssertTrue(visibleText("半秒内按下 空格", in: content))
        settings.didRecognizeTestChord()
        XCTAssertTrue(visibleText("已识别 ⌘ + 空格", in: content))
    }

    @MainActor
    func testCommandMenusKeepIndependentBindingsAndExplainUnavailableSources() throws {
        let settings = SettingsWindow()
        let content = try XCTUnwrap(settings.window?.contentView)
        let options = ["a", "b"].map { InputSourceOption(id: $0, name: "同名键盘", languages: ["en"]) }
        settings.renderInputSources(options, leftID: "missing", rightID: "b")
        settings.render(rules: [.leftCommand, .rightCommand], paused: false, issue: nil,
                        needsAccess: false, login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        let menus = descendants(of: content).compactMap { $0 as? NSPopUpButton }
        let left = try XCTUnwrap(menus.first { $0.accessibilityLabel() == "左 Command 输入源" })
        let right = try XCTUnwrap(menus.first { $0.accessibilityLabel() == "右 Command 输入源" })
        XCTAssertEqual(left.titleOfSelectedItem, "已选输入源不可用")
        XCTAssertTrue(visibleText("系统设置", in: content))
        XCTAssertEqual(right.selectedItem?.representedObject as? String, "b")
        XCTAssertEqual(right.numberOfItems, 2)

        var choices: [KeyRule: String] = [:]
        settings.onInputSourceChange = { rule, id in choices[rule] = id }
        left.selectItem(at: 1)
        XCTAssertTrue(left.sendAction(left.action, to: left.target))
        right.selectItem(at: 1)
        XCTAssertTrue(right.sendAction(right.action, to: right.target))
        XCTAssertEqual(choices, [.leftCommand: "a", .rightCommand: "b"])

        settings.renderInputSources(options, leftID: "a", rightID: "b")
        XCTAssertFalse(visibleText("系统设置", in: content))
        settings.render(rules: [.rightCommand], paused: false, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        XCTAssertFalse(left.isEnabled)
        XCTAssertTrue(right.isEnabled)
        XCTAssertEqual(left.selectedItem?.representedObject as? String, "a")
        settings.renderInputSources(options, leftID: nil, rightID: "b")
        XCTAssertEqual(left.titleOfSelectedItem, "选择输入源…")
        XCTAssertEqual(right.selectedItem?.representedObject as? String, "b")
    }

    @MainActor
    func testInputSourceRowsKeepTheirSwitchesAlignedForShortAndLongNames() throws {
        let settings = SettingsWindow()
        let window = try XCTUnwrap(settings.window)
        let content = try XCTUnwrap(window.contentView)
        let scroll = try XCTUnwrap(([content] + descendants(of: content)).compactMap { $0 as? NSScrollView }.first)
        let document = try XCTUnwrap(scroll.documentView)
        scroll.scrollerStyle = .legacy
        scroll.autohidesScrollers = false
        let width = content.bounds.width
        settings.render(rules: Set(KeyRule.allCases), paused: false, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)

        for name in ["ABC", String(repeating: "输入源名称", count: 60)] {
            let source = InputSourceOption(id: "test", name: name, languages: ["zh"])
            settings.renderInputSources([source], leftID: source.id, rightID: source.id)
            window.setContentSize(NSSize(width: width, height: 360))
            content.layoutSubtreeIfNeeded()
            let reference = try ruleSwitch(.caps, in: content)
            let trailing = reference.convert(reference.bounds, to: document).maxX
            let switches = descendants(of: document).compactMap { $0 as? NSSwitch }.filter { !$0.isHiddenOrHasHiddenAncestor }
            for control in switches {
                XCTAssertEqual(control.convert(control.bounds, to: document).maxX, trailing, accuracy: 1,
                               control.accessibilityLabel() ?? "")
            }
            let menus = descendants(of: document).compactMap { $0 as? NSPopUpButton }
                .filter { $0.accessibilityLabel()?.hasSuffix("输入源") == true }
            XCTAssertEqual(menus.count, 2)
            for menu in menus {
                XCTAssertGreaterThan(menu.bounds.width, 0)
                XCTAssertLessThan(menu.convert(menu.bounds, to: document).maxX, reference.convert(reference.bounds, to: document).minX)
                XCTAssertEqual(menu.titleOfSelectedItem, name)
            }
            XCTAssertEqual(content.bounds.width, width, accuracy: 1)
            XCTAssertEqual(document.bounds.width, scroll.contentSize.width, accuracy: 1)
        }
    }

    @MainActor
    func testOverflowKeepsControlsReachableInBothAppearances() throws {
        let settings = SettingsWindow()
        let window = try XCTUnwrap(settings.window)
        let content = try XCTUnwrap(window.contentView)
        let scroll = try XCTUnwrap(([content] + descendants(of: content)).compactMap { $0 as? NSScrollView }.first)
        scroll.scrollerStyle = .legacy
        let document = try XCTUnwrap(scroll.documentView)
        let longName = String(repeating: "扩展输入源名称", count: 24)
        let source = InputSourceOption(id: "long", name: longName, languages: ["zh"])
        let error = String(repeating: "登录时自动启动暂不可用。", count: 160)
        settings.renderInputSources([source], leftID: source.id, rightID: source.id)
        try capsDisclosure(in: content).performClick(nil)

        func renderNormally() {
            settings.render(rules: Set(KeyRule.allCases), paused: false, issue: nil, needsAccess: false,
                            login: .notRegistered, loginError: nil, showMenuBarIcon: true, canTryKeys: true)
            content.layoutSubtreeIfNeeded()
        }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            renderNormally()
            let normalHeight = document.bounds.height
            settings.render(rules: Set(KeyRule.allCases), paused: false, issue: nil, needsAccess: false,
                            login: .requiresApproval, loginError: error, showMenuBarIcon: false, canTryKeys: true)
            window.setContentSize(NSSize(width: content.bounds.width, height: 400))
            content.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(document.bounds.height, scroll.contentSize.height)
            let popups = descendants(of: document).compactMap { $0 as? NSPopUpButton }
                .filter { $0.accessibilityLabel()?.hasSuffix("输入源") == true }
            XCTAssertEqual(popups.count, 2)
            for popup in popups { XCTAssertEqual(popup.titleOfSelectedItem, longName) }

            let controls = descendants(of: document).filter { ($0 is NSButton || $0 is NSSwitch) && !$0.isHiddenOrHasHiddenAncestor }
            for control in controls {
                let rect = control.convert(control.bounds, to: document)
                XCTAssertGreaterThan(rect.width, 0)
                XCTAssertGreaterThan(rect.height, 0)
                control.scrollToVisible(control.bounds)
                XCTAssertTrue(scroll.documentVisibleRect.insetBy(dx: -1, dy: -1).contains(rect),
                              "Control unreachable: \(control)")
            }
            let errorLabel = try XCTUnwrap(descendants(of: document).compactMap { $0 as? NSTextField }.first { $0.stringValue == error })
            let cell = try XCTUnwrap(errorLabel.cell)
            let fullHeight = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: errorLabel.bounds.width,
                                                              height: .greatestFiniteMagnitude)).height
            XCTAssertGreaterThanOrEqual(errorLabel.bounds.height + 1, fullHeight)
            let font = try XCTUnwrap(errorLabel.font)
            let lineHeight = ceil(font.ascender - font.descender + font.leading)
            let lastLine = NSRect(x: 0, y: errorLabel.isFlipped ? errorLabel.bounds.maxY - lineHeight : 0,
                                  width: errorLabel.bounds.width, height: lineHeight)
            errorLabel.scrollToVisible(lastLine)
            XCTAssertTrue(scroll.documentVisibleRect.insetBy(dx: -1, dy: -1)
                .contains(errorLabel.convert(lastLine, to: document)))

            renderNormally()
            XCTAssertEqual(document.bounds.height, normalHeight, accuracy: 1)
        }
    }

    @MainActor
    func testRepairActionAppearsBesideMappingErrorAndClearsAfterRepair() throws {
        let settings = SettingsWindow()
        let content = try XCTUnwrap(settings.window?.contentView)
        let error = "无法更新“MX MCHNCL M”的 Caps 映射"
        func render(_ issue: String?, recovery: CapsRecoveryAction? = nil) {
            settings.render(rules: [.caps], paused: false, issue: issue, needsAccess: false,
                            login: .notRegistered, loginError: nil, showMenuBarIcon: true, recovery: recovery)
        }

        render(error, recovery: .repair)
        content.layoutSubtreeIfNeeded()
        let repair = try button("修复 Caps 映射", in: content)
        XCTAssertFalse(repair.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(visibleText(error, in: try XCTUnwrap(repair.superview)))
        XCTAssertGreaterThanOrEqual(repair.bounds.width + 1, repair.intrinsicContentSize.width)
        XCTAssertFalse(visibleButton("重试恢复 Caps Lock", in: content))
        var clicks = 0
        settings.onRetry = { clicks += 1 }
        XCTAssertTrue(repair.sendAction(repair.action, to: repair.target))
        XCTAssertEqual(clicks, 1)
        render(nil)
        XCTAssertFalse(visibleText(error, in: content))
        XCTAssertFalse(visibleButton("修复 Caps 映射", in: content))

        render("“MX MCHNCL M”已设置 Caps 映射")
        XCTAssertTrue(visibleText("已设置 Caps 映射", in: content))
        XCTAssertFalse(visibleButton("修复 Caps 映射", in: content))
    }

    @MainActor
    func testAccessTrialCancellationAndPauseRecovery() throws {
        let settings = SettingsWindow()
        let window = try XCTUnwrap(settings.window)
        let content = try XCTUnwrap(window.contentView)
        var trials: [Bool] = []
        settings.onTryKeysChange = { trials.append($0) }
        settings.render(rules: [.caps], paused: false, issue: "需要辅助功能权限", needsAccess: true,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        XCTAssertTrue(visibleText("允许 HyperHelper", in: content))
        XCTAssertFalse(visibleButton("试键", in: content))
        settings.render(rules: [.caps], paused: false, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true, canTryKeys: true)
        XCTAssertTrue(visibleText("权限已生效", in: content))
        let trial = try button("试键", in: content)
        XCTAssertFalse(trial.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(trial.sendAction(trial.action, to: trial.target))
        XCTAssertTrue(visibleText("半秒内按下 J", in: content))
        settings.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: window))
        settings.didRecognizeTestChord()
        XCTAssertFalse(visibleText("已识别", in: content))
        XCTAssertEqual(trials, [true, false])
        XCTAssertTrue(trial.sendAction(trial.action, to: trial.target))
        settings.didRecognizeTestChord()
        XCTAssertTrue(visibleText("已识别 ⇧⌃⌥⌘ + J", in: content))
        XCTAssertEqual(trials, [true, false, true, false])
        XCTAssertTrue(trial.sendAction(trial.action, to: trial.target))
        let error = "无法恢复「外接键盘」的 Caps 映射"
        settings.render(rules: [.caps], paused: true, issue: error, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true, recovery: .restore)
        XCTAssertTrue(visibleText(error, in: content))
        XCTAssertFalse(visibleText("全部规则已暂停", in: content))
        XCTAssertFalse(visibleButton("试键", in: content))
        XCTAssertFalse(visibleButton("修复 Caps 映射", in: content))
        XCTAssertEqual(trials.last, false)
        let retry = try button("重试恢复 Caps Lock", in: content)
        XCTAssertFalse(retry.isHiddenOrHasHiddenAncestor)
        var retried = false
        settings.onRetry = { retried = true }
        XCTAssertTrue(retry.sendAction(retry.action, to: retry.target))
        XCTAssertTrue(retried)
        settings.render(rules: [.caps], paused: true, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        XCTAssertFalse(visibleButton("重试恢复 Caps Lock", in: content))
        XCTAssertTrue(visibleText("全部规则已暂停", in: content))
    }

    @MainActor
    private func ruleSwitch(_ rule: KeyRule, in content: NSView) throws -> NSSwitch {
        try XCTUnwrap(descendants(of: content).compactMap { $0 as? NSSwitch }.first { $0.identifier?.rawValue == rule.rawValue })
    }

    @MainActor
    private func capsDisclosure(in content: NSView) throws -> NSButton {
        try XCTUnwrap(descendants(of: content).compactMap { $0 as? NSButton }.first {
            $0.accessibilityLabel() == "Caps Lock 选项" && !$0.isHiddenOrHasHiddenAncestor
        })
    }

    @MainActor
    private func button(_ title: String, in content: NSView) throws -> NSButton {
        try XCTUnwrap(descendants(of: content).compactMap { $0 as? NSButton }.first { $0.title == title })
    }

    @MainActor
    private func visibleButton(_ title: String, in content: NSView) -> Bool {
        descendants(of: content).compactMap { $0 as? NSButton }.contains { !$0.isHiddenOrHasHiddenAncestor && $0.title == title }
    }

    @MainActor
    private func visibleText(_ text: String, in content: NSView) -> Bool {
        descendants(of: content).compactMap { $0 as? NSTextField }
            .contains { !$0.isHiddenOrHasHiddenAncestor && $0.stringValue.contains(text) }
    }

    @MainActor
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
