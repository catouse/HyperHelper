import Foundation

enum KeyRule: String, CaseIterable {
    case caps, tab, rightControl, leftCommand, rightCommand
}

// These are the device-dependent NX modifier bits carried in CGEventFlags.
struct KeyModifiers: OptionSet {
    let rawValue: UInt64
    static let leftControl = Self(rawValue: 0x0001)
    static let leftShift = Self(rawValue: 0x0002)
    static let rightShift = Self(rawValue: 0x0004)
    static let leftCommand = Self(rawValue: 0x0008)
    static let rightCommand = Self(rawValue: 0x0010)
    static let leftOption = Self(rawValue: 0x0020)
    static let rightOption = Self(rawValue: 0x0040)
    static let rightControl = Self(rawValue: 0x2000)
    static let all: Self = [.leftControl, .leftShift, .rightShift, .leftCommand,
                            .rightCommand, .leftOption, .rightOption, .rightControl]

    static func forKey(_ code: UInt16) -> Self {
        switch code {
        case 54: .rightCommand
        case 55: .leftCommand
        case 56: .leftShift
        case 58: .leftOption
        case 59: .leftControl
        case 60: .rightShift
        case 61: .rightOption
        case 62: .rightControl
        default: []
        }
    }
}

enum KeyInput {
    case key(UInt16, down: Bool, repeating: Bool)
    case pointer(engages: Bool)
}

enum KeyOutput: Equatable {
    case forward(KeyModifiers)
    case key(UInt16, down: Bool, repeating: Bool, modifiers: KeyModifiers)
    case mappedKey(UInt16, down: Bool, repeating: Bool)
    case modifier(UInt16, modifiers: KeyModifiers)
    case toggleCapsLock
    case selectInputSource(KeyRule)
}

final class KeyEngine {
    // Only the HID adapter's chosen placeholder is translated to this value.
    static let capsProxy = UInt16.max
    private static let tab: UInt16 = 48, space: UInt16 = 49
    private static let modifierCodes: [UInt16] = [59, 62, 58, 61, 56, 60, 55, 54]

    var enabled = Set(KeyRule.allCases)
    var capsBindings = CapsBinding.presets() {
        didSet { bindingIndex = Self.bindingIndex(for: capsBindings) }
    }
    private var bindingIndex = KeyEngine.bindingIndex(for: CapsBinding.presets())

    private static func bindingIndex(for bindings: [CapsBinding]) -> [UInt16: CapsAction] {
        Dictionary(uniqueKeysWithValues: CapsBinding.validated(bindings)
            .filter(\.enabled).map { ($0.source, $0.action) })
    }

    var configuration = RuleConfiguration() {
        didSet { chordOutputs = Self.chordOutputs(for: configuration) }
    }
    private var chordOutputs = KeyEngine.chordOutputs(for: RuleConfiguration())

    private static func chordOutputs(for configuration: RuleConfiguration) -> [UInt16: KeyModifiers] {
        [capsProxy: configuration[.caps].keyModifiers(for: .caps),
         tab: configuration[.tab].keyModifiers(for: .tab),
         62: configuration[.rightControl].keyModifiers(for: .rightControl)]
    }

    var repeatDelay: TimeInterval = 0.5
    var repeatInterval: TimeInterval = 1.0 / 12

    private enum Phase { case pending, chord, held }
    private struct Press {
        var phase = Phase.pending
        var alone = true
        let started: TimeInterval
        let chordOutput: KeyModifiers
    }

    private var presses: [UInt16: Press] = [:]
    private var capturedBindings: [UInt16: CapsAction] = [:]
    private var discardedSources: Set<UInt16> = []
    private var repeatAt: TimeInterval?
    private var physical: KeyModifiers = []
    private var delivered: KeyModifiers = []

    var activeTriggerCodes: [UInt16] { Array(presses.keys) + capturedBindings.keys }
    var isCapsChord: Bool { presses[Self.capsProxy]?.phase == .chord }

    var nextDeadline: TimeInterval? {
        var next = repeatAt
        for press in presses.values where press.phase == .pending {
            let holdTime = press.started + 0.5
            next = min(next ?? holdTime, holdTime)
        }
        return next
    }

