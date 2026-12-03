import Carbon.HIToolbox
import Foundation
import IOKit.hid
import IOKit.hidsystem

/// IOHID uses 64-bit usage-page/usage pairs, not Quartz virtual key codes.
enum CapsProxy {
    static let source = kIOHIDKeyboardModifierMappingSrcKey
    static let destination = kIOHIDKeyboardModifierMappingDstKey
    static let keyboardPage = UInt64(kHIDPage_KeyboardOrKeypad) << 32
    static let caps = keyboardPage | UInt64(kHIDUsage_KeyboardCapsLock)
    static let candidates: [(usage: UInt64, key: UInt16, number: Int)] = [
        (keyboardPage | UInt64(kHIDUsage_KeyboardF20), UInt16(kVK_F20), 20),
        (keyboardPage | UInt64(kHIDUsage_KeyboardF19), UInt16(kVK_F19), 19),
        (keyboardPage | UInt64(kHIDUsage_KeyboardF18), UInt16(kVK_F18), 18),
    ]
    typealias Pairs = [[String: Any]]

    static func pair(_ usage: UInt64) -> [String: Any] {
        [source: NSNumber(value: caps), destination: NSNumber(value: usage)]
    }

    static func hasCaps(_ pairs: Pairs) -> Bool {
        pairs.contains { ($0[source] as? NSNumber)?.uint64Value == caps }
    }

    static func removingOwned(_ owned: UInt64?, from pairs: Pairs) -> Pairs {
        guard let owned, let index = pairs.firstIndex(where: {
            ($0[source] as? NSNumber)?.uint64Value == caps &&
            ($0[destination] as? NSNumber)?.uint64Value == owned
        }) else { return pairs }
        var remaining = pairs
        remaining.remove(at: index)
        return remaining
    }

    static func restore(_ owned: UInt64, from current: Pairs?, write: (Pairs) -> Bool) -> Bool {
        guard let current else { return false }
        let restored = removingOwned(owned, from: current)
        return restored.count == current.count || write(restored)
    }

    static func available(in pairs: Pairs, functionKeyCount: Int = 0,
                          reservedKeys: Set<UInt16> = []) -> (usage: UInt64, key: UInt16, number: Int)? {
        candidates.first { candidate in
            candidate.number > functionKeyCount && !reservedKeys.contains(candidate.key) && !pairs.contains {
                ($0[source] as? NSNumber)?.uint64Value == candidate.usage ||
                ($0[destination] as? NSNumber)?.uint64Value == candidate.usage
            }
        }
    }
}

enum CapsRecoveryAction: String {
    case repair = "修复 Caps 映射"
    case restore = "重试恢复 Caps Lock"

    var title: String { L10n.text(rawValue) }
}

/// Main-run-loop only. The tap must be installed before enabling Caps translation.
final class CapsMapping {
    private enum Problem: Equatable {
        case message(String)
        case device(String, name: String?)

        var localized: String {
            switch self {
            case .message(let key): L10n.text(key)
            case .device(let key, let name): L10n.format(key, name ?? L10n.text("键盘"))
            }
        }
    }

    private(set) var proxyKeyCode: UInt16?
    private var problems: [Problem] = []
    var issue: String? {
        problems.isEmpty ? nil : problems.map(\.localized).joined(separator: L10n.text("；"))
    }
    private(set) var recoveryAction: CapsRecoveryAction?
    var restorationIssue: String? { recoveryAction == .restore ? issue : nil }
    var onChange: (() -> Void)?
    var onDeviceRemoval: (() -> Void)?

    private var active = false
    private var port: IONotificationPortRef?
    private var iterators: [String: io_iterator_t] = [:]
    private var knownIDs = Set<String>()
    private var awaitingIDs = Set<String>()
    private var pendingRefresh: DispatchWorkItem?
    private var notificationIssue: Problem?
    private var client: IOHIDEventSystemClient?
    private static let property = kIOHIDUserKeyUsageMapKey as CFString
    // A registry ID is unique for this boot. Never claim a mapping from a later boot.
    private static let journalKey = "capsMappingJournal"
    private let bootID: String?
    private var owned: [String: NSNumber]

