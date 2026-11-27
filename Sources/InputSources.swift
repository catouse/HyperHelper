import Carbon
import Foundation

struct InputSourceOption: Equatable {
    let id: String
    let name: String
    let languages: [String]
}

final class InputSources {
    typealias Entry = (option: InputSourceOption, select: () -> Bool)

    private let defaults: UserDefaults
    private let load: () -> [Entry]
    private var selectors: [String: () -> Bool] = [:]
    private var bindings: [String: String]
    private(set) var options: [InputSourceOption] = []

    init(defaults: UserDefaults = .standard, load: @escaping () -> [Entry] = InputSources.enabledSources) {
        self.defaults = defaults
        self.load = load
        bindings = defaults.dictionary(forKey: "commandInputSourceIDs") as? [String: String] ?? [:]
        refresh()
    }

    func refresh() {
        let entries = load()
        options = entries.map(\.option)
        selectors = Dictionary(entries.map { ($0.option.id, $0.select) }, uniquingKeysWith: { first, _ in first })
        for rule in [KeyRule.leftCommand, .rightCommand] where targetID(for: rule) == nil {
            let language = rule == .leftCommand ? "en" : "zh"
            let preferredID = rule == .leftCommand ? "com.apple.keylayout.ABC" : "com.apple.inputmethod.SCIM.ITABC"
            let matches = options.filter { option in
                option.languages.first?.split(separator: "-").first?.lowercased() == language
            }
            if let preferred = matches.first(where: { $0.id == preferredID }) {
                bind(preferred.id, to: rule)
            } else if matches.count == 1 {
                bind(matches[0].id, to: rule)
            }
        }
    }

    func targetID(for rule: KeyRule) -> String? { bindings[rule.rawValue] }

    func bind(_ id: String, to rule: KeyRule) {
        guard rule == .leftCommand || rule == .rightCommand,
              selectors[id] != nil else { return }
        bindings[rule.rawValue] = id
        defaults.set(bindings, forKey: "commandInputSourceIDs")
    }

    func select(for rule: KeyRule) -> Bool {
        guard let id = targetID(for: rule), let select = selectors[id] else { return false }
        // TIS treats selecting the current source as a no-op.
        return select()
    }

    private static func property<T>(_ key: CFString, of source: TISInputSource) -> T? {
        guard let value = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(value).takeUnretainedValue() as? T
    }

    private static func enabledSources() -> [Entry] {
        let filter: [String: Any] = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
                                     kTISPropertyInputSourceIsSelectCapable as String: true]
        guard let sources = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue()
                as? [TISInputSource] else { return [] }
        return sources.compactMap { source in
            guard let id: String = property(kTISPropertyInputSourceID, of: source),
                  let name: String = property(kTISPropertyLocalizedName, of: source) else { return nil }
            let languages: [String] = property(kTISPropertyInputSourceLanguages, of: source) ?? []
            return (InputSourceOption(id: id, name: name, languages: languages), { TISSelectInputSource(source) == noErr })
        }
    }
}
