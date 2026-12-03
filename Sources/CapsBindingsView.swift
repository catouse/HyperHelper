import AppKit

final class CapsBindingsView: NSStackView {
    var onChange: (([CapsBinding]) -> Void)?
    private(set) var bindings: [CapsBinding] = []
    private var capsEnabled = true
    let addButton = NSButton(title: "添加…", target: nil, action: nil)
    private var rows: [(output: NSTextField, edit: NSButton, toggle: NSSwitch)] = []

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 4
        addButton.setAccessibilityLabel("添加 Caps 组合键")
        addButton.target = self
        addButton.action = #selector(addBinding(_:))
        addButton.identifier = NSUserInterfaceItemIdentifier("addCapsBinding")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func render(bindings: [CapsBinding], capsEnabled: Bool) {
        guard self.bindings != bindings || self.capsEnabled != capsEnabled else { return }
        let rebuild = self.bindings.map(\.source) != bindings.map(\.source)
        self.bindings = bindings
        self.capsEnabled = capsEnabled
        if rebuild {
            for view in arrangedSubviews {
                removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            rows.removeAll()
            for (index, binding) in bindings.enumerated() { insertRow(binding, at: index) }
        }
        for (binding, row) in zip(bindings, rows) {
            let name = Self.keyName(binding.source)
            row.output.stringValue = binding.action.title
            row.toggle.state = binding.enabled ? .on : .off
            row.toggle.setAccessibilityLabel("启用 Caps Lock 加\(name)，\(binding.action.title)")
            row.edit.setAccessibilityLabel("编辑 Caps Lock 加\(name)")
            row.toggle.isEnabled = capsEnabled
            row.edit.isEnabled = capsEnabled
        }
        let hasFreeKey = bindings.count < CapsBinding.sourceKeys.count
        addButton.isEnabled = capsEnabled && hasFreeKey
        addButton.toolTip = !capsEnabled ? "开启 Caps Lock 后即可添加组合键。" : (hasFreeKey ? nil : "所有可用按键都已分配。")
    }

    private static let punctuation = [",": "逗号", ".": "句号", "/": "斜杠", ";": "分号", "'": "引号",
                                      "[": "左方括号", "]": "右方括号", "\\": "反斜杠", "-": "减号",
                                      "=": "等号", "`": "反引号"]

    private static func keyName(_ source: UInt16) -> String {
        let key = CapsBinding.sourceKeys.first { $0.code == source }?.title ?? String(source)
        return punctuation[key] ?? key
    }

    private func insertRow(_ binding: CapsBinding, at index: Int) {
        let key = CapsBinding.sourceKeys.first { $0.code == binding.source }?.title ?? String(binding.source)
        let source = NSTextField(labelWithString: "Caps + " + key)
        source.setAccessibilityLabel("Caps Lock 加" + Self.keyName(binding.source))
        source.widthAnchor.constraint(equalToConstant: 72).isActive = true
        let arrow = NSImageView()
        arrow.image = NSImage(systemSymbolName: "arrow.right", accessibilityDescription: nil)
        arrow.symbolConfiguration = .init(pointSize: 10, weight: .regular)
        arrow.contentTintColor = .secondaryLabelColor
        arrow.setAccessibilityElement(false)
        let output = NSTextField(labelWithString: binding.action.title)
        let edit = NSButton(title: "编辑…", target: self, action: #selector(editBinding(_:)))
        let toggle = NSSwitch()
        toggle.target = self
        toggle.action = #selector(toggleBinding(_:))
        edit.tag = Int(binding.source)
        toggle.tag = edit.tag
        edit.identifier = NSUserInterfaceItemIdentifier("editCapsBinding\(binding.source)")
        toggle.identifier = NSUserInterfaceItemIdentifier("capsBinding\(binding.source)")
        let row = NSStackView(views: [source, arrow, output, NSView(), edit, toggle])
        row.alignment = .centerY
        row.spacing = 8
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 30).isActive = true
        insertArrangedSubview(row, at: index)
        row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        rows.append((output, edit, toggle))
    }

    func revealLastBinding() {
        guard let edit = rows.last?.edit else { return }
        window?.makeFirstResponder(edit)
        edit.scrollToVisible(edit.bounds)
    }

    @objc private func addBinding(_ sender: NSButton) { showEditor(for: nil, in: sender.window) }

    @objc private func editBinding(_ sender: NSButton) {
        guard let current = bindings.first(where: { Int($0.source) == sender.tag }) else { return }
        showEditor(for: current, in: sender.window)
    }

    @objc private func toggleBinding(_ sender: NSSwitch) {
        guard capsEnabled, let index = bindings.firstIndex(where: { Int($0.source) == sender.tag }) else { return }
        var updated = bindings
        updated[index].enabled = sender.state == .on
        onChange?(updated)
    }

    private func showEditor(for original: CapsBinding?, in window: NSWindow?) {
        guard capsEnabled, let window else { return }
        let sources = NSPopUpButton(frame: .zero, pullsDown: false)
        sources.identifier = NSUserInterfaceItemIdentifier("capsSource")
        sources.setAccessibilityLabel("与 Caps Lock 搭配的键")
        sources.menu?.autoenablesItems = false
        let occupied = Set(bindings.map(\.source)).subtracting(original.map { [$0.source] } ?? [])
        for key in CapsBinding.sourceKeys {
            let title = Self.punctuation[key.title].map { "\(key.title)（\($0)）" } ?? key.title
            sources.addItem(withTitle: title)
            sources.lastItem?.tag = Int(key.code)
            sources.lastItem?.isEnabled = !occupied.contains(key.code)
        }
        guard let first = CapsBinding.sourceKeys.first(where: { !occupied.contains($0.code) }) else { return }
        sources.selectItem(withTag: Int(original?.source ?? first.code))
        let actions = NSPopUpButton(frame: .zero, pullsDown: false)
        actions.identifier = NSUserInterfaceItemIdentifier("capsAction")
        actions.setAccessibilityLabel("执行动作")
        for action in CapsAction.allCases {
            actions.addItem(withTitle: action.title)
            actions.lastItem?.representedObject = action.rawValue
        }
        if let original { actions.selectItem(withTitle: original.action.title) }

        let form = NSGridView(views: [
            [NSTextField(labelWithString: "与 Caps Lock 搭配的键"), sources],
            [NSTextField(labelWithString: "执行动作"), actions]
        ])
        form.rowAlignment = .firstBaseline
        form.columnSpacing = 12
        form.rowSpacing = 8
        form.column(at: 0).xPlacement = .trailing
        form.frame.size = form.fittingSize

        let alert = NSAlert()
        alert.messageText = original == nil ? "添加 Caps 组合键" : "编辑 Caps 组合键"
        alert.informativeText = "触发键按美式键盘的物理位置识别。"
        alert.accessoryView = form
        alert.addButton(withTitle: original == nil ? "添加" : "保存")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        if original != nil { alert.addButton(withTitle: "删除规则").hasDestructiveAction = true }
        alert.window.initialFirstResponder = sources
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, self.capsEnabled else { return }
            var updated = self.bindings
            let index = original.flatMap { item in updated.firstIndex(where: { $0.source == item.source }) }
            guard original == nil || index != nil else { return }
            if response == .alertThirdButtonReturn, let index {
                updated.remove(at: index)
            } else if response == .alertFirstButtonReturn {
                guard let sourceItem = sources.selectedItem, sourceItem.isEnabled,
                      let rawAction = actions.selectedItem?.representedObject as? String,
                      let action = CapsAction(rawValue: rawAction) else { return }
                let source = UInt16(sourceItem.tag)
                guard source == original?.source || !updated.contains(where: { $0.source == source }) else { return }
                if let index {
                    updated[index].source = source
                    updated[index].action = action
                } else {
                    updated.append(CapsBinding(source: source, action: action))
                }
            } else { return }
            if updated != self.bindings { self.onChange?(updated) }
        }
    }
}