    private func effectiveModifiers() -> KeyModifiers {
        var flags = physical
        for code in presses.keys {
            flags.subtract(KeyModifiers.forKey(code))
        }
        for (code, press) in presses {
            switch press.phase {
            case .pending: break
            case .held: flags.formUnion(KeyModifiers.forKey(code))
            case .chord: flags.formUnion(press.chordOutput)
            }
        }
        return flags
    }

    // Publish transitions separately so global shortcuts and modifier-only listeners
    // see the same down/up sequence as applications reading flags from the partner key.
    private func publish(_ target: KeyModifiers, into output: inout [KeyOutput]) {
        let changed = delivered.symmetricDifference(target)
        guard !changed.isEmpty else { return }
        for code in Self.modifierCodes {
            let flag = KeyModifiers.forKey(code)
            if changed.contains(flag) {
                delivered.formSymmetricDifference(flag)
                output.append(.modifier(code, modifiers: delivered))
            }
        }
    }

    private func engagePresses() {
        for code in presses.keys {
            presses[code]?.alone = false
            if presses[code]?.phase == .pending {
                presses[code]?.phase = .chord
            }
        }
    }

    private func rule(for code: UInt16) -> KeyRule? {
        switch code {
        case Self.capsProxy: .caps
        case Self.tab: .tab
        case 62: .rightControl
        case 55: .leftCommand
        case 54: .rightCommand
        default: nil
        }
    }

    private func startPress(_ code: UInt16, at time: TimeInterval) -> Bool {
        guard let rule = rule(for: code), enabled.contains(rule) else { return false }
        let otherModifiers = effectiveModifiers().subtracting(KeyModifiers.forKey(code))
        if (rule == .leftCommand || rule == .rightCommand) && !otherModifiers.isEmpty { return false }
        // macOS switches apps on Tab-down and commits on Command-up. Delay only
        // a leading Tab; an already held Command or Shift makes this a native shortcut.
        if rule == .tab && !otherModifiers.isDisjoint(with: [.leftCommand, .rightCommand, .leftShift, .rightShift]) {
            return false
        }
        presses[code] = Press(started: time, chordOutput: chordOutputs[code] ?? KeyModifiers.forKey(code))
        return true
    }

    private func sendTap(_ code: UInt16, with flags: KeyModifiers, into output: inout [KeyOutput]) {
        let restore = delivered
        publish(flags, into: &output)
        output.append(.key(code, down: true, repeating: false, modifiers: flags))
        output.append(.key(code, down: false, repeating: false, modifiers: flags))
        publish(restore, into: &output)
    }

    private func finish(_ code: UInt16, at time: TimeInterval, into output: inout [KeyOutput]) {
        guard let press = presses.removeValue(forKey: code) else { return }
        let flags = effectiveModifiers()
        if press.phase == .held && code == Self.tab {
            repeatAt = nil
            output.append(.key(Self.tab, down: false, repeating: false, modifiers: flags))
        }
        publish(flags, into: &output)
        // Karabiner's held action at 500 ms and its alone action below 1000 ms
        // are independent. A 700 ms solo press can legitimately produce both.
        guard press.alone && time < press.started + 1 else { return }
        switch code {
        case Self.tab: sendTap(Self.tab, with: flags, into: &output)
        case 62:
            publish(flags.union(.rightControl), into: &output)
            publish(flags, into: &output)
        case Self.capsProxy: sendTap(Self.space, with: flags.union(.leftControl), into: &output)
        case 55: output.append(.selectInputSource(.leftCommand))
        case 54: output.append(.selectInputSource(.rightCommand))
        default: break
        }
    }

    private func handleBinding(_ code: UInt16, down: Bool, repeating: Bool,
                               into output: inout [KeyOutput]) -> Bool {
        let action: CapsAction
        if let captured = capturedBindings[code] {
            if down && !repeating { return true }
            action = captured
            if !down {
                capturedBindings.removeValue(forKey: code)
                if capturedBindings.values.contains(action) { return true }
            }
        } else {
            guard down, !repeating, isCapsChord, let binding = bindingIndex[code] else { return false }
            action = binding
            let alreadyDown = capturedBindings.values.contains(action)
            capturedBindings[code] = action
            if alreadyDown { return true }
        }

        if let target = action.keyCode {
            let restore = delivered
            publish([], into: &output)
            output.append(.mappedKey(target, down: down, repeating: repeating))
            publish(restore, into: &output)
        }
        return true
    }

