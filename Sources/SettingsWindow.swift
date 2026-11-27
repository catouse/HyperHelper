import AppKit
import ServiceManagement

private extension KeyRule {
    var title: String {
        switch self {
        case .caps:         return "Caps Lock 组合 → ⇧⌃⌥⌘"
        case .tab:          return "Tab 组合 → ⌃⌥⌘"
        case .rightControl: return "右 Control 组合 → ⌃⇧⌘"
        case .leftCommand:  return "短按左 Command"
        case .rightCommand: return "短按右 Command"
        case .comma:        return "Caps + 逗号 → F13"
        case .period:       return "屏蔽 Caps + 句号"
        }
    }

    var help: String? {
        switch self {
        case .caps: return "单独按住满半秒切换大写锁定；不到一秒松开还会发送 Control + 空格。"
        case .tab: return "单独使用时保留 Tab 和长按重复。"
        case .rightControl: return "单独使用时保留右 Control。"
        default: return nil
        }
    }
}

final class SettingsWindow: NSWindowController, NSWindowDelegate {
    var onRuleChange: ((KeyRule, Bool) -> Void)?
    var onMenuBarIconChange: ((Bool) -> Void)?
    var onTogglePause: (() -> Void)?
    var onLoginChange: ((Bool) -> Void)?
    var onAccess: (() -> Void)?
    var onRetry: (() -> Void)?
    var onTryKeysChange: ((Bool) -> Void)?
    var onInputSourceChange: ((KeyRule, String) -> Void)?

