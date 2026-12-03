import AppKit
import ServiceManagement

private extension KeyRule {
    var titleKey: String {
        switch self {
        case .caps:         return "Caps Lock"
        case .tab:          return "Tab"
        case .rightControl: return "右 Control"
        case .leftCommand:  return "短按左 ⌘"
        case .rightCommand: return "短按右 ⌘"
        }
    }

    var title: String { L10n.text(titleKey) }

    var accessibilityTitle: String {
        switch self {
        case .caps, .tab, .rightControl: return L10n.format("启用%@组合键", title)
        case .leftCommand:  return L10n.text("短按左 Command 切换输入法")
        case .rightCommand: return L10n.text("短按右 Command 切换输入法")
        }
    }

    var help: String? { helpKey.map(L10n.text) }

    var helpKey: String? {
        switch self {
        case .caps: return "单独按满半秒切换大写锁定；如果在一秒内松开，还会发送 ⌃空格。"
        case .tab: return "单独使用时保留 Tab 和长按重复。"
        case .rightControl: return "单独使用时保留右 Control。"
        default: return nil
        }
    }
}

final class SettingsWindow: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    var onLanguageChange: ((AppLanguage) -> Void)?
    var onRuleChange: ((KeyRule, Bool) -> Void)?
    var onMenuBarIconChange: ((Bool) -> Void)?
    var onTogglePause: (() -> Void)?
    var onLoginChange: ((Bool) -> Void)?
    var onShowSettingsAtLaunchChange: ((Bool) -> Void)?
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
    private let capsDisclosure = NSButton(title: "", target: nil, action: nil)
    private let sourceHint = NSTextField(wrappingLabelWithString: "")
    private var missingSources = Set<KeyRule>()
    private var hasSourceOptions = false
    private let languageMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private var captions: [(NSTextField, String)] = []
    private let menuBarHint = NSTextField(wrappingLabelWithString: "")
    private let quitButton = NSButton(title: "", target: NSApp, action: #selector(NSApplication.terminate(_:)))
    private var switches: [KeyRule: NSSwitch] = [:]
    private var configuration = RuleConfiguration()
    private var chordMenus: [ChordTrigger: NSPopUpButton] = [:]
    private var sourceMenus: [KeyRule: NSPopUpButton] = [:]
    private let loginCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let showSettingsAtLaunchCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let menuBarCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let backgroundActions = NSStackView()
    private let pauseButton = NSButton(title: "", target: nil, action: nil)
    private let statusRow = NSStackView()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let statusButton = NSButton(title: "", target: nil, action: nil)
    private let testButton = NSButton(title: "", target: nil, action: nil)
    private let testHint = NSTextField(wrappingLabelWithString: "")
    private var waitingForTest = false
    private let accessLabel = NSTextField(labelWithString: "")
    private let accessButton = NSButton(title: "", target: nil, action: nil)
    private let loginErrorLabel = NSTextField(wrappingLabelWithString: "")
    private let loginApprovalButton = NSButton(title: "", target: nil, action: nil)

    init() {
        let size = NSSize(width: 520, height: 320)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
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

        statusButton.target = self
        statusButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusRow.addArrangedSubview(statusLabel)
        statusRow.addArrangedSubview(statusButton)
        statusRow.alignment = .centerY
        statusRow.spacing = 12
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        buildChords()
        buildInput()
        buildGeneral()
        relocalize()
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
        if selectedPage == .chords, page != .chords { resetKeyTest() }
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
        let restoredBounds = NSRect(origin: pane.scrollOrigin, size: clip.bounds.size)
        clip.scroll(to: clip.constrainBoundsRect(restoredBounds).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    private func buildChords() {
        capsDisclosure.isBordered = false
        capsDisclosure.imagePosition = .imageLeading
        capsDisclosure.imageHugsTitle = true
        capsDisclosure.target = self
        capsDisclosure.action = #selector(toggleCapsOptions)
        capsDisclosure.setAccessibilityRole(.disclosureTriangle)
        testButton.target = self
        testButton.action = #selector(toggleKeyTest)
        for rule in [KeyRule.caps, .tab, .rightControl] {
            guard let trigger = ChordTrigger(rawValue: rule.rawValue) else { continue }
            let row = ruleRow(rule, leading: [shortcutMapping(rule, trigger: trigger), NSView()])
            if rule == .caps { row.insertArrangedSubview(testButton, at: 1) }
            chordsPane.addRow(row)
            if rule == .caps {
                addHint(testHint, to: chordsPane)
            }
        }
        let gestureHint = NSTextField(wrappingLabelWithString: "")
        captions.append((gestureHint, "按住触发键，在半秒内按下另一个键。"))
        styleHint(gestureHint)
        chordsPane.addRow(gestureHint)
        chordsPane.body.setCustomSpacing(16, after: gestureHint)

        let divider = NSBox()
        divider.boxType = .separator
        chordsPane.addRow(divider)
        chordsPane.body.setCustomSpacing(12, after: divider)
        let details = NSStackView(views: [capsDisclosure, NSView(), bindingsView.addButton])
        details.alignment = .centerY
        chordsPane.addRow(details)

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
        let capsHint = NSTextField(wrappingLabelWithString: "")
        if let key = KeyRule.caps.helpKey { captions.append((capsHint, key)) }
        styleHint(capsHint)
        capsOptions.addArrangedSubview(capsHint)
        capsHint.trailingAnchor.constraint(equalTo: capsOptions.trailingAnchor).isActive = true
        chordsPane.addRow(capsOptions)
        setCapsOptionsExpanded(false)
    }

    private func buildInput() {
        for rule in [KeyRule.leftCommand, .rightCommand] {
            let label = formLabel(rule.titleKey)
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.target = self
            popup.action = #selector(selectInputSource(_:))
            popup.menu?.autoenablesItems = false
            popup.lineBreakMode = .byTruncatingTail
            sourceMenus[rule] = popup
            let row = ruleRow(rule, leading: [label, popup])
            row.distribution = .fill
            popup.setContentHuggingPriority(.defaultLow, for: .horizontal)
            popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            inputPane.addRow(row)
        }
        addHint(sourceHint, to: inputPane)
    }

    private func buildGeneral() {
        languageMenu.identifier = NSUserInterfaceItemIdentifier("interfaceLanguage")
        languageMenu.target = self
        languageMenu.action = #selector(chooseLanguage(_:))
        for language in AppLanguage.allCases {
            languageMenu.addItem(withTitle: language.displayName)
            languageMenu.lastItem?.representedObject = language.rawValue
            if language == .system { languageMenu.menu?.addItem(.separator()) }
        }
        generalPane.addRow(generalSetting("语言", control: languageMenu, details: []))

        accessButton.target = self
        accessButton.action = #selector(requestAccess)
        generalPane.addRow(generalSetting("辅助功能权限", control: accessLabel, details: [accessButton]))

        loginCheckbox.target = self
        loginCheckbox.action = #selector(toggleLogin)
        loginApprovalButton.target = self
        loginApprovalButton.action = #selector(openLoginSettings)
        styleHint(loginErrorLabel)
        showSettingsAtLaunchCheckbox.target = self
        showSettingsAtLaunchCheckbox.action = #selector(toggleShowSettingsAtLaunch)
        generalPane.addRow(generalSetting("启动", control: loginCheckbox,
                                          details: [loginApprovalButton, loginErrorLabel, showSettingsAtLaunchCheckbox]))

        menuBarCheckbox.target = self
        menuBarCheckbox.action = #selector(toggleMenuBarIcon)
        styleHint(menuBarHint)
        pauseButton.target = self
        pauseButton.action = #selector(togglePause)
        backgroundActions.addArrangedSubview(pauseButton)
        backgroundActions.addArrangedSubview(quitButton)
        generalPane.addRow(generalSetting("菜单栏", control: menuBarCheckbox, details: [menuBarHint, backgroundActions]))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func chooseLanguage(_ sender: NSPopUpButton) {
        guard let id = sender.selectedItem?.representedObject as? String,
              let language = AppLanguage(rawValue: id), language != L10n.language else { return }
        onLanguageChange?(language)
    }

    func relocalize() {
        window?.title = L10n.text("HyperHelper 设置")
        for item in window?.toolbar?.items ?? [] {
            if let page = SettingsPage(rawValue: item.itemIdentifier.rawValue) { item.label = page.title }
        }
        for (label, key) in captions { label.stringValue = L10n.text(key) }
        languageMenu.setAccessibilityLabel(L10n.text("语言"))
        languageMenu.item(at: 0)?.title = AppLanguage.system.displayName
        languageMenu.select(languageMenu.itemArray.first { $0.representedObject as? String == L10n.language.rawValue })
        loginCheckbox.title = L10n.text("登录时自动启动")
        showSettingsAtLaunchCheckbox.title = L10n.text("启动时显示设置面板")
        loginApprovalButton.title = L10n.text("在系统设置中允许登录时启动…")
        accessButton.title = L10n.text("前往辅助功能设置…")
        menuBarCheckbox.title = L10n.text("显示菜单栏图标")
        menuBarCheckbox.setAccessibilityHelp(L10n.text("隐藏后，再次打开 HyperHelper 即可进入设置。"))
        menuBarHint.stringValue = L10n.text("再次打开 HyperHelper 即可返回设置。")
        pauseButton.title = L10n.text("暂停全部规则")
        quitButton.title = L10n.text("退出 HyperHelper")
        capsDisclosure.title = L10n.text("Caps 专属组合")
        capsDisclosure.setAccessibilityLabel(capsDisclosure.title)
        resetKeyTest()
        bindingsView.relocalize()
        for (rule, control) in switches {
            control.setAccessibilityLabel(rule.accessibilityTitle)
            control.setAccessibilityHelp(rule.help)
            control.superview?.toolTip = rule.help
        }
        for (rule, menu) in sourceMenus {
            menu.setAccessibilityLabel(L10n.text(rule == .leftCommand ? "左 Command 输入源" : "右 Command 输入源"))
        }
        for (trigger, menu) in chordMenus {
            guard let rule = KeyRule(rawValue: trigger.rawValue) else { continue }
            menu.setAccessibilityLabel(L10n.format("%@ 输出的修饰键", rule.title))
            for item in menu.itemArray {
                guard let chord = ModifierChord(rawValue: item.tag) else { continue }
                let suffix = chord == trigger.defaultChord ? L10n.text("（默认）") : ""
                item.title = "\(chord.symbols)   \(chord.keyNames)\(suffix)"
            }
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
        let key = formLabel(rule.titleKey)
        key.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)

        let arrow = NSImageView(image: NSImage(systemSymbolName: "arrow.right", accessibilityDescription: nil)!)
        arrow.symbolConfiguration = .init(pointSize: 10, weight: .regular)
        arrow.contentTintColor = .secondaryLabelColor
        arrow.setAccessibilityElement(false)

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.identifier = NSUserInterfaceItemIdentifier(trigger.rawValue + "Chord")
        popup.widthAnchor.constraint(equalToConstant: 108).isActive = true
        // Keep the closed control compact. The menu spells out each modifier.
        let cell = popup.cell as? NSPopUpButtonCell
        cell?.usesItemFromMenu = false
        cell?.menuItem = NSMenuItem()
        let choices = [trigger.defaultChord] + ModifierChord.allCases.filter { $0 != trigger.defaultChord }
        for chord in choices {
            popup.addItem(withTitle: chord.symbols)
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

    private func ruleRow(_ rule: KeyRule, leading: [NSView]) -> NSStackView {
        let control = NSSwitch()
        control.identifier = NSUserInterfaceItemIdentifier(rule.rawValue)
        control.target = self
        control.action = #selector(toggleRule(_:))
        switches[rule] = control
        let row = NSStackView(views: leading + [control])
        row.alignment = .centerY
        row.spacing = 12
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
        return row
    }

    private func formLabel(_ title: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "")
        captions.append((label, title))
        label.alignment = .right
        label.widthAnchor.constraint(equalToConstant: 120).isActive = true
        return label
    }

    private func generalSetting(_ title: String, control: NSControl, details: [NSView]) -> NSView {
        let group = NSView()
        let label = formLabel(title)
        let controls = NSStackView(views: [control] + details)
        controls.orientation = .vertical
        controls.alignment = .leading
        controls.spacing = 6
        for child in [label, controls] {
            child.translatesAutoresizingMaskIntoConstraints = false
            group.addSubview(child)
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: group.leadingAnchor),
            label.firstBaselineAnchor.constraint(equalTo: control.firstBaselineAnchor),
            controls.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 12),
            controls.trailingAnchor.constraint(equalTo: group.trailingAnchor),
            controls.topAnchor.constraint(equalTo: group.topAnchor, constant: 4),
            controls.bottomAnchor.constraint(equalTo: group.bottomAnchor, constant: -4)
        ])
        for hint in details.compactMap({ $0 as? NSTextField }) {
            hint.widthAnchor.constraint(equalTo: controls.widthAnchor).isActive = true
        }
        return group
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
                let placeholder = target == nil ? L10n.text("选择输入源…") : L10n.text("已选输入源不可用")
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
                hint = L10n.text("请在系统设置的「键盘」中启用输入源。")
            } else if missingSources.contains(rule) {
                hint = L10n.text("请重新选择输入源，或在系统设置的「键盘」中启用原输入源。")
            }
        }
        sourceHint.stringValue = hint ?? ""
        sourceHint.isHidden = hint == nil
    }

    func render(rules: Set<KeyRule>, paused: Bool, issue: String?, needsAccess: Bool,
                login: SMAppService.Status, loginError: String?, showMenuBarIcon: Bool,
                showSettingsAtLaunch: Bool = false, canTryKeys: Bool = false, recovery: CapsRecoveryAction? = nil,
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
        accessLabel.stringValue = needsAccess ? L10n.text("未授权") : L10n.text("已授权")
        accessButton.isHidden = !needsAccess
        let note: String?
        var action: (title: String, selector: Selector)?
        if let issue {
            note = issue
            if let recovery { action = (recovery.title, #selector(retryCapsMapping)) }
        } else if paused {
            note = L10n.text("全部规则已暂停。")
            action = (L10n.text("恢复全部规则"), #selector(togglePause))
        } else if !hasActiveRules {
            note = L10n.text("开启一个组合键或输入法规则即可使用。")
            action = (L10n.text("选择组合键"), #selector(chooseRule))
        } else {
            note = nil
        }
        statusLabel.stringValue = note ?? ""
        statusButton.title = action?.title ?? ""
        statusButton.action = action?.selector
        statusButton.isHidden = action == nil
        statusRow.isHidden = note == nil
        testButton.isHidden = !canTryKeys || needsAccess || paused || !rules.contains(.caps)
        if testButton.isHidden { resetKeyTest() }
        menuBarCheckbox.state = showMenuBarIcon ? .on : .off
        backgroundActions.isHidden = showMenuBarIcon
        menuBarHint.isHidden = showMenuBarIcon
        pauseButton.isHidden = paused
        loginCheckbox.state = (login == .enabled || login == .requiresApproval) ? .on : .off
        showSettingsAtLaunchCheckbox.state = showSettingsAtLaunch ? .on : .off
        loginApprovalButton.isHidden = login != .requiresApproval
        loginErrorLabel.stringValue = loginError ?? ""
        loginErrorLabel.isHidden = loginError == nil

        resizeToFit()
    }

    private func resizeToFit() {
        guard let window else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        let statusHeight = statusRow.isHidden ? 0 : statusRow.frame.height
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

    @objc private func chooseRule() {
        selectPage(.chords)
        if let control = switches[.caps] {
            window?.makeFirstResponder(control)
            control.scrollToVisible(control.bounds)
        }
    }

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
        guard selectedPage == .chords, !testButton.isHidden else { return }
        if waitingForTest {
            resetKeyTest()
        } else {
            waitingForTest = true
            testButton.title = L10n.text("取消试键")
            testButton.setAccessibilityLabel(testButton.title)
            showTestHint(L10n.format("按住 Caps Lock，半秒内按下 %@。", trialPartner.title))
            onTryKeysChange?(true)
        }
        resizeToFit()
    }

    func didRecognizeTestChord() {
        guard waitingForTest else { return }
        resetKeyTest()
        showTestHint(L10n.format("已识别 %@ + %@", configuration[.caps].symbols, trialPartner.title))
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
        testButton.title = L10n.text("试键")
        testButton.setAccessibilityLabel(L10n.text("试按 Caps 组合键"))
        if waitingForTest {
            waitingForTest = false
            onTryKeysChange?(false)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        resetKeyTest()
        resizeToFit()
    }

    func windowWillClose(_ notification: Notification) { resetKeyTest() }

    @objc private func toggleLogin() { onLoginChange?(loginCheckbox.state == .on) }
    @objc private func toggleShowSettingsAtLaunch() { onShowSettingsAtLaunchChange?(showSettingsAtLaunchCheckbox.state == .on) }
    @objc private func toggleMenuBarIcon() { onMenuBarIconChange?(menuBarCheckbox.state == .on) }
    @objc private func togglePause() { onTogglePause?() }
    @objc private func requestAccess() { onAccess?() }
    @objc private func retryCapsMapping() { onRetry?() }
    @objc private func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
}
