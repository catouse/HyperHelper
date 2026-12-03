import AppKit
import XCTest
@testable import HyperHelper

final class CapsBindingsViewTests: XCTestCase {
    @MainActor
    func testSwitchesKeepTheirChoicesWhenCapsIsOffAndAllSourcesCanBeUsed() throws {
        let view = CapsBindingsView()
        var presets = CapsBinding.presets(disabledRules: ["period"])
        view.render(bindings: presets, capsEnabled: false)
        let toggle: NSSwitch = try control("capsBinding43", in: view)
        let edit: NSButton = try control("editCapsBinding43", in: view)
        let add = view.addButton
        XCTAssertEqual(toggle.state, .on)
        XCTAssertFalse(toggle.isEnabled)
        XCTAssertFalse(edit.isEnabled)
        XCTAssertFalse(add.isEnabled)
        view.render(bindings: presets, capsEnabled: true)
        XCTAssertTrue(toggle.isEnabled)
        XCTAssertTrue(edit.isEnabled)
        view.onChange = { presets = $0 }
        toggle.state = .off
        XCTAssertTrue(toggle.sendAction(toggle.action, to: toggle.target))
        XCTAssertEqual(presets.map(\.enabled), [false, false])

        let full = CapsBinding.sourceKeys.map { CapsBinding(source: $0.code, action: .left) }
        view.render(bindings: full, capsEnabled: true)
        XCTAssertFalse(add.isEnabled)
        view.render(bindings: [], capsEnabled: true)
        XCTAssertTrue(add.isEnabled)
        XCTAssertTrue(view.arrangedSubviews.isEmpty)
    }

    @MainActor
    func testEditorAddsEditsAndDeletesWithoutOverwritingOrSavingCancellation() async throws {
        let settings = SettingsWindow()
        let host = try XCTUnwrap(settings.window)
        let view = try XCTUnwrap(host.contentView)
        host.orderFront(nil)
        defer { host.orderOut(nil) }
        var bindings = CapsBinding.presets()
        var changes = 0
        func render() {
            settings.render(rules: [.caps], paused: false, issue: nil, needsAccess: false, login: .notRegistered,
                            loginError: nil, showMenuBarIcon: true, capsBindings: bindings)
        }
        render()
        settings.onBindingsChange = {
            changes += 1
            bindings = $0
            render()
        }
        defer { settings.onBindingsChange = nil }

        let add: NSButton = try control("addCapsBinding", in: view)
        XCTAssertFalse(add.isHiddenOrHasHiddenAncestor)
        add.performClick(nil)
        var sheet = try XCTUnwrap(host.attachedSheet)
        let sources: NSPopUpButton = try control("capsSource", in: try XCTUnwrap(sheet.contentView))
        XCTAssertFalse(try XCTUnwrap(sources.menu?.item(withTag: 43)).isEnabled)
        XCTAssertFalse(try XCTUnwrap(sources.menu?.item(withTag: 47)).isEnabled)
        sources.selectItem(withTag: 38)
        let actions: NSPopUpButton = try control("capsAction", in: try XCTUnwrap(sheet.contentView))
        actions.selectItem(withTitle: CapsAction.down.title)
        try await respond("添加", to: sheet, on: host)
        XCTAssertEqual(bindings.last, CapsBinding(source: 38, action: .down))
        XCTAssertEqual(changes, 1)

        let edit: NSButton = try control("editCapsBinding38", in: view)
        XCTAssertFalse(edit.isHiddenOrHasHiddenAncestor)
        edit.performClick(nil)
        sheet = try XCTUnwrap(host.attachedSheet)
        let editing: NSPopUpButton = try control("capsAction", in: try XCTUnwrap(sheet.contentView))
        editing.selectItem(withTitle: CapsAction.home.title)
        try await respond("取消", to: sheet, on: host)
        XCTAssertEqual(bindings.last?.action, .down)
        XCTAssertEqual(changes, 1)

        edit.performClick(nil)
        sheet = try XCTUnwrap(host.attachedSheet)
        let newSource: NSPopUpButton = try control("capsSource", in: try XCTUnwrap(sheet.contentView))
        XCTAssertEqual(newSource.selectedTag(), 38)
        newSource.selectItem(withTag: 40)
        let newAction: NSPopUpButton = try control("capsAction", in: try XCTUnwrap(sheet.contentView))
        newAction.selectItem(withTitle: CapsAction.end.title)
        try await respond("保存", to: sheet, on: host)
        XCTAssertEqual(bindings.last, CapsBinding(source: 40, action: .end))
        XCTAssertEqual(changes, 2)

        let delete: NSButton = try control("editCapsBinding40", in: view)
        delete.performClick(nil)
        try await respond("删除规则", to: try XCTUnwrap(host.attachedSheet), on: host)
        XCTAssertEqual(bindings, CapsBinding.presets(disabledRules: []))
        XCTAssertEqual(changes, 3)
    }

    @MainActor
    func testAddingThe31stBindingRevealsItFromTheCollapsedPane() async throws {
        let settings = SettingsWindow()
        let window = try XCTUnwrap(settings.window)
        let content = try XCTUnwrap(window.contentView)
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        var bindings = CapsBinding.sourceKeys.prefix(30).map { CapsBinding(source: $0.code, action: .down) }
        func render() {
            settings.render(rules: [.caps], paused: false, issue: nil, needsAccess: false, login: .notRegistered,
                            loginError: nil, showMenuBarIcon: true, capsBindings: bindings)
            window.setContentSize(NSSize(width: 520, height: 320))
            content.layoutSubtreeIfNeeded()
        }
        render()
        settings.onBindingsChange = {
            bindings = $0
            render()
        }
        defer { settings.onBindingsChange = nil }

        let add: NSButton = try control("addCapsBinding", in: content)
        add.performClick(nil)
        let sheet = try XCTUnwrap(window.attachedSheet)
        try await respond("添加", to: sheet, on: window)
        XCTAssertEqual(bindings.count, 31)
        let added = try XCTUnwrap(bindings.last)
        let edit: NSButton = try control("editCapsBinding\(added.source)", in: content)
        let scroll = try XCTUnwrap(edit.enclosingScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThan(scroll.documentVisibleRect.minY, 0)
        XCTAssertTrue(scroll.documentVisibleRect.insetBy(dx: -1, dy: -1)
            .contains(edit.convert(edit.bounds, to: document)))
    }

    @MainActor
    private func respond(_ title: String, to sheet: NSWindow, on host: NSWindow) async throws {
        let button = try XCTUnwrap(descendants(try XCTUnwrap(sheet.contentView)).compactMap { $0 as? NSButton }
            .first { $0.title == title })
        button.performClick(nil)
        for _ in 0..<100 where host.attachedSheet != nil {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertNil(host.attachedSheet)
    }

    @MainActor
    private func control<T: NSControl>(_ id: String, in view: NSView) throws -> T {
        try XCTUnwrap(descendants(view).first { $0.identifier?.rawValue == id } as? T)
    }

    @MainActor
    private func descendants(_ root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap(descendants)
    }
}