    init() {
        var buffer = [CChar](repeating: 0, count: 64)
        var length = buffer.count
        if sysctlbyname("kern.bootsessionuuid", &buffer, &length, nil, 0) == 0 {
            let boot = String(cString: buffer)
            let snapshot = UserDefaults.standard.dictionary(forKey: Self.journalKey)
            owned = snapshot?["boot"] as? String == boot ? snapshot?["services"] as? [String: NSNumber] ?? [:] : [:]
            bootID = boot
        } else {
            bootID = nil
            owned = [:]
        }
    }

    private func remember(_ usage: UInt64?, for id: String) {
        let value = usage.map { NSNumber(value: $0) }
        guard owned[id] != value else { return }
        owned[id] = value
        if let bootID {
            UserDefaults.standard.set(["boot": bootID, "services": owned], forKey: Self.journalKey)
        }
    }

    func start(reconnect: Bool = false) {
        if !active {
            active = true
            beginNotifications()
        }
        refresh(reconnect: reconnect)
        if reconnect && recoveryAction == .repair { scheduleRefresh(attempt: 0) }
    }

    func stop() {
        guard active || !owned.isEmpty else { return }
        active = false
        pendingRefresh?.cancel()
        pendingRefresh = nil
        if let port {
            IONotificationPortDestroy(port)
            self.port = nil
        }
        iterators.values.forEach { IOObjectRelease($0) }
        iterators.removeAll()
        awaitingIDs.removeAll()
        knownIDs.removeAll()
        notificationIssue = nil
        defer { client = nil }
        guard !owned.isEmpty else {
            setStatus(key: nil, problems: [])
            return
        }
        guard let devices = keyboards() else {
            setStatus(key: nil, problems: [.message("无法读取键盘列表以恢复 Caps Lock")], recovery: .restore)
            return
        }
        var problems: [Problem] = []
        for (id, usage) in owned {
            if let keyboard = devices.first(where: { $0.id == id }) {
                guard CapsProxy.restore(usage.uint64Value, from: keyboard.mappings(), write: keyboard.write) else {
                    problems.append(.device("未能恢复“%@”的 Caps Lock", name: keyboard.name))
                    continue
                }
            } else if !Self.wasRemoved(id) {
                problems.append(.message("暂时无法访问键盘以恢复 Caps Lock"))
                continue
            }
            remember(nil, for: id)
        }
        setStatus(key: nil, problems: problems, recovery: problems.isEmpty ? nil : .restore)
    }

    private static func wasRemoved(_ id: String) -> Bool {
        guard let registryID = UInt64(id) else { return true }
        // Keep the journal when HID enumeration or the registry lookup is temporarily unavailable.
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IORegistryEntryIDMatching(registryID),
                                           &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        let service = IOIteratorNext(iterator)
        guard service != IO_OBJECT_NULL else { return true }
        IOObjectRelease(service)
        return false
    }

    private struct Keyboard {
        let id: String
        let service: IOHIDServiceClient
        let name: String?

        func mappings() -> CapsProxy.Pairs? {
            guard let property = IOHIDServiceClientCopyProperty(service, CapsMapping.property) else { return [] }
            return property as? CapsProxy.Pairs
        }

        func write(_ entries: CapsProxy.Pairs) -> Bool {
            guard IOHIDServiceClientSetProperty(service, CapsMapping.property, entries as CFArray),
                  let actual = mappings() else { return false }
            return (actual as NSArray).isEqual(to: entries)
        }
    }

