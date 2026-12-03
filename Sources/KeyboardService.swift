import AppKit
import Carbon
import CoreGraphics

// Quartz publishes both a family flag (Command) and device flags (left/right Command).
// Keep unrelated flags such as Fn, numeric keypad and Caps Lock intact.
struct EventModifiers {
    private static let families: [(CGEventFlags, KeyModifiers, KeyModifiers)] = [
        (.maskCommand, .leftCommand, .rightCommand), (.maskControl, .leftControl, .rightControl),
        (.maskAlternate, .leftOption, .rightOption), (.maskShift, .leftShift, .rightShift)
    ]

    static func read(_ flags: CGEventFlags, previous: KeyModifiers,
                     changed: UInt16? = nil) -> KeyModifiers {
        var sides = KeyModifiers(rawValue: flags.rawValue & KeyModifiers.all.rawValue)
        for (family, left, right) in families where flags.contains(family) {
            let pair = left.union(right)
            if !sides.intersection(pair).isEmpty { continue }
            // Events from some devices and from other software have only family flags.
            var inferred = previous.intersection(pair)
            if let changed {
                let key = KeyModifiers.forKey(changed)
                if !key.intersection(pair).isEmpty { inferred.formSymmetricDifference(key) }
            }
            sides.formUnion(inferred.isEmpty ? left : inferred)
        }
        return sides
    }

    static func writing(_ sides: KeyModifiers, to flags: CGEventFlags) -> CGEventFlags {
        var raw = flags.rawValue & ~KeyModifiers.all.rawValue
        for (family, left, right) in families {
            raw &= ~family.rawValue
            if !sides.intersection(left.union(right)).isEmpty { raw |= family.rawValue }
        }
        return CGEventFlags(rawValue: raw | sides.rawValue)
    }
}

struct CapsChordTrial {
    enum Result { case pass, recognized, consume }

    var waiting = false
    var partner: CapsTrialPartner = .j
    private(set) var consumedKeys = Set<UInt16>()

    mutating func handle(_ input: KeyInput, capsChord: Bool, outputs: [KeyOutput],
                         expectedModifiers: KeyModifiers = ChordTrigger.caps.defaultChord.keyModifiers(for: .caps)) -> Result {
        guard case let .key(code, down, repeating) = input else { return .pass }
        if !down { return consumedKeys.remove(code) != nil ? .consume : .pass }
        if repeating { return consumedKeys.contains(code) ? .consume : .pass }
        // A fresh down can also follow a missed up.
        consumedKeys.remove(code)
        guard waiting, code == partner.code, capsChord, outputs.contains(.forward(expectedModifiers)) else { return .pass }
        consumedKeys.insert(code)
        waiting = false
        return .recognized
    }
}

final class KeyboardService {
    var onStatusChange: (() -> Void)?
    var onInputSourcesChange: (() -> Void)?
    var onTestChord: (() -> Void)?
    let inputSources = InputSources()
    private let engine = KeyEngine()
    private let caps = CapsMapping()
    private let source = CGEventSource(stateID: .privateState)
    // Do not feed our own timer and cleanup events back into the state machine.
    private let eventTag = Int64.random(in: 1...Int64.max)
    private var rules: Set<KeyRule> = []
    private var paused = true
    private var suspended = false
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var timer: Timer?
    private var scheduledTime: TimeInterval?
    private var lastEventTime: TimeInterval = 0
    private var physical: KeyModifiers = []
    private var inputSourceFailure: KeyRule?
    private var startupIssueKey: String?
    private var trial = CapsChordTrial()
    private var lastFlags: CGEventFlags = []
    private var observingSecureInput = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    var restorationIssue: String? { caps.restorationIssue }
    var statusIssue: String? {
        if let issue = caps.restorationIssue { return issue }
        if let startupIssueKey { return L10n.text(startupIssueKey) }
        guard tap != nil else { return nil }
        return Self.captureIssue(capsIssue: rules.contains(.caps) ? caps.issue : nil,
                                 secureInput: observingSecureInput, inputSourceFailure: inputSourceFailure)
    }
    var capsRecoveryAction: CapsRecoveryAction? { caps.recoveryAction }
    var canTestChord: Bool { tap != nil && caps.proxyKeyCode != nil && !observingSecureInput }

