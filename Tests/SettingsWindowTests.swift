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

        let toolbar = try XCTUnwrap(settings.window?.toolbar)
        XCTAssertEqual(toolbar.items.map(\.label), ["通用", "Hyper键", "输入法切换"])
        XCTAssertEqual(toolbar.selectedItemIdentifier, SettingsPage.chords.itemID)
        let rightControl = try ruleSwitch(.rightControl, in: content)
        let general = try XCTUnwrap(toolbar.items.first)
        XCTAssertTrue(NSApp.sendAction(general.action!, to: general.target, from: general))
        XCTAssertEqual(toolbar.selectedItemIdentifier, SettingsPage.general.itemID)
        XCTAssertNil(rightControl.window)
        let login = try button("登录时自动启动", in: content)
        let menuBarIcon = try button("显示菜单栏图标", in: content)
        XCTAssertEqual(login.cell?.accessibilityRole(), .checkBox)
        XCTAssertEqual(menuBarIcon.cell?.accessibilityRole(), .checkBox)
        content.layoutSubtreeIfNeeded()
        XCTAssertEqual(login.convert(login.bounds, to: content).minX, menuBarIcon.convert(menuBarIcon.bounds, to: content).minX, accuracy: 1)
        XCTAssertGreaterThan(login.convert(login.bounds, to: nil).midY, menuBarIcon.convert(menuBarIcon.bounds, to: nil).midY)
        var requestedLogin: Bool?
        settings.onLoginChange = { requestedLogin = $0 }
        login.performClick(nil)
        XCTAssertEqual(requestedLogin, true)
        login.performClick(nil)
        XCTAssertEqual(requestedLogin, false)
        XCTAssertEqual(rightControl.state, .off)
        XCTAssertEqual(login.state, .off)
        XCTAssertEqual(menuBarIcon.state, .on)
        XCTAssertFalse(visibleText("再次打开 HyperHelper", in: content))

        var requestedVisibility: Bool?
        settings.onMenuBarIconChange = { requestedVisibility = $0 }
        menuBarIcon.state = .off
        XCTAssertTrue(menuBarIcon.sendAction(menuBarIcon.action, to: menuBarIcon.target))
        XCTAssertEqual(requestedVisibility, false)

        settings.render(rules: rules, paused: false, issue: nil, needsAccess: true,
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
    func testShowSettingsAtLaunchIsIndependentOfOpenAtLogin() throws {
        let settings = SettingsWindow()
        settings.selectPage(.general)
        let content = try XCTUnwrap(settings.window?.contentView)
        let login = try button("登录时自动启动", in: content)
        let panel = try button("启动时显示设置面板", in: content)
        var changes: [Bool] = []
        settings.onShowSettingsAtLaunchChange = { changes.append($0) }
        settings.onLoginChange = { _ in XCTFail("Changing the panel preference must not update the login item") }

        settings.render(rules: [.caps], paused: false, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        XCTAssertEqual(panel.cell?.accessibilityRole(), .checkBox)
        XCTAssertEqual(panel.state, .off)
        panel.performClick(nil)
        XCTAssertEqual(changes, [true])
        XCTAssertEqual(login.state, .off)
        panel.performClick(nil)
        XCTAssertEqual(changes, [true, false])

        settings.render(rules: [.caps], paused: false, issue: nil, needsAccess: false,
                        login: .requiresApproval, loginError: nil, showMenuBarIcon: true, showSettingsAtLaunch: true)
        XCTAssertEqual(panel.state, .on)
        let approval = try button("在系统设置中允许登录时启动…", in: content)
        content.layoutSubtreeIfNeeded()
        XCTAssertEqual(panel.convert(panel.bounds, to: nil).minX, login.convert(login.bounds, to: nil).minX, accuracy: 1)
        XCTAssertLessThan(panel.convert(panel.bounds, to: nil).midY, approval.convert(approval.bounds, to: nil).midY)
        panel.performClick(nil)
        XCTAssertEqual(changes, [true, false, false])
        XCTAssertEqual(login.state, .on)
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
            let rightControl = try ruleSwitch(.rightControl, in: content)
            let add = try button("添加…", in: content)
            XCTAssertLessThan(disclosure.convert(disclosure.bounds, to: nil).midY,
                              rightControl.convert(rightControl.bounds, to: nil).midY)
            XCTAssertEqual(disclosure.convert(disclosure.bounds, to: content).midY,
                           add.convert(add.bounds, to: content).midY, accuracy: 2)
        }
        XCTAssertEqual(visibleRuleControls().count, 3)
        XCTAssertFalse(disclosure.isAccessibilityExpanded())
        XCTAssertFalse(visibleText("切换大写锁定", in: content))
        let collapsedDistance = capsToTabDistance()
        disclosure.performClick(nil)
        XCTAssertEqual(visibleRuleControls().count, 5)
        XCTAssertTrue(disclosure.isAccessibilityExpanded())
        XCTAssertTrue(visibleText("切换大写锁定", in: content))
        XCTAssertEqual(capsToTabDistance(), collapsedDistance, accuracy: 1)

        var requestedRule: KeyRule?
        var requestedState: Bool?
        settings.onRuleChange = { rule, enabled in
            requestedRule = rule
            requestedState = enabled
        }
        for rule in KeyRule.allCases {
            settings.selectPage(ChordTrigger(rawValue: rule.rawValue) == nil ? .input : .chords)
            let control = try ruleSwitch(rule, in: content)
            XCTAssertFalse(try XCTUnwrap(control.accessibilityLabel()).isEmpty)
            XCTAssertEqual(control.state, rules.contains(rule) ? .on : .off)
            control.state = rules.contains(rule) ? .off : .on
            XCTAssertTrue(control.sendAction(control.action, to: control.target))
            XCTAssertEqual(requestedRule, rule)
            XCTAssertEqual(requestedState, !rules.contains(rule))
        }

        settings.selectPage(.chords)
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
        XCTAssertEqual(visibleRuleControls().count, 3)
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
        settings.selectPage(.input)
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
        settings.selectPage(.input)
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
            let reference = try ruleSwitch(.leftCommand, in: content)
            let trailing = document.bounds.maxX - 28
            let switches = descendants(of: document).compactMap { $0 as? NSSwitch }.filter { !$0.isHiddenOrHasHiddenAncestor }
            for control in switches {
                XCTAssertEqual(control.convert(control.bounds, to: document).maxX, trailing, accuracy: 1,
                               control.accessibilityLabel() ?? "")
            }
            let menus = descendants(of: document).compactMap { $0 as? NSPopUpButton }
                .filter { $0.accessibilityLabel()?.hasSuffix("输入源") == true }
            XCTAssertEqual(menus.count, 2)
            let left = try XCTUnwrap(menus.first)
            let labels = descendants(of: document).compactMap { $0 as? NSTextField }
                .filter { ["短按左 ⌘", "短按右 ⌘"].contains($0.stringValue) }
            XCTAssertEqual(labels.count, 2)
            XCTAssertTrue(labels.allSatisfy { $0.alignment == .right })
            for menu in menus {
                XCTAssertEqual(menu.convert(menu.bounds, to: document).minX, left.convert(left.bounds, to: document).minX, accuracy: 1)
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
        settings.selectPage(.general)
        let window = try XCTUnwrap(settings.window)
        let content = try XCTUnwrap(window.contentView)
        let scroll = try XCTUnwrap(([content] + descendants(of: content)).compactMap { $0 as? NSScrollView }.first)
        scroll.scrollerStyle = .legacy
        let document = try XCTUnwrap(scroll.documentView)
        let error = String(repeating: "登录时自动启动暂不可用。", count: 160)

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
        settings.render(rules: [.caps], paused: false, issue: nil, needsAccess: true,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        XCTAssertFalse(visibleButton("试键", in: content))
        settings.render(rules: [.caps], paused: false, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true, canTryKeys: true)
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
            $0.accessibilityLabel() == "Caps 专属组合" && !$0.isHiddenOrHasHiddenAncestor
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