    private let body = NSStackView()
    private var switches: [KeyRule: NSSwitch] = [:]
    private var sourceMenus: [KeyRule: NSPopUpButton] = [:]
    private let loginSwitch = NSSwitch()
    private let menuBarSwitch = NSSwitch()
    private let backgroundActions = NSStackView()
    private let pauseButton = NSButton(title: "暂停全部规则", target: nil, action: nil)
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let accessButton = NSButton(title: "前往辅助功能设置…", target: nil, action: nil)
    private let retryButton = NSButton(title: "重试恢复 Caps Lock", target: nil, action: nil)
    private let testButton = NSButton(title: "试键", target: nil, action: nil)
    private let testHint = NSTextField(wrappingLabelWithString: "")
    private var waitingForTest = false
    private var neededAccess = false
    private var justGrantedAccess = false
    private let loginErrorLabel = NSTextField(wrappingLabelWithString: "")
    private let loginApprovalButton = NSButton(title: "在系统设置中允许登录时启动…", target: nil, action: nil)
    private let width: CGFloat = 420

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 380),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "HyperHelper 设置"
        window.isReleasedWhenClosed = false
        window.delegate = self

        let content = NSView()
        window.contentView = content
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 8
        body.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(body)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            body.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            body.topAnchor.constraint(equalTo: content.topAnchor, constant: 18)
        ])

        statusLabel.textColor = .secondaryLabelColor
        addRow(statusLabel)
        accessButton.target = self
        accessButton.action = #selector(requestAccess)
        body.addArrangedSubview(accessButton)
        retryButton.target = self
        retryButton.action = #selector(retryRestore)
        body.addArrangedSubview(retryButton)
        testButton.target = self
        testButton.action = #selector(toggleKeyTest)
        testButton.setAccessibilityLabel("试按 Caps 组合键")
        testHint.isHidden = true
        for rule in [KeyRule.caps, .comma, .period, .tab, .rightControl, .leftCommand, .rightCommand] {
            let control = NSSwitch()
            switches[rule] = control
            control.target = self
            control.action = #selector(toggleRule(_:))
            let row = switchRow(title: rule.title, control: control)
            if rule == .caps {
                row.insertArrangedSubview(testButton, at: 2)
            } else if rule == .comma || rule == .period {
                row.edgeInsets.left = 16
            } else if rule == .leftCommand || rule == .rightCommand {
                let popup = NSPopUpButton(frame: .zero, pullsDown: false)
                popup.target = self
                popup.action = #selector(selectInputSource(_:))
                popup.setAccessibilityLabel(rule == .leftCommand ? "左 Command 输入源" : "右 Command 输入源")
                popup.menu?.autoenablesItems = false
                popup.widthAnchor.constraint(lessThanOrEqualToConstant: 164).isActive = true
                popup.lineBreakMode = .byTruncatingTail
                sourceMenus[rule] = popup
                row.insertArrangedSubview(popup, at: 2)
            }
            row.toolTip = rule.help
            control.setAccessibilityHelp(rule.help)
            addRow(row)
            if rule == .caps { addRow(testHint) }
            if rule == .rightCommand { body.setCustomSpacing(14, after: row) }
        }

        let separator = NSBox()
        separator.boxType = .separator
        addRow(separator)
        body.setCustomSpacing(14, after: separator)
        menuBarSwitch.target = self
        menuBarSwitch.action = #selector(toggleMenuBarIcon)
        let menuBarRow = switchRow(title: "显示菜单栏图标", control: menuBarSwitch)
        menuBarRow.toolTip = "隐藏后，再次打开 HyperHelper 即可进入设置。"
        menuBarSwitch.setAccessibilityHelp(menuBarRow.toolTip)
        addRow(menuBarRow)
        loginSwitch.target = self
        loginSwitch.action = #selector(toggleLogin)
        addRow(switchRow(title: "登录时自动启动", control: loginSwitch))
        loginApprovalButton.target = self
        loginApprovalButton.action = #selector(openLoginSettings)
        body.addArrangedSubview(loginApprovalButton)
        loginErrorLabel.textColor = .secondaryLabelColor
        addRow(loginErrorLabel)

        pauseButton.target = self
        pauseButton.action = #selector(togglePause)
        backgroundActions.addArrangedSubview(pauseButton)
        backgroundActions.addArrangedSubview(NSButton(title: "退出 HyperHelper", target: NSApp,
                                                     action: #selector(NSApplication.terminate(_:))))
        body.addArrangedSubview(backgroundActions)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func addRow(_ view: NSView) {
        body.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }

    private func switchRow(title: String, control: NSSwitch) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.lineBreakMode = .byTruncatingTail
        control.setAccessibilityLabel(title)
        let row = NSStackView(views: [label, NSView(), control])
        row.orientation = .horizontal
        row.distribution = .fill
        row.alignment = .centerY
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 27).isActive = true
        return row
    }

    func renderInputSources(_ options: [InputSourceOption], leftID: String?, rightID: String?) {
        for (rule, popup) in sourceMenus {
            let target = rule == .leftCommand ? leftID : rightID
            popup.removeAllItems()
            for option in options {
                // NSPopUpButton drops duplicate titles when adding by title.
                let item = NSMenuItem(title: option.name, action: nil, keyEquivalent: "")
                item.representedObject = option.id
                popup.menu?.addItem(item)
            }
            if let target, let item = popup.itemArray.first(where: { $0.representedObject as? String == target }) {
                popup.select(item)
            } else {
                let placeholder = target == nil ? "选择输入源…" : "已选输入源不可用"
                let item = NSMenuItem(title: placeholder, action: nil, keyEquivalent: "")
                item.toolTip = target
                item.isEnabled = false
                popup.menu?.insertItem(item, at: 0)
                popup.select(item)
            }
            popup.isEnabled = switches[rule]?.state == .on && !options.isEmpty
        }
    }

    func render(rules: Set<KeyRule>, paused: Bool, issue: String?, needsAccess: Bool,
                login: SMAppService.Status, loginError: String?, showMenuBarIcon: Bool,
                canTryKeys: Bool = false, canRetry: Bool = false, accessJustGranted: Bool = false) {
        for (rule, control) in switches {
            control.state = rules.contains(rule) ? .on : .off
            if rule == .comma || rule == .period { control.isEnabled = rules.contains(.caps) }
            if let popup = sourceMenus[rule] {
                popup.isEnabled = rules.contains(rule) && popup.itemArray.contains { $0.isEnabled }
            }
        }
        let hasActiveRules = !rules.effectiveRules.isEmpty
        if needsAccess || paused || !hasActiveRules { justGrantedAccess = false }
        if (neededAccess || accessJustGranted) && !needsAccess && !paused && hasActiveRules && issue == nil {
            justGrantedAccess = true
        }
        neededAccess = needsAccess
        let note: String?
        if canRetry, let issue {
            note = issue
        } else if needsAccess {
            note = "HyperHelper 需要辅助功能权限来转换本机组合键。在系统设置中允许 HyperHelper，然后返回此窗口。"
        } else if let issue { note = issue }
        else if paused { note = "全部规则已暂停。" }
        else { note = justGrantedAccess ? "辅助功能权限已生效。" : nil }
        statusLabel.stringValue = note ?? ""
        statusLabel.isHidden = note == nil
        accessButton.isHidden = !needsAccess
        retryButton.isHidden = !canRetry
        testButton.isHidden = !canTryKeys || needsAccess || paused || !rules.contains(.caps)
        if testButton.isHidden { resetKeyTest() }
        menuBarSwitch.state = showMenuBarIcon ? .on : .off
        backgroundActions.isHidden = showMenuBarIcon
        pauseButton.title = paused ? "恢复全部规则" : "暂停全部规则"
        loginSwitch.state = (login == .enabled || login == .requiresApproval) ? .on : .off
        loginApprovalButton.isHidden = login != .requiresApproval
        loginErrorLabel.stringValue = loginError ?? ""
        loginErrorLabel.isHidden = loginError == nil

        resizeToFit()
    }

    private func resizeToFit() {
        guard let window else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        let size = NSSize(width: width, height: ceil(body.fittingSize.height) + 38)
        let height = window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).height
        var frame = window.frame
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        if frame != window.frame { window.setFrame(frame, display: true) }
    }

    @objc private func toggleRule(_ sender: NSSwitch) {
        guard let rule = switches.first(where: { $0.value === sender })?.key else { return }
        onRuleChange?(rule, sender.state == .on)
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
            showTestHint("按住 Caps Lock，半秒内按下 J。")
            onTryKeysChange?(true)
        }
        resizeToFit()
    }

    func didRecognizeTestChord() {
        guard waitingForTest else { return }
        resetKeyTest()
        showTestHint("已识别 ⇧⌃⌥⌘ + J")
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
    @objc private func retryRestore() { onRetry?() }
    @objc private func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
}
