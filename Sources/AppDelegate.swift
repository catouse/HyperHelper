import AppKit
import ApplicationServices
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let service = KeyboardService()
    private let preferences = RulePreferences()
    private var loginError: Error?
    private var statusItem: NSStatusItem?
    private let statusLine = NSMenuItem()
    private let statusSeparator = NSMenuItem.separator()
    private let settingsItem = NSMenuItem(title: "", action: #selector(openSettings), keyEquivalent: ",")
    private let quitItem = NSMenuItem(title: "", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    private let pauseItem = NSMenuItem()
    private let retryItem = NSMenuItem(title: "", action: #selector(retryCapsMapping), keyEquivalent: "")
    private var settings: SettingsWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        L10n.load()
        NotificationCenter.default.addObserver(self, selector: #selector(systemLanguageDidChange(_:)),
                                               name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        buildMenu()
        service.onStatusChange = { [weak self] in self?.render() }
        service.onInputSourcesChange = { [weak self] in self?.renderInputSources() }
        service.onTestChord = { [weak self] in self?.settings?.didRecognizeTestChord() }
        applyRules()
        let defaults = UserDefaults.standard
        let launchEvent = NSAppleEventManager.shared().currentAppleEvent
        if defaults.bool(forKey: "awaitingAccessSetup") {
            presentSettings(page: .general)
        } else if !preferences.paused, !preferences.rules.isEmpty,
                  !defaults.bool(forKey: "didShowAccessHelp"), !AXIsProcessTrusted() {
            defaults.set(true, forKey: "didShowAccessHelp")
            presentSettings(page: .general)
        } else if preferences.showSettingsAtLaunch
                    || (!preferences.showMenuBarIcon && (service.restorationIssue != nil || Self.isManualOpen(launchEvent))) {
            openSettings()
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
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        quitItem.target = NSApp
        menu.addItem(quitItem)
        updateMenuLanguage()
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
        service.update(rules: preferences.rules, paused: preferences.paused,
                       configuration: preferences.configuration, capsBindings: preferences.capsBindings)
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

    private func updateMenuLanguage() {
        settingsItem.title = L10n.text("设置…")
        quitItem.title = L10n.text("退出 HyperHelper")
    }

    @objc private func systemLanguageDidChange(_ notification: Notification) {
        guard L10n.language == .system else { return }
        let previous = L10n.resolvedLanguage
        L10n.load()
        if previous != L10n.resolvedLanguage { refreshLanguage() }
    }

    private func refreshLanguage() {
        updateMenuLanguage()
        settings?.relocalize()
        renderInputSources()
        render()
    }

    @objc private func openSettings() {
        presentSettings()
    }

    private func presentSettings(page: SettingsPage? = nil) {
        if settings == nil {
            let window = SettingsWindow()
            window.onLanguageChange = { [weak self] language in
                L10n.select(language)
                self?.refreshLanguage()
            }
            window.onTryKeysChange = { [weak self] in self?.service.setTestingChord($0) }
            window.onRetry = { [weak self] in self?.retryCapsMapping() }
            window.onInputSourceChange = { [weak self] rule, id in
                self?.service.bindInputSource(id, to: rule)
            }
            window.onBindingsChange = { [weak self] bindings in
                guard let self else { return }
                self.preferences.capsBindings = bindings
                self.applyRules()
            }
            window.onChordChange = { [weak self] trigger, chord in
                guard let self else { return }
                self.preferences.configuration[trigger] = chord
                self.applyRules()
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
            window.onShowSettingsAtLaunchChange = { [weak self] in self?.preferences.showSettingsAtLaunch = $0 }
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
        if let page { settings?.selectPage(page) }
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
            loginError = error
        }
        render()
    }

    private func render() {
        let rules = preferences.rules
        let paused = preferences.paused
        let hasAccess = AXIsProcessTrusted()
        let rulesNeedAccess = !paused && !rules.isEmpty && !hasAccess
        let settingsIssue = rulesNeedAccess ? service.restorationIssue : service.statusIssue
        let problem = settingsIssue ?? (rulesNeedAccess ? L10n.text("需要辅助功能权限") : nil)
        let state: String
        let image: NSImage?
        if let problem {
            state = problem
            image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: state)
        } else if paused || rules.isEmpty {
            state = paused ? L10n.text("已暂停") : L10n.text("当前没有可生效的规则")
            image = NSImage(systemSymbolName: "pause.circle", accessibilityDescription: state)
        } else {
            state = L10n.text("已启用")
            image = NSImage(named: "StatusIcon")
        }
        let description = "HyperHelper · \(state)"
        if let button = statusItem?.button {
            button.image = image
            button.image?.isTemplate = true
            button.toolTip = description
            button.setAccessibilityLabel(description)
        }
        pauseItem.title = paused ? L10n.text("恢复全部规则") : L10n.text("暂停全部规则")
        statusLine.title = state
        let recovery = service.capsRecoveryAction
        retryItem.title = recovery?.title ?? ""
        retryItem.isHidden = recovery == nil
        statusLine.isHidden = problem == nil && (paused || !rules.isEmpty)
        statusSeparator.isHidden = statusLine.isHidden
        let defaults = UserDefaults.standard
        let loginMessage = loginError.map { L10n.format("无法更新登录项。%@", $0.localizedDescription) }
        settings?.render(rules: rules, paused: paused, issue: settingsIssue,
                         needsAccess: !hasAccess, login: SMAppService.mainApp.status, loginError: loginMessage,
                         showMenuBarIcon: preferences.showMenuBarIcon, showSettingsAtLaunch: preferences.showSettingsAtLaunch,
                         canTryKeys: service.canTestChord,
                         recovery: recovery, configuration: preferences.configuration,
                         capsBindings: preferences.capsBindings)
        if settings != nil, hasAccess, defaults.bool(forKey: "awaitingAccessSetup") {
            defaults.removeObject(forKey: "awaitingAccessSetup")
        }
    }
}
