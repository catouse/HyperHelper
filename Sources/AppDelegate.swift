import AppKit
import ApplicationServices
import ServiceManagement

extension Set where Element == KeyRule {
    var effectiveRules: Self { contains(.caps) ? self : subtracting([.comma, .period]) }
}

final class RulePreferences {
    private let defaults: UserDefaults
    var rules: Set<KeyRule> {
        didSet {
            defaults.set(KeyRule.allCases.filter { !rules.contains($0) }.map(\.rawValue), forKey: "disabledRules")
        }
    }
    var paused: Bool {
        didSet { defaults.set(paused, forKey: "paused") }
    }
    var showMenuBarIcon: Bool {
        didSet { defaults.set(showMenuBarIcon, forKey: "showMenuBarIcon") }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let disabled = Set(defaults.stringArray(forKey: "disabledRules") ?? [])
        rules = Set(KeyRule.allCases.filter { !disabled.contains($0.rawValue) })
        paused = defaults.bool(forKey: "paused")
        showMenuBarIcon = defaults.object(forKey: "showMenuBarIcon") as? Bool ?? true
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let service = KeyboardService()
    private let preferences = RulePreferences()
    private var issue: String?
    private var loginError: String?
    private var statusItem: NSStatusItem?
    private let statusLine = NSMenuItem()
    private let statusSeparator = NSMenuItem.separator()
    private let pauseItem = NSMenuItem()
    private let retryItem = NSMenuItem(title: "", action: #selector(retryCapsMapping), keyEquivalent: "")
    private var settings: SettingsWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        service.onStatusChange = { [weak self] issue in
            self?.issue = issue
            self?.render()
        }
        service.onInputSourcesChange = { [weak self] in self?.renderInputSources() }
        service.onTestChord = { [weak self] in self?.settings?.didRecognizeTestChord() }
        applyRules()
        let defaults = UserDefaults.standard
        let launchEvent = NSAppleEventManager.shared().currentAppleEvent
        if !preferences.showMenuBarIcon && (service.restorationIssue != nil || Self.isManualOpen(launchEvent)) {
            openSettings()
        } else if !preferences.paused, !preferences.rules.effectiveRules.isEmpty {
            if !AXIsProcessTrusted(), !defaults.bool(forKey: "didShowAccessHelp") {
                defaults.set(true, forKey: "didShowAccessHelp")
                openSettings()
            } else if defaults.bool(forKey: "awaitingAccessSetup") {
                openSettings()
            }
        }
    }

    static func isManualOpen(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventClass == kCoreEventClass, event.eventID == kAEOpenApplication else { return false }
        let reason = event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        return reason != keyAELaunchedAsLogInItem && reason != keyAELaunchedAsServiceItem
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard statusItem != nil else { return }
        service.refresh()
        render()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        service.stop()
    }

    func menuWillOpen(_ menu: NSMenu) {
        service.refresh()
        render()
    }

    private func buildMenu() {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        retryItem.target = self
        menu.addItem(retryItem)
        menu.addItem(statusSeparator)
        pauseItem.target = self
        pauseItem.action = #selector(togglePause)
        menu.addItem(pauseItem)
        menu.addItem(withTitle: "设置…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 HyperHelper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.isVisible = preferences.showMenuBarIcon
        item.menu = menu
        statusItem = item
    }

    @objc private func togglePause() {
        preferences.paused.toggle()
        applyRules()
    }

    private func change(_ rule: KeyRule, enabled: Bool) {
        if enabled { preferences.rules.insert(rule) } else { preferences.rules.remove(rule) }
        applyRules()
    }

    private func applyRules() {
        service.update(rules: preferences.rules.effectiveRules, paused: preferences.paused)
        render()
    }

    @objc private func retryCapsMapping() {
        service.refresh(reconnectCaps: service.capsRecoveryAction == .repair)
    }

    private func renderInputSources() {
        let sources = service.inputSources
        settings?.renderInputSources(sources.options, leftID: sources.targetID(for: .leftCommand),
                                     rightID: sources.targetID(for: .rightCommand))
    }

    @objc private func openSettings() {
        if settings == nil {
            let window = SettingsWindow()
            window.onTryKeysChange = { [weak self] in self?.service.setTestingChord($0) }
            window.onRetry = { [weak self] in self?.retryCapsMapping() }
            window.onInputSourceChange = { [weak self] rule, id in
                self?.service.bindInputSource(id, to: rule)
            }
            window.onRuleChange = { [weak self] in self?.change($0, enabled: $1) }
            window.onMenuBarIconChange = { [weak self] visible in
                guard let self else { return }
                self.preferences.showMenuBarIcon = visible
                self.statusItem?.isVisible = visible
                self.render()
            }
            window.onTogglePause = { [weak self] in self?.togglePause() }
            window.onLoginChange = { [weak self] in self?.changeLogin(enabled: $0) }
            window.onAccess = { [weak self] in
                UserDefaults.standard.set(true, forKey: "awaitingAccessSetup")
                self?.service.requestAccess()
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
            settings = window
            renderInputSources()
        }
        service.refresh()
        render()
        NSApp.activate(ignoringOtherApps: true)
        settings?.showWindow(nil)
        settings?.window?.makeKeyAndOrderFront(nil)
    }

    private func changeLogin(enabled: Bool) {
        loginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginError = "无法更新登录项。\(error.localizedDescription)"
        }
        render()
    }

    private func render() {
        let rules = preferences.rules.effectiveRules
        let paused = preferences.paused
        let needsAccess = !paused && !rules.isEmpty && !AXIsProcessTrusted()
        let problem = service.restorationIssue ?? (needsAccess ? "需要辅助功能权限" : issue)
        let state: String
        let image: NSImage?
        if let problem {
            state = problem
            image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: state)
        } else if paused || rules.isEmpty {
            state = paused ? "已暂停" : "当前没有可生效的规则"
            image = NSImage(systemSymbolName: "pause.circle", accessibilityDescription: state)
        } else {
            state = "已启用"
            image = NSImage(named: "StatusIcon")
        }
        let description = "HyperHelper · \(state)"
        if let button = statusItem?.button {
            button.image = image
            button.image?.isTemplate = true
            button.toolTip = description
            button.setAccessibilityLabel(description)
        }
        pauseItem.title = paused ? "恢复全部规则" : "暂停全部规则"
        statusLine.title = state
        let recovery = service.capsRecoveryAction
        retryItem.title = recovery?.rawValue ?? ""
        retryItem.isHidden = recovery == nil
        statusLine.isHidden = problem == nil && (paused || !rules.isEmpty)
        statusSeparator.isHidden = statusLine.isHidden
        let defaults = UserDefaults.standard
        let accessJustGranted = settings != nil && defaults.bool(forKey: "awaitingAccessSetup")
            && !paused && !rules.isEmpty && !needsAccess
        settings?.render(rules: preferences.rules, paused: paused, issue: problem,
                         needsAccess: needsAccess, login: SMAppService.mainApp.status, loginError: loginError,
                         showMenuBarIcon: preferences.showMenuBarIcon, canTryKeys: service.canTestChord,
                         recovery: recovery, accessJustGranted: accessJustGranted)
        if accessJustGranted { defaults.removeObject(forKey: "awaitingAccessSetup") }
    }
}