    private func keyboards(reconnect: Bool = false) -> [Keyboard]? {
        // A simple HID client can keep the old services after a Bluetooth reconnect.
        if reconnect || client == nil { client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault) }
        guard let client, let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient]
        else { return nil }
        return services.compactMap { service in
            guard IOHIDServiceClientConformsTo(service, 1, 6) != 0,
                  let transport = IOHIDServiceClientCopyProperty(service, kIOHIDTransportKey as CFString) as? String,
                  !transport.isEmpty, transport.caseInsensitiveCompare("Virtual") != .orderedSame,
                  let id = IOHIDServiceClientGetRegistryID(service) as? NSNumber else { return nil }
            let name = IOHIDServiceClientCopyProperty(service, kIOHIDProductKey as CFString) as? String
            return Keyboard(id: id.stringValue, service: service, name: name)
        }
    }

    private var reservedSystemKeys: Set<UInt16> {
        let prefs = UserDefaults.standard.persistentDomain(forName: "com.apple.symbolichotkeys")
        let keys = prefs?["AppleSymbolicHotKeys"] as? [String: [String: Any]] ?? [:]
        return Set(keys.values.compactMap { entry in
            guard entry["enabled"] as? Bool == true, let value = entry["value"] as? [String: Any],
                  let parameters = value["parameters"] as? [NSNumber], parameters.count >= 2 else { return nil }
            return UInt16(exactly: parameters[1].intValue)
        })
    }

    private func refresh(reconnect: Bool) {
        let devices = keyboards(reconnect: reconnect) ?? []
        var problems: [Problem] = []
        var recovery: CapsRecoveryAction?
        let remaining = devices.flatMap { keyboard -> CapsProxy.Pairs in
            CapsProxy.removingOwned(owned[keyboard.id]?.uint64Value, from: keyboard.mappings() ?? [])
        }
        // Some keyboards omit their function-key count. On those, the chosen F-key
        // is reserved while Caps is active because Quartz exposes only the translated code.
        let functionKeyCount = devices.compactMap {
            (IOHIDServiceClientCopyProperty($0.service, kIOHIDKeyboardFunctionKeyCountKey as CFString) as? NSNumber)?.intValue
        }.max() ?? 0
        let proxy = CapsProxy.available(in: remaining, functionKeyCount: functionKeyCount,
                                        reservedKeys: reservedSystemKeys)
        knownIDs = Set(devices.map(\.id))
        awaitingIDs.subtract(knownIDs)
        var installed = false

        for keyboard in devices {
            guard let current = keyboard.mappings() else {
                problems.append(.device("无法读取“%@”的按键映射", name: keyboard.name))
                recovery = .repair
                continue
            }
            let previous = owned[keyboard.id]?.uint64Value
            var updated = CapsProxy.removingOwned(previous, from: current)
            let conflict = CapsProxy.hasCaps(updated)
            let next = conflict ? nil : proxy?.usage
            if conflict { problems.append(.device("“%@”已设置 Caps 映射", name: keyboard.name)) }
            if let next { updated.append(CapsProxy.pair(next)) }
            if !(current as NSArray).isEqual(to: updated) {
                // Record ownership first, so an interrupted process can undo its own write.
                if previous == nil, let next { remember(next, for: keyboard.id) }
                guard keyboard.write(updated) else {
                    if let actual = keyboard.mappings(), let next,
                       CapsProxy.removingOwned(next, from: actual).count < actual.count {
                        remember(next, for: keyboard.id)
                        installed = true
                    } else if previous == nil {
                        remember(nil, for: keyboard.id)
                    }
                    problems.append(.device("无法更新“%@”的 Caps 映射", name: keyboard.name))
                    recovery = .repair
                    continue
                }
            }
            remember(next, for: keyboard.id)
            installed = installed || next != nil
        }

        if devices.isEmpty {
            problems.append(.message("未找到可映射的实体键盘，请确认 Karabiner 已停用"))
            recovery = .repair
        }
        if proxy == nil { problems.append(.message("没有可用的 F18–F20 代理键")) }
        if let notificationIssue { problems.append(notificationIssue) }
        setStatus(key: installed ? proxy?.key : nil, problems: problems, recovery: recovery)
    }

    private func setStatus(key: UInt16?, problems: [Problem], recovery: CapsRecoveryAction? = nil) {
        guard proxyKeyCode != key || self.problems != problems || recoveryAction != recovery else { return }
        proxyKeyCode = key
        self.problems = problems
        recoveryAction = recovery
        onChange?()
    }

    private func beginNotifications() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            notificationIssue = .message("无法监测键盘连接变化")
            return
        }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            let matching = IOServiceMatching("IOHIDEventService")! as NSMutableDictionary
            matching[kIOPropertyMatchKey] = [kIOHIDPrimaryUsagePageKey: 1, kIOHIDPrimaryUsageKey: 6]
            var iterator: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(port, event, matching, { context, iterator in
                guard let context else { return }
                let owner = Unmanaged<CapsMapping>.fromOpaque(context).takeUnretainedValue()
                let removed = owner.iterators[kIOTerminatedNotification] == iterator
                owner.servicesChanged(ids: CapsMapping.drain(iterator, physicalOnly: !removed), removed: removed)
            }, context, &iterator)
            guard result == KERN_SUCCESS else {
                notificationIssue = .message("无法监测键盘连接变化")
                continue
            }
            iterators[event] = iterator
            // Draining arms each notification. Registration and HID publication can race.
            let ids = Self.drain(iterator, physicalOnly: true)
            if event == kIOFirstMatchNotification { awaitingIDs.formUnion(ids) }
        }
        scheduleRefresh(attempt: 0)
    }

    private static func drain(_ iterator: io_iterator_t, physicalOnly: Bool) -> Set<String> {
        var ids = Set<String>()
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if physicalOnly {
                let transport = IORegistryEntryCreateCFProperty(service, kIOHIDTransportKey as CFString,
                                                                 kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
                guard let transport, !transport.isEmpty, transport.caseInsensitiveCompare("Virtual") != .orderedSame else { continue }
            }
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS { ids.insert(String(id)) }
        }
        return ids
    }

    private func servicesChanged(ids: Set<String>, removed: Bool) {
        guard active, !ids.isEmpty else { return }
        if removed {
            if !ids.isDisjoint(with: knownIDs) { onDeviceRemoval?() }
            awaitingIDs.subtract(ids)
            for id in ids { remember(nil, for: id) }
        } else {
            awaitingIDs.formUnion(ids)
        }
        scheduleRefresh(attempt: 0)
    }

    private func scheduleRefresh(attempt: Int) {
        pendingRefresh?.cancel()
        let delays = [150, 500, 1500]
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.active else { return }
            self.refresh(reconnect: true)
            if attempt + 1 < delays.count && (!self.awaitingIDs.isEmpty || self.recoveryAction == .repair) {
                self.scheduleRefresh(attempt: attempt + 1)
            }
        }
        pendingRefresh = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delays[attempt]), execute: item)
    }

    func toggleLock() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        var connection: io_connect_t = 0
        guard service != 0 else {
            setStatus(key: proxyKeyCode, problems: [.message("无法连接系统大写锁定")])
            return
        }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connection) == KERN_SUCCESS else {
            setStatus(key: proxyKeyCode, problems: [.message("无法访问系统大写锁定")])
            return
        }
        defer { IOServiceClose(connection) }
        var locked = false
        let selector = Int32(kIOHIDCapsLockState)
        guard IOHIDGetModifierLockState(connection, selector, &locked) == KERN_SUCCESS,
              IOHIDSetModifierLockState(connection, selector, !locked) == KERN_SUCCESS else {
            setStatus(key: proxyKeyCode, problems: [.message("无法切换系统大写锁定")])
            return
        }
    }
}