    init() {
        caps.onDeviceRemoval = { [weak self] in self?.cancelGestures(resync: true) }
        caps.onChange = { [weak self] in
            guard let self, self.tap != nil else { return }
            self.cancelGestures()
            self.onStatusChange?()
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification) { $0.suspend() }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.suspend() }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.resume() }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.resume() }
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { $0.checkSecureInput() }
        observe(DistributedNotificationCenter.default(),
                Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String)) { service in
            service.inputSources.refresh()
            service.inputSourcesDidChange()
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ action: @escaping (KeyboardService) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            if let self { action(self) }
        }
        observers.append((center, token))
    }

    func update(rules: Set<KeyRule>, paused: Bool, configuration: RuleConfiguration, capsBindings: [CapsBinding]) {
        let bindingsChanged = capsBindings != engine.capsBindings
        if self.rules != rules || self.paused != paused || configuration != engine.configuration || bindingsChanged {
            cancelGestures()
        }
        if bindingsChanged { engine.capsBindings = capsBindings }
        if configuration != engine.configuration {
            engine.configuration = configuration
        }
        self.rules = rules
        if let inputSourceFailure, !rules.contains(inputSourceFailure) { self.inputSourceFailure = nil }
        self.paused = paused
        engine.enabled = rules
        refresh()
    }

    func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        refresh()
    }

    func setTestingChord(_ enabled: Bool) {
        if enabled { trial.partner = CapsTrialPartner.preferred(for: engine.capsBindings) }
        trial.waiting = enabled && canTestChord
    }

    func bindInputSource(_ id: String, to rule: KeyRule) {
        inputSources.bind(id, to: rule)
        inputSourcesDidChange(rule)
    }

    private func inputSourcesDidChange(_ rule: KeyRule? = nil) {
        onInputSourcesChange?()
        if inputSourceFailure != nil, rule == nil || rule == inputSourceFailure {
            inputSourceFailure = nil
            if tap != nil { onStatusChange?() }
        }
    }

    func refresh(reconnectCaps: Bool = false) {
        startupIssueKey = nil
        guard !paused, !rules.isEmpty, !suspended else {
            stopCapture()
            onStatusChange?()
            return
        }
        guard AXIsProcessTrusted() else {
            stopCapture()
            startupIssueKey = "需要辅助功能权限"
            onStatusChange?()
            return
        }
        if tap == nil {
            guard installTap() else {
                caps.stop()
                startupIssueKey = "无法接入键盘事件，请检查辅助功能授权后重试"
                onStatusChange?()
                return
            }
            physical = EventModifiers.read(CGEventSource.flagsState(.hidSystemState), previous: [])
        }
        engine.repeatDelay = NSEvent.keyRepeatDelay
        engine.repeatInterval = NSEvent.keyRepeatInterval
        if rules.contains(.caps) { caps.start(reconnect: reconnectCaps) } else { caps.stop() }
        checkSecureInput()
        onStatusChange?()
    }

    func stop() {
        paused = true
        stopCapture()
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
    }

    private func suspend() {
        suspended = true
        startupIssueKey = nil
        stopCapture()
        onStatusChange?()
    }

    private func resume() {
        suspended = false
        refresh()
    }

    static func captureIssue(capsIssue: String?, secureInput: Bool, inputSourceFailure: KeyRule?) -> String? {
        if let capsIssue { return capsIssue }
        if secureInput { return L10n.text("安全输入期间，按键规则暂时停用。退出安全输入后会自动恢复。") }
        guard let inputSourceFailure else { return nil }
        return inputSourceFailure == .leftCommand ? L10n.text("无法切换输入源，请在设置中确认左 Command 的目标。")
            : L10n.text("无法切换输入源，请在设置中确认右 Command 的目标。")
    }

    private func stopCapture() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        cancelGestures()
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        runLoopSource = nil
        caps.stop()
        physical = []
        trial = CapsChordTrial()
    }

    private func checkSecureInput() {
        let secure = IsSecureEventInputEnabled()
        guard secure != observingSecureInput else { return }
        observingSecureInput = secure
        cancelGestures(resync: true)
        if tap != nil { onStatusChange?() }
    }

    private static let pointerDown: Set<CGEventType> = [
        .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel
    ]
    private static let mask: CGEventMask = {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown,
                                    .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp,
                                    .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        return types.reduce(0) { $0 | (CGEventMask(1) << $1.rawValue) }
    }()

    private func installTap() -> Bool {
        let callback: CGEventTapCallBack = { proxy, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            return Unmanaged<KeyboardService>.fromOpaque(context).takeUnretainedValue()
                .receive(event, type: type, proxy: proxy)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: Self.mask,
                                           callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            return false
        }
        tap = port
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    private func receive(_ event: CGEvent, type: CGEventType, proxy: CGEventTapProxy) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancelGestures(resync: true)
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == eventTag { return Unmanaged.passUnretained(event) }
        checkSecureInput()
        if observingSecureInput { return Unmanaged.passUnretained(event) }

        let now = TimeInterval(event.timestamp) / 1_000_000_000
        let keyboard = type == .keyDown || type == .keyUp || type == .flagsChanged
        let code = keyboard ? UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)) : 0
        let normalized = code == caps.proxyKeyCode ? KeyEngine.capsProxy : code
        // A secure field can hide a release entirely. If hardware is already ahead
        // of this queued event, its current key state cannot invalidate this chord.
        if now - lastEventTime > 0.10 {
            let vanished = engine.activeTriggerCodes.contains { trigger in
                guard !keyboard || trigger != normalized else { return false }
                guard !isPhysicallyDown(trigger) else { return false }
                let release: CGEventType = KeyModifiers.forKey(trigger).isEmpty ? .keyUp : .flagsChanged
                let elapsed = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: release)
                return ProcessInfo.processInfo.systemUptime - elapsed < now - 0.01
            }
            if vanished { cancelGestures(resync: true) }
        }
        lastEventTime = now
        let flags = event.flags
        physical = EventModifiers.read(flags, previous: physical, changed: type == .flagsChanged ? code : nil)
        lastFlags = flags
        // A function-key placeholder may carry the Fn flag without the physical Fn key.
        if normalized == KeyEngine.capsProxy, lastFlags.contains(.maskSecondaryFn),
           !CGEventSource.keyState(.hidSystemState, key: 63) {
            lastFlags.remove(.maskSecondaryFn)
        }
        let input: KeyInput
        if keyboard {
            if type == .flagsChanged && KeyModifiers.forKey(code).isEmpty {
                // Caps Lock and Fn report a toggled flag; pass through their actual flags.
                input = .pointer(engages: true)
            } else {
                let down = type == .flagsChanged ? physical.contains(KeyModifiers.forKey(code)) : type == .keyDown
                input = .key(normalized, down: down, repeating: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
            }
        } else {
            input = .pointer(engages: Self.pointerDown.contains(type))
        }
        let outputs = engine.handle(input, physical: physical, at: now)
        let testResult = trial.waiting || !trial.consumedKeys.isEmpty
            ? trial.handle(input, capsChord: engine.isCapsChord, outputs: outputs,
                           expectedModifiers: engine.configuration[.caps].keyModifiers(for: .caps)) : .pass
        let forward = deliver(outputs, original: testResult == .pass ? event : nil, proxy: proxy)
        schedule()
        if testResult == .recognized { onTestChord?() }
        return forward ? Unmanaged.passUnretained(event) : nil
    }

    private func isPhysicallyDown(_ trigger: UInt16) -> Bool {
        let code = trigger == KeyEngine.capsProxy ? caps.proxyKeyCode : trigger
        guard let code else { return false }
        return CGEventSource.keyState(.hidSystemState, key: code)
    }

    private func cancelGestures(resync: Bool = false) {
        timer?.invalidate()
        timer = nil
        scheduledTime = nil
        if resync && !engine.activeTriggerCodes.isEmpty {
            physical = EventModifiers.read(CGEventSource.flagsState(.hidSystemState), previous: physical)
            deliver(engine.reset(physical: physical))
        } else {
            deliver(engine.reset())
        }
    }

    private func schedule() {
        let next = engine.nextDeadline
        if next == scheduledTime { return }
        timer?.invalidate()
        timer = nil
        scheduledTime = next
        guard let next else { return }
        let delay = max(0, next - ProcessInfo.processInfo.systemUptime)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.scheduledTime = nil
            self.checkSecureInput()
            guard !self.observingSecureInput else { return }
            if self.engine.activeTriggerCodes.contains(where: { !self.isPhysicallyDown($0) }) {
                // Never repeat a held Tab after its keyboard disappeared. A physical
                // key-up already waiting in this run loop must still finish a tap.
                self.timer = nil
                return
            }
            self.deliver(self.engine.advance(to: ProcessInfo.processInfo.systemUptime))
            self.schedule()
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @discardableResult
    private func deliver(_ outputs: [KeyOutput], original: CGEvent? = nil, proxy: CGEventTapProxy? = nil) -> Bool {
        var forward = false
        for output in outputs {
            switch output {
            case .forward(let modifiers):
                if let original {
                    if modifiers != physical {
                        original.flags = EventModifiers.writing(modifiers, to: original.flags)
                    }
                    forward = true
                }
            case .modifier(let code, let modifiers):
                post(code: code, down: modifiers.contains(KeyModifiers.forKey(code)), repeatKey: false,
                     modifier: true, sides: modifiers, proxy: proxy)
            case .mappedKey(let code, let down, let repeating):
                post(code: code, down: down, repeatKey: repeating, modifier: false, sides: [], bare: true, proxy: proxy)
            case .key(let code, let down, let repeating, let modifiers):
                post(code: code, down: down, repeatKey: repeating, modifier: false, sides: modifiers, proxy: proxy)
            case .toggleCapsLock:
                caps.toggleLock()
            case .selectInputSource(let rule):
                if !inputSources.select(for: rule) {
                    if inputSourceFailure != rule {
                        inputSourceFailure = rule
                        onStatusChange?()
                    }
                } else if inputSourceFailure == rule {
                    inputSourceFailure = nil
                    onStatusChange?()
                }
            }
        }
        return forward
    }

    private func post(code: UInt16, down: Bool, repeatKey: Bool, modifier: Bool,
                      sides: KeyModifiers, bare: Bool = false, proxy: CGEventTapProxy?) {
        guard let event = Self.keyboardEvent(source: source, code: code, down: down, repeatKey: repeatKey,
                                             modifier: modifier, sides: sides, base: lastFlags, tag: eventTag, bare: bare)
        else { return }
        if let proxy { event.tapPostEvent(proxy) } else { event.post(tap: .cgSessionEventTap) }
    }

    static func keyboardEvent(source: CGEventSource?, code: UInt16, down: Bool, repeatKey: Bool,
                              modifier: Bool, sides: KeyModifiers, base: CGEventFlags, tag: Int64, bare: Bool = false) -> CGEvent? {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return nil }
        if modifier { event.type = .flagsChanged }
        let baseFlags: CGEventFlags = bare ? [] : base.intersection([.maskAlphaShift, .maskSecondaryFn])
        event.flags = EventModifiers.writing(sides, to: baseFlags)
        event.setIntegerValueField(.keyboardEventAutorepeat, value: repeatKey ? 1 : 0)
        event.setIntegerValueField(.eventSourceUserData, value: tag)
        return event
    }
}
