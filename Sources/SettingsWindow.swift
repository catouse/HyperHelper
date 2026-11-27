import AppKit
import ServiceManagement

private extension KeyRule {
    var title: String {
        switch self {
        case .caps:         return "Caps Lock 组合 → ⇧⌃⌥⌘"
        case .tab:          return "Tab 组合 → ⌃⌥⌘"
        case .rightControl: return "右 Control 组合 → ⌃⇧⌘"
        case .leftCommand:  return "短按左 Command → 英文输入法"
        case .rightCommand: return "短按右 Command → 中文输入法"
        case .comma:        return "Hyper + 逗号 → F13"
        case .period:       return "屏蔽 Hyper + 句号"
        }
    }

    var help: String? {
        switch self {
        case .caps: return "单独短按发送 Control + 空格，单独长按切换大写锁定。"
        case .tab: return "单独使用时保留 Tab 和长按重复。"
        case .rightControl: return "单独使用时保留右 Control。"
        default: return nil
        }
    }
}

final class SettingsWindow: NSWindowController {
    var onRuleChange: ((KeyRule, Bool) -> Void)?
    var onMenuBarIconChange: ((Bool) -> Void)?
    var onTogglePause: (() -> Void)?
    var onLoginChange: ((Bool) -> Void)?
    var onAccess: (() -> Void)?

    private let body = NSStackView()
    private var switches: [KeyRule: NSSwitch] = [:]
    private let loginSwitch = NSSwitch()
    private let menuBarSwitch = NSSwitch()
    private let backgroundActions = NSStackView()
    private let pauseButton = NSButton(title: "暂停全部规则", target: nil, action: nil)
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let accessButton = NSButton(title: "前往辅助功能设置…", target: nil, action: nil)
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
        for rule in KeyRule.allCases {
            let control = NSSwitch()
            switches[rule] = control
            control.target = self
            control.action = #selector(toggleRule(_:))
            let row = switchRow(title: rule.title, control: control)
            row.toolTip = rule.help
            control.setAccessibilityHelp(rule.help)
            addRow(row)
            if rule == KeyRule.allCases.last { body.setCustomSpacing(14, after: row) }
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

    func render(rules: Set<KeyRule>, paused: Bool, issue: String?, needsAccess: Bool,
                login: SMAppService.Status, loginError: String?, showMenuBarIcon: Bool) {
        for (rule, control) in switches {
            control.state = rules.contains(rule) ? .on : .off
        }
        let note = paused ? "全部规则已暂停。" : (rules.isEmpty ? nil : issue)
        statusLabel.stringValue = note ?? ""
        statusLabel.isHidden = note == nil
        accessButton.isHidden = !needsAccess
        menuBarSwitch.state = showMenuBarIcon ? .on : .off
        backgroundActions.isHidden = showMenuBarIcon
        pauseButton.title = paused ? "恢复全部规则" : "暂停全部规则"
        loginSwitch.state = (login == .enabled || login == .requiresApproval) ? .on : .off
        loginApprovalButton.isHidden = login != .requiresApproval
        loginErrorLabel.stringValue = loginError ?? ""
        loginErrorLabel.isHidden = loginError == nil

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

    @objc private func toggleLogin() { onLoginChange?(loginSwitch.state == .on) }
    @objc private func toggleMenuBarIcon() { onMenuBarIconChange?(menuBarSwitch.state == .on) }
    @objc private func togglePause() { onTogglePause?() }
    @objc private func requestAccess() { onAccess?() }
    @objc private func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
}
