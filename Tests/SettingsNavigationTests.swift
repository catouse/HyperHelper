import AppKit
import XCTest
@testable import HyperHelper

final class SettingsNavigationTests: XCTestCase {
    @MainActor
    func testKeyboardTraversalAndReopeningKeepTheSelectedPage() throws {
        let settings = SettingsWindow()
        let window = try XCTUnwrap(settings.window)
        let content = try XCTUnwrap(window.contentView)
        settings.renderInputSources([InputSourceOption(id: "abc", name: "ABC", languages: ["en"])],
                                    leftID: "abc", rightID: "abc")
        settings.render(rules: Set(KeyRule.allCases), paused: false, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: nil, showMenuBarIcon: true)
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        settings.selectPage(.input)
        let menus = descendants(of: content).compactMap { $0 as? NSPopUpButton }
        let left = try XCTUnwrap(menus.first { $0.accessibilityLabel() == "左 Command 输入源" })
        let right = try XCTUnwrap(menus.first { $0.accessibilityLabel() == "右 Command 输入源" })

        // Follow the actual AppKit tab order, including intervening switches when enabled.
        XCTAssertTrue(window.makeFirstResponder(left))
        for _ in 0..<8 where window.firstResponder !== right {
            window.selectNextKeyView(nil)
        }
        XCTAssertTrue(window.firstResponder === right)
        window.close()
        settings.showWindow(nil)
        XCTAssertEqual(window.toolbar?.selectedItemIdentifier, SettingsPage.input.itemID)
        XCTAssertTrue(right.window === window)
    }

    @MainActor
    func testPageChangesRestoreTheScrollPositionAndKeepTheToolbarAtTheTop() throws {
        let settings = SettingsWindow()
        let window = try XCTUnwrap(settings.window)
        let content = try XCTUnwrap(window.contentView)
        settings.selectPage(.general)
        let message = String(repeating: "无法更新登录项。", count: 400)
        settings.render(rules: [.caps], paused: false, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: message, showMenuBarIcon: true)
        let scroll = try XCTUnwrap(descendants(of: content).compactMap { $0 as? NSScrollView }.first)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 160))
        scroll.reflectScrolledClipView(scroll.contentView)
        let origin = scroll.documentVisibleRect.minY
        XCTAssertGreaterThan(origin, 0)
        let top = window.frame.maxY
        settings.selectPage(.chords)
        XCTAssertEqual(window.frame.maxY, top, accuracy: 1)
        XCTAssertEqual(scroll.documentVisibleRect.minY, 0, accuracy: 1)
        settings.selectPage(.general)
        XCTAssertEqual(window.frame.maxY, top, accuracy: 1)
        XCTAssertEqual(scroll.documentVisibleRect.minY, origin, accuracy: 1)
    }

    @MainActor
    func testReturningFromAShortViewportClampsTheSavedOffsetToTheNewDocument() throws {
        let settings = SettingsWindow()
        let window = try XCTUnwrap(settings.window)
        let content = try XCTUnwrap(window.contentView)
        settings.selectPage(.general)
        let message = String(repeating: "无法更新登录项。", count: 55)
        settings.render(rules: [.caps], paused: false, issue: nil, needsAccess: false,
                        login: .notRegistered, loginError: message, showMenuBarIcon: true)
        let scroll = try XCTUnwrap(descendants(of: content).compactMap { $0 as? NSScrollView }.first)
        window.setContentSize(NSSize(width: 520, height: 110))
        content.layoutSubtreeIfNeeded()
        let clip = scroll.contentView
        let bottom = clip.constrainBoundsRect(NSRect(x: 0, y: 1000, width: clip.bounds.width,
                                                     height: clip.bounds.height)).origin
        clip.scroll(to: bottom)
        XCTAssertGreaterThan(bottom.y, 0)
        settings.selectPage(.input)
        settings.selectPage(.general)
        let maxOffset = max(0, clip.documentRect.height - clip.bounds.height)
        XCTAssertLessThan(maxOffset, bottom.y)
        XCTAssertEqual(clip.bounds.minY, maxOffset, accuracy: 1)
    }

    @MainActor
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