    func handle(_ input: KeyInput, physical current: KeyModifiers, at time: TimeInterval) -> [KeyOutput] {
        if !discardedSources.isEmpty, case let .key(code, down, repeating) = input,
           discardedSources.contains(code) {
            if !repeating { discardedSources.remove(code) }
            // A settings change may have released this synthetic key already.
            // A new non-repeating down starts a fresh gesture even if an up was missed.
            if !down || repeating {
                physical = current
                return advance(to: time)
            }
        }
        // Most input is ordinary typing. Preserve that event in place, including
        // autorepeat and flags, with no deadline checks or synthesized transitions.
        if presses.isEmpty && capturedBindings.isEmpty {
            var forward = true
            if case let .key(code, down: true, repeating: false) = input, let rule = rule(for: code) {
                forward = !enabled.contains(rule)
            }
            if forward {
                physical = current
                delivered = current
                return [.forward(current)]
            }
        }
        var output = advance(to: time)
        let oldPhysical = physical
        physical = current
        switch input {
        case .pointer(let engages):
            if presses.isEmpty { delivered = current }
            if engages { engagePresses() }
            let flags = effectiveModifiers()
            publish(flags, into: &output)
            output.append(.forward(flags))

        case let .key(code, down, repeating):
            let side = KeyModifiers.forKey(code)
            if presses.isEmpty && capturedBindings.isEmpty {
                // A key may already be held when the tap starts or regains access.
                delivered = down ? current.subtracting(side) : current.union(side)
            }
            if down && !repeating {
                // A duplicate modifier transition (e.g. two keyboards) isn't a new chord.
                if presses[code] != nil { return output }
                // macOS gives autorepeat to the most recent nonmodifier. Once a
                // different key is typed a held Tab must stop advancing focus.
                if repeatAt != nil && side.isEmpty && code != Self.capsProxy {
                    repeatAt = nil
                }
                engagePresses()
                if startPress(code, at: time) {
                    publish(effectiveModifiers(), into: &output)
                    return output
                }
            } else if presses[code] != nil {
                if !down { finish(code, at: time, into: &output) }
                return output
            }
            if handleBinding(code, down: down, repeating: repeating, into: &output) {
                return output
            }

            let flags = effectiveModifiers()
            if !side.isEmpty {
                // The original flagsChanged event delivers this side transition.
                // Suppress it when a synthetic layer still owns the same side.
                var before = flags.subtracting(side)
                before.formUnion(delivered.intersection(side))
                publish(before, into: &output)
                if delivered.intersection(side) == flags.intersection(side) && oldPhysical != current {
                    return output
                }
                delivered = flags
            } else {
                publish(flags, into: &output)
            }
            output.append(.forward(flags))
        }
        return output
    }

    func advance(to time: TimeInterval) -> [KeyOutput] {
        var output: [KeyOutput] = []
        for (code, press) in presses where press.phase == .pending && time >= press.started + 0.5 {
            presses[code]?.phase = .held
            let flags = effectiveModifiers()
            publish(flags, into: &output)
            switch code {
            case Self.capsProxy: output.append(.toggleCapsLock)
            case Self.tab:
                output.append(.key(Self.tab, down: true, repeating: false, modifiers: flags))
                if repeatDelay > 0 && repeatInterval > 0 { repeatAt = time + repeatDelay }
            default: break
            }
        }
        if let repeatAt, time >= repeatAt {
            output.append(.key(Self.tab, down: true, repeating: true, modifiers: effectiveModifiers()))
            self.repeatAt = time + repeatInterval
        }
        return output
    }

    // Hand modifier ownership back to the physical keyboard; don't run tap actions.
    func reset(physical current: KeyModifiers? = nil) -> [KeyOutput] {
        if let current { physical = current }
        guard !presses.isEmpty || !capturedBindings.isEmpty else {
            delivered = physical
            return []
        }
        discardedSources.formUnion(capturedBindings.keys)
        for code in presses.keys where KeyModifiers.forKey(code).isEmpty {
            discardedSources.insert(code)
        }
        var output: [KeyOutput] = []
        if presses[Self.tab]?.phase == .held {
            output.append(.key(Self.tab, down: false, repeating: false, modifiers: delivered))
        }
        for action in Set(capturedBindings.values) {
            if let target = action.keyCode {
                output.append(.mappedKey(target, down: false, repeating: false))
            }
        }
        presses.removeAll()
        capturedBindings.removeAll()
        repeatAt = nil
        publish(physical, into: &output)
        return output
    }
}
