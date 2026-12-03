import AppKit
import ServiceManagement

private extension KeyRule {
    var title: String {
        switch self {
        case .caps:         return "Caps Lock"
        case .tab:          return "Tab"
        case .rightControl: return "右 Control"
        case .leftCommand:  return "短按左 ⌘"
        case .rightCommand: return "短按右 ⌘"
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .caps, .tab, .rightControl: return "启用\(title)组合键"
        case .leftCommand:  return "短按左 Command 切换输入法"
        case .rightCommand: return "短按右 Command 切换输入法"
        }
    }

    var help: String? {
        switch self {
        case .caps: return "单独按满半秒切换大写锁定；如果在一秒内松开，还会发送 ⌃空格。"
        case .tab: return "单独使用时保留 Tab 和长按重复。"
        case .rightControl: return "单独使用时保留右 Control。"
        default: return nil
        }
    }
}

final class SettingsWindow: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    var onRuleChange: ((KeyRule, Bool) -> Void)?
    var onMenuBarIconChange: ((Bool) -> Void)?
    var onTogglePause: (() -> Void)?
    var onLoginChange: ((Bool) -> Void)?
    var onAccess: (() -> Void)?
    var onRetry: (() -> Void)?
    var onTryKeysChange: ((Bool) -> Void)?
    var onBindingsChange: (([CapsBinding]) -> Void)?
    var onChordChange: ((ChordTrigger, ModifierChord) -> Void)?
    var onInputSourceChange: ((KeyRule, String) -> Void)?

    private let scrollView = NSScrollView()
    private let chordsPane = SettingsPane()
    private let inputPane = SettingsPane()
    private let generalPane = SettingsPane()
    private(set) var selectedPage = SettingsPage.chords
    private var currentPane: SettingsPane {
        switch selectedPage {
        case .chords: chordsPane
        case .input: inputPane
        case .general: generalPane
        }
    }
    private let capsOptions = NSStackView()
    private let bindingsView = CapsBindingsView()
    private var trialPartner = CapsTrialPartner.j
    private let capsDisclosure = NSButton(title: KeyRule.caps.title, target: nil, action: nil)
    private let sourceHint = NSTextField(wrappingLabelWithString: "")
    private var missingSources = Set<KeyRule>()
    private var hasSourceOptions = false
    private let menuBarHint = NSTextField(wrappingLabelWithString: "再次打开 HyperHelper 即可返回设置。")
    private let restoreHint = NSTextField(wrappingLabelWithString: "")
    private var switches: [KeyRule: NSSwitch] = [:]
    private var configuration = RuleConfiguration()
    private var chordMenus: [ChordTrigger: NSPopUpButton] = [:]
    private var sourceMenus: [KeyRule: NSPopUpButton] = [:]
    private let loginSwitch = NSSwitch()
    private let menuBarSwitch = NSSwitch()
    private let backgroundActions = NSStackView()
    private let pauseButton = NSButton(title: "暂停全部规则", target: nil, action: nil)
    private let statusRow = NSStackView()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let resumeButton = NSButton(title: "恢复全部规则", target: nil, action: nil)
    private let accessButton = NSButton(title: "前往辅助功能设置…", target: nil, action: nil)
    private let repairButton = NSButton(title: CapsRecoveryAction.repair.rawValue, target: nil, action: nil)
    private let retryButton = NSButton(title: CapsRecoveryAction.restore.rawValue, target: nil, action: nil)
    private let testButton = NSButton(title: "试键", target: nil, action: nil)
    private let testHint = NSTextField(wrappingLabelWithString: "")
    private var waitingForTest = false
    private var neededAccess = false
    private var justGrantedAccess = false
    private let loginErrorLabel = NSTextField(wrappingLabelWithString: "")
    private let loginApprovalButton = NSButton(title: "在系统设置中允许登录时启动…", target: nil, action: nil)

    init() {
        let size = NSSize(width: 520, height: 320)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "HyperHelper 设置"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.autorecalculatesKeyViewLoop = true

        let toolbar = NSToolbar(identifier: "HyperHelperSettings")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        window.toolbarStyle = .preference
        window.toolbar = toolbar

        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        let content = NSStackView(views: [statusRow, scrollView])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 0
        content.frame.size = size
        statusRow.edgeInsets = NSEdgeInsets(top: 14, left: 28, bottom: 0, right: 28)
        statusRow.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        statusRow.setHuggingPriority(.required, for: .vertical)
        statusRow.isHidden = true
        scrollView.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        window.contentView = content

        accessButton.target = self
        accessButton.action = #selector(requestAccess)
        statusRow.addArrangedSubview(statusLabel)
        statusRow.addArrangedSubview(accessButton)
        resumeButton.target = self
        resumeButton.action = #selector(togglePause)
        statusRow.addArrangedSubview(resumeButton)
        repairButton.target = self
        repairButton.action = #selector(retryCapsMapping)
        repairButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusRow.addArrangedSubview(repairButton)
        statusRow.alignment = .centerY
        statusRow.spacing = 12
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        buildChords()
        buildInput()
        buildGeneral()
        selectPage(.chords)
        window.center()
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsPage.allCases.map(\.itemID)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let page = SettingsPage(rawValue: id.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = page.title
        item.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
        item.target = self
        item.action = #selector(changePage(_:))
        return item
    }

    @objc private func changePage(_ item: NSToolbarItem) {
        if let page = SettingsPage(rawValue: item.itemIdentifier.rawValue) { selectPage(page) }
    }

    func selectPage(_ page: SettingsPage) {
        guard page != selectedPage || scrollView.documentView == nil else { return }
        currentPane.scrollOrigin = scrollView.documentVisibleRect.origin
        selectedPage = page
        window?.toolbar?.selectedItemIdentifier = page.itemID
        let pane = currentPane
        scrollView.documentView = pane
        let clip = scrollView.contentView
        NSLayoutConstraint.activate([
            pane.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            pane.topAnchor.constraint(equalTo: clip.topAnchor),
            pane.widthAnchor.constraint(equalTo: clip.widthAnchor)
        ])
        window?.recalculateKeyViewLoop()
        resizeToFit()
        clip.scroll(to: pane.scrollOrigin)
        scrollView.reflectScrolledClipView(clip)
    }

    private func buildChords() {
        addSection("Hyper 组合键", action: bindingsView.addButton, hint: "按住触发键，在半秒内按下另一个键。")
        capsDisclosure.isBordered = false
        capsDisclosure.imagePosition = .imageLeading
        capsDisclosure.imageHugsTitle = true
        capsDisclosure.target = self
        capsDisclosure.action = #selector(toggleCapsOptions)
        capsDisclosure.setAccessibilityRole(.disclosureTriangle)
        capsDisclosure.setAccessibilityLabel("Caps Lock 选项")
        testButton.target = self
        testButton.action = #selector(toggleKeyTest)
        testButton.setAccessibilityLabel("试按 Caps 组合键")
        let capsRow = ruleRow(.caps)
        capsRow.insertArrangedSubview(testButton, at: 2)
        chordsPane.addRow(capsRow)
        addHint(testHint, to: chordsPane)
        addHint(restoreHint, to: chordsPane)
        retryButton.target = self
        retryButton.action = #selector(retryCapsMapping)
        chordsPane.body.addArrangedSubview(retryButton)

        capsOptions.orientation = .vertical
        capsOptions.alignment = .leading
        capsOptions.spacing = 4
        capsOptions.edgeInsets = NSEdgeInsets(top: 2, left: 18, bottom: 4, right: 0)
        bindingsView.onChange = { [weak self] bindings in
            guard let self else { return }
            let added = bindings.count > self.bindingsView.bindings.count
            if added { self.setCapsOptionsExpanded(true) }
            self.onBindingsChange?(bindings)
            if added { self.bindingsView.revealLastBinding() }
        }
        capsOptions.addArrangedSubview(bindingsView)
        bindingsView.trailingAnchor.constraint(equalTo: capsOptions.trailingAnchor).isActive = true
        let capsHint = NSTextField(wrappingLabelWithString: KeyRule.caps.help ?? "")
        styleHint(capsHint)
        capsOptions.addArrangedSubview(capsHint)
        capsHint.trailingAnchor.constraint(equalTo: capsOptions.trailingAnchor).isActive = true
        chordsPane.addRow(capsOptions)
        setCapsOptionsExpanded(false)
        chordsPane.addRow(ruleRow(.tab))
        chordsPane.addRow(ruleRow(.rightControl))

    }

    private func buildInput() {
        for rule in [KeyRule.leftCommand, .rightCommand] {
            let row = ruleRow(rule)
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.target = self
            popup.action = #selector(selectInputSource(_:))
            popup.setAccessibilityLabel(rule == .leftCommand ? "左 Command 输入源" : "右 Command 输入源")
            popup.menu?.autoenablesItems = false
            popup.lineBreakMode = .byTruncatingTail
            sourceMenus[rule] = popup
            row.insertArrangedSubview(popup, at: 1)
            popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            inputPane.addRow(row)
            popup.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 120).isActive = true
        }
        addHint(sourceHint, to: inputPane)

    }

    private func buildGeneral() {
        menuBarSwitch.target = self
        menuBarSwitch.action = #selector(toggleMenuBarIcon)
        menuBarSwitch.setAccessibilityHelp("隐藏后，再次打开 HyperHelper 即可进入设置。")
        generalPane.addRow(switchRow(title: "显示菜单栏图标", control: menuBarSwitch))
        addHint(menuBarHint, to: generalPane)
        pauseButton.target = self
        pauseButton.action = #selector(togglePause)
        backgroundActions.addArrangedSubview(pauseButton)
        backgroundActions.addArrangedSubview(NSButton(title: "退出 HyperHelper", target: NSApp,
                                                     action: #selector(NSApplication.terminate(_:))))
        generalPane.body.addArrangedSubview(backgroundActions)
        loginSwitch.target = self
        loginSwitch.action = #selector(toggleLogin)
        generalPane.addRow(switchRow(title: "登录时自动启动", control: loginSwitch))
        loginApprovalButton.target = self
        loginApprovalButton.action = #selector(openLoginSettings)
        generalPane.body.addArrangedSubview(loginApprovalButton)
        addHint(loginErrorLabel, to: generalPane)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func addSection(_ title: String, action: NSButton?, hint: String?) {
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        heading.setAccessibilityRole(NSAccessibility.Role(rawValue: "AXHeading"))
        if let action {
            let row = NSStackView(views: [heading, NSView(), action])
            row.alignment = .centerY
            chordsPane.addRow(row)
        } else {
            chordsPane.addRow(heading)
        }
        if let hint {
            let label = NSTextField(wrappingLabelWithString: hint)
            styleHint(label)
            chordsPane.addRow(label)
        }
    }

    private func styleHint(_ label: NSTextField) {
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
    }

    private func addHint(_ label: NSTextField, to pane: SettingsPane) {
        styleHint(label)
        label.isHidden = true
        pane.addRow(label)
    }

    private func shortcutMapping(_ rule: KeyRule, trigger: ChordTrigger) -> NSStackView {
        let key: NSControl = rule == .caps ? capsDisclosure : NSTextField(labelWithString: rule.title)
        key.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        key.alignment = .left
        key.widthAnchor.constraint(equalToConstant: 100).isActive = true

        let arrow = NSImageView(image: NSImage(systemSymbolName: "arrow.right", accessibilityDescription: nil)!)
        arrow.symbolConfiguration = .init(pointSize: 10, weight: .regular)
        arrow.contentTintColor = .secondaryLabelColor
        arrow.setAccessibilityElement(false)

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.identifier = NSUserInterfaceItemIdentifier(trigger.rawValue + "Chord")
        popup.setAccessibilityLabel("\(rule.title) 输出的修饰键")
        popup.widthAnchor.constraint(equalToConstant: 108).isActive = true
        // Keep the closed control compact. The menu spells out each modifier.
        let cell = popup.cell as? NSPopUpButtonCell
        cell?.usesItemFromMenu = false
        cell?.menuItem = NSMenuItem()
        let choices = [trigger.defaultChord] + ModifierChord.allCases.filter { $0 != trigger.defaultChord }
        for chord in choices {
            let suffix = chord == trigger.defaultChord ? "（默认）" : ""
            popup.addItem(withTitle: "\(chord.symbols)   \(chord.keyNames)\(suffix)")
            popup.lastItem?.tag = chord.rawValue
            if chord == trigger.defaultChord { popup.menu?.addItem(.separator()) }
        }
        popup.target = self
        popup.action = #selector(selectChord(_:))
        chordMenus[trigger] = popup
        let mapping = NSStackView(views: [key, arrow, popup])
        mapping.alignment = .centerY
        mapping.spacing = 8
        return mapping
    }

    private func ruleRow(_ rule: KeyRule) -> NSStackView {
        let control = NSSwitch()
        control.identifier = NSUserInterfaceItemIdentifier(rule.rawValue)
        control.target = self
        control.action = #selector(toggleRule(_:))
        control.setAccessibilityHelp(rule.help)
        switches[rule] = control
        let leading = ChordTrigger(rawValue: rule.rawValue).map { shortcutMapping(rule, trigger: $0) }
        let row = switchRow(title: rule.title, control: control, leading: leading)
        control.setAccessibilityLabel(rule.accessibilityTitle)
        row.toolTip = rule.help
        return row
    }

    private func switchRow(title: String, control: NSSwitch, leading: NSView? = nil) -> NSStackView {
        let label = leading ?? NSTextField(labelWithString: title)
        control.setAccessibilityLabel(title)
        let row = NSStackView(views: [label, NSView(), control])
        row.alignment = .centerY
        row.spacing = 10
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 30).isActive = true
        return row
    }

    private func setCapsOptionsExpanded(_ expanded: Bool) {
        capsOptions.isHidden = !expanded
        let symbol = expanded ? "chevron.down" : "chevron.right"
        capsDisclosure.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        capsDisclosure.setAccessibilityExpanded(expanded)
    }

    @objc private func toggleCapsOptions() {
        setCapsOptionsExpanded(capsOptions.isHidden)
        resizeToFit()
    }

    func renderInputSources(_ options: [InputSourceOption], leftID: String?, rightID: String?) {
        hasSourceOptions = !options.isEmpty
        missingSources.removeAll()
        for (rule, popup) in sourceMenus {
            let target = rule == .leftCommand ? leftID : rightID
            popup.removeAllItems()
            for option in options {
                // NSPopUpButton drops duplicate titles when adding by title.
                let item = NSMenuItem(title: option.name, action: nil, keyEquivalent: "")
                item.representedObject = option.id
                item.toolTip = option.name
                popup.menu?.addItem(item)
            }
            if let target, let item = popup.itemArray.first(where: { $0.representedObject as? String == target }) {
                popup.select(item)
            } else {
                if target != nil { missingSources.insert(rule) }
                let placeholder = target == nil ? "选择输入源…" : "已选输入源不可用"
                let item = NSMenuItem(title: placeholder, action: nil, keyEquivalent: "")
                item.toolTip = target
                item.isEnabled = false
                popup.menu?.insertItem(item, at: 0)
                popup.select(item)
            }
            popup.toolTip = popup.titleOfSelectedItem
        }
        updateSourceControls()
        resizeToFit()
    }

    private func updateSourceControls() {
        var hint: String?
        for (rule, popup) in sourceMenus {
            let enabled = switches[rule]?.state == .on
            popup.isEnabled = enabled && hasSourceOptions
            guard enabled else { continue }
            if !hasSourceOptions {
                hint = "请在系统设置的「键盘」中启用输入源。"
            } else if missingSources.contains(rule) {
                hint = "请重新选择输入源，或在系统设置的「键盘」中启用原输入源。"
            }
        }
        sourceHint.stringValue = hint ?? ""
        sourceHint.isHidden = hint == nil
    }

    func render(rules: Set<KeyRule>, paused: Bool, issue: String?, needsAccess: Bool,
                login: SMAppService.Status, loginError: String?, showMenuBarIcon: Bool,
                canTryKeys: Bool = false, recovery: CapsRecoveryAction? = nil, accessJustGranted: Bool = false,
                configuration: RuleConfiguration = RuleConfiguration(), capsBindings: [CapsBinding] = CapsBinding.presets()) {
        let partner = CapsTrialPartner.preferred(for: capsBindings)
        if self.configuration[.caps] != configuration[.caps] || trialPartner != partner { resetKeyTest() }
        trialPartner = partner
        bindingsView.render(bindings: capsBindings, capsEnabled: rules.contains(.caps))
        self.configuration = configuration
        for (trigger, menu) in chordMenus {
            let chord = configuration[trigger]
            menu.selectItem(withTag: chord.rawValue)
            (menu.cell as? NSPopUpButtonCell)?.menuItem?.title = chord.symbols
            menu.toolTip = chord.keyNames
            menu.setAccessibilityValue(chord.keyNames)
            menu.isEnabled = rules.contains { $0.rawValue == trigger.rawValue }
        }
        for (rule, control) in switches {
            control.state = rules.contains(rule) ? .on : .off
        }
        updateSourceControls()
        let hasActiveRules = !rules.isEmpty
        if needsAccess || paused || !hasActiveRules { justGrantedAccess = false }
        if (neededAccess || accessJustGranted) && !needsAccess && !paused && hasActiveRules && issue == nil {
            justGrantedAccess = true
        }
        neededAccess = needsAccess
        let note: String?
        if needsAccess {
            note = "在辅助功能中允许 HyperHelper，然后返回此窗口。"
        } else if recovery == .restore { note = nil }
        else if let issue { note = issue }
        else if paused { note = "全部规则已暂停。" }
        else if !hasActiveRules { note = "开启下方任一按键规则即可开始使用。" }
        else { note = justGrantedAccess ? "辅助功能权限已生效。" : nil }
        statusLabel.stringValue = note ?? ""
        statusRow.isHidden = note == nil
        restoreHint.stringValue = issue ?? ""
        restoreHint.isHidden = recovery != .restore || issue == nil
        accessButton.isHidden = !needsAccess
        resumeButton.isHidden = !paused || recovery == .restore
        repairButton.isHidden = recovery != .repair || needsAccess
        retryButton.isHidden = recovery != .restore
        testButton.isHidden = !canTryKeys || needsAccess || paused || !rules.contains(.caps)
        if testButton.isHidden { resetKeyTest() }
        menuBarSwitch.state = showMenuBarIcon ? .on : .off
        backgroundActions.isHidden = showMenuBarIcon
        menuBarHint.isHidden = showMenuBarIcon
        pauseButton.title = paused ? "恢复全部规则" : "暂停全部规则"
        pauseButton.isHidden = !resumeButton.isHidden
        loginSwitch.state = (login == .enabled || login == .requiresApproval) ? .on : .off
        loginApprovalButton.isHidden = login != .requiresApproval
        loginErrorLabel.stringValue = loginError ?? ""
        loginErrorLabel.isHidden = loginError == nil

        resizeToFit()
    }

    private func resizeToFit() {
        guard let window else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        let statusHeight = statusRow.isHidden ? 0 : statusRow.fittingSize.height
        let contentHeight = ceil(currentPane.frame.height + statusHeight)

        let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame
        var frame = window.frame
        let naturalHeight = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: frame.width,
                                                                     height: contentHeight)).height
        let height = min(naturalHeight, visibleFrame?.height ?? naturalHeight)
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        if let visibleFrame {
            frame.origin.y = max(visibleFrame.minY, min(frame.minY, visibleFrame.maxY - height))
        }
        if frame != window.frame { window.setFrame(frame, display: true) }
        window.contentView?.layoutSubtreeIfNeeded()
    }

    func windowDidChangeScreen(_ notification: Notification) { resizeToFit() }

    @objc private func toggleRule(_ sender: NSSwitch) {
        guard let rule = switches.first(where: { $0.value === sender })?.key else { return }
        onRuleChange?(rule, sender.state == .on)
    }

    @objc private func selectChord(_ sender: NSPopUpButton) {
        guard let trigger = chordMenus.first(where: { $0.value === sender })?.key,
              let chord = ModifierChord(rawValue: sender.selectedTag()) else { return }
        onChordChange?(trigger, chord)
    }

    @objc private func selectInputSource(_ sender: NSPopUpButton) {
        guard let rule = sourceMenus.first(where: { $0.value === sender })?.key,
              let id = sender.selectedItem?.representedObject as? String else { return }
        onInputSourceChange?(rule, id)
    }

    @objc private func toggleKeyTest() {
        guard !testButton.isHidden else { return }
        if waitingForTest {
            resetKeyTest()
        } else {
            waitingForTest = true
            testButton.title = "取消试键"
            testButton.setAccessibilityLabel(testButton.title)
            showTestHint("按住 Caps Lock，半秒内按下 \(trialPartner.title)。")
            onTryKeysChange?(true)
        }
        resizeToFit()
    }

    func didRecognizeTestChord() {
        guard waitingForTest else { return }
        resetKeyTest()
        showTestHint("已识别 \(configuration[.caps].symbols) + \(trialPartner.title)")
        resizeToFit()
    }

    private func showTestHint(_ message: String) {
        testHint.stringValue = message
        testHint.isHidden = false
        NSAccessibility.post(element: testHint, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    private func resetKeyTest() {
        testHint.isHidden = true
        testButton.title = "试键"
        testButton.setAccessibilityLabel("试按 Caps 组合键")
        if waitingForTest {
            waitingForTest = false
            onTryKeysChange?(false)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        resetKeyTest()
        justGrantedAccess = false
        resizeToFit()
    }

    func windowWillClose(_ notification: Notification) { resetKeyTest() }

    @objc private func toggleLogin() { onLoginChange?(loginSwitch.state == .on) }
    @objc private func toggleMenuBarIcon() { onMenuBarIconChange?(menuBarSwitch.state == .on) }
    @objc private func togglePause() { onTogglePause?() }
    @objc private func requestAccess() { onAccess?() }
    @objc private func retryCapsMapping() { onRetry?() }
    @objc private func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
}
