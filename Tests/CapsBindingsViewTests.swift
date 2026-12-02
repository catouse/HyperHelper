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
        let add: NSButton = try control("addCapsBinding", in: view)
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
        XCTAssertEqual(view.arrangedSubviews.count, 1)
    }

    @MainActor
    func testEditorAddsEditsAndDeletesWithoutOverwritingOrSavingCancellation() async throws {
        let view = CapsBindingsView()
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 280),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = view
        host.orderFront(nil)
        defer { host.orderOut(nil) }
        var bindings = CapsBinding.presets(disabledRules: [])
        var changes = 0
        view.render(bindings: bindings, capsEnabled: true)
        view.onChange = {
            changes += 1
            bindings = $0
            view.render(bindings: $0, capsEnabled: true)
        }
        defer { view.onChange = nil }

        let add: NSButton = try control("addCapsBinding", in: view)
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
