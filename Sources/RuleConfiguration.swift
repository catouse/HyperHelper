import Foundation

enum ChordTrigger: String, CaseIterable {
    case caps, tab, rightControl

    var defaultChord: ModifierChord {
        switch self {
        case .caps: .shiftControlOptionCommand
        case .tab: .controlOptionCommand
        case .rightControl: .shiftControlCommand
        }
    }
}

/// Nonempty combinations. The four low bits represent Shift, Control, Option and Command.
enum ModifierChord: Int, CaseIterable {
    case shift = 1, control = 2, option = 4, command = 8
    case shiftControl = 3, shiftOption = 5, shiftCommand = 9
    case controlOption = 6, controlCommand = 10, optionCommand = 12
    case shiftControlOption = 7, shiftControlCommand = 11, shiftOptionCommand = 13, controlOptionCommand = 14
    case shiftControlOptionCommand = 15

    private static let families: [(bit: ModifierChord, name: String, symbol: String,
                                   left: KeyModifiers, right: KeyModifiers)] = [
        (.shift, "Shift", "⇧", .leftShift, .rightShift),
        (.control, "Control", "⌃", .leftControl, .rightControl),
        (.option, "Option", "⌥", .leftOption, .rightOption),
        (.command, "Command", "⌘", .leftCommand, .rightCommand)
    ]

    fileprivate var storedNames: [String] {
        Self.families.compactMap { rawValue & $0.bit.rawValue != 0 ? $0.name : nil }
    }
    var keyNames: String { storedNames.joined(separator: " + ") }
    var symbols: String {
        Self.families.compactMap { rawValue & $0.bit.rawValue != 0 ? $0.symbol : nil }.joined()
    }

    func keyModifiers(for trigger: ChordTrigger) -> KeyModifiers {
        Self.families.reduce(into: KeyModifiers()) { result, family in
            if rawValue & family.bit.rawValue != 0 {
                result.formUnion(trigger == .caps ? family.right : family.left)
            }
        }
    }

    fileprivate init?(storedNames: [String]) {
        var bits = 0
        for name in storedNames {
            guard let family = Self.families.first(where: { $0.name == name }) else { return nil }
            bits |= family.bit.rawValue
        }
        self.init(rawValue: bits)
    }
}

struct RuleConfiguration: Equatable {
    private var overrides: [ChordTrigger: ModifierChord] = [:]

    subscript(trigger: ChordTrigger) -> ModifierChord {
        get { overrides[trigger] ?? trigger.defaultChord }
        set { overrides[trigger] = newValue == trigger.defaultChord ? nil : newValue }
    }

    init(stored: [String: Any] = [:]) {
        for trigger in ChordTrigger.allCases {
            if let names = stored[trigger.rawValue] as? [String], let chord = ModifierChord(storedNames: names) {
                self[trigger] = chord
            }
        }
    }

    fileprivate var stored: [String: [String]] {
        Dictionary(uniqueKeysWithValues: overrides.map { ($0.key.rawValue, $0.value.storedNames) })
    }
}

final class RulePreferences {
    private let defaults: UserDefaults
    var configuration: RuleConfiguration {
        didSet { defaults.set(configuration.stored, forKey: "chordOutputs") }
    }
    var capsBindings: [CapsBinding] {
        didSet { defaults.set(capsBindings.map(\.propertyList), forKey: "capsBindings") }
    }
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
    var showSettingsAtLaunch: Bool {
        didSet { defaults.set(showSettingsAtLaunch, forKey: "showSettingsAtLaunch") }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        configuration = RuleConfiguration(stored: defaults.dictionary(forKey: "chordOutputs") ?? [:])
        let disabled = Set(defaults.stringArray(forKey: "disabledRules") ?? [])
        if let stored = defaults.array(forKey: "capsBindings") {
            capsBindings = CapsBinding.validated(stored.compactMap(CapsBinding.init(propertyList:)))
        } else {
            capsBindings = CapsBinding.presets(disabledRules: disabled)
            // Persist legacy punctuation switches before a later rule edit rewrites disabledRules.
            defaults.set(capsBindings.map(\.propertyList), forKey: "capsBindings")
        }
        rules = Set(KeyRule.allCases.filter { !disabled.contains($0.rawValue) })
        paused = defaults.bool(forKey: "paused")
        showMenuBarIcon = defaults.object(forKey: "showMenuBarIcon") as? Bool ?? true
        showSettingsAtLaunch = defaults.bool(forKey: "showSettingsAtLaunch")
    }
}

private extension CapsBinding {
    var propertyList: [String: Any] {
        ["source": Int(source), "action": action.rawValue, "enabled": enabled]
    }

    init?(propertyList: Any) {
        guard let row = propertyList as? [String: Any],
              let code = row["source"] as? Int, let source = UInt16(exactly: code),
              let name = row["action"] as? String, let action = CapsAction(rawValue: name),
              let enabled = row["enabled"] as? Bool else { return nil }
        self.init(source: source, action: action, enabled: enabled)
    }
}
