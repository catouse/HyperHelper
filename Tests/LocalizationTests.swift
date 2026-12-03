import AppKit
import XCTest
@testable import HyperHelper

final class LocalizationTests: XCTestCase {
    func testFollowSystemMatchesRegionScriptAndPreferenceOrder() {
        XCTAssertEqual(AppLanguage.system.resolved(for: ["zh-HK"]), .traditionalChinese)
        XCTAssertEqual(AppLanguage.system.resolved(for: ["zh-SG"]), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.system.resolved(for: ["es", "fr-CA"]), .french)
        XCTAssertEqual(AppLanguage.system.resolved(for: ["es"]), .english)
        XCTAssertEqual(AppLanguage.japanese.resolved(for: ["de-AT"]), .japanese)
    }

    @MainActor
    func testExistingWindowChangesLanguageAndRestoresPreferenceOnLaunch() throws {
        let suite = "HyperHelperTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let previous = L10n.language
        let previousLocale = L10n.resolvedLanguage.rawValue
        defer {
            L10n.select(previous, in: defaults, preferences: [previousLocale])
            defaults.removePersistentDomain(forName: suite)
        }

        L10n.load(from: defaults, preferences: ["zh-CN"])
        let controller = SettingsWindow()
        let window = try XCTUnwrap(controller.window)
        controller.selectPage(.general)
        let content = try XCTUnwrap(window.contentView)
        func refreshStatus(_ controller: SettingsWindow) {
            controller.render(rules: [.caps], paused: false, issue: nil, needsAccess: false,
                              login: .enabled, loginError: nil, showMenuBarIcon: true)
        }
        refreshStatus(controller)
        controller.onLanguageChange = { [weak controller] language in
            guard let controller else { return }
            L10n.select(language, in: defaults, preferences: ["de-AT"])
            controller.relocalize()
            refreshStatus(controller)
        }
        let picker = try XCTUnwrap(views(in: content).compactMap { $0 as? NSPopUpButton }
            .first { $0.identifier?.rawValue == "interfaceLanguage" })
        XCTAssertEqual(picker.itemArray.compactMap { $0.representedObject as? String },
                       ["system", "zh-Hans", "zh-Hant", "en", "ja", "de", "fr"])
        XCTAssertEqual(picker.titleOfSelectedItem, "跟随系统")
        XCTAssertTrue(window.makeFirstResponder(picker))

        let samples: [(AppLanguage, String, [String])] = [
            (.traditionalChinese, "輔助使用權限", ["一般", "Hyper鍵", "輸入法切換"]),
            (.english, "Accessibility", ["General", "Hyper Keys", "Input Switching"]),
            (.japanese, "アクセシビリティ", ["一般", "Hyperキー", "入力ソースの切り替え"]),
            (.german, "Bedienungshilfen", ["Allgemein", "Hyper-Tasten", "Eingabequelle wechseln"]),
            (.french, "Accessibilité", ["Général", "Touches Hyper", "Changer de source de saisie"]),
            (.simplifiedChinese, "辅助功能权限", ["通用", "Hyper键", "输入法切换"]),
            (.system, "Bedienungshilfen", ["Allgemein", "Hyper-Tasten", "Eingabequelle wechseln"])
        ]
        for (choice, permissionLabel, toolbarLabels) in samples {
            let item = try XCTUnwrap(picker.itemArray.first { $0.representedObject as? String == choice.rawValue })
            picker.select(item)
            XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
            XCTAssertTrue(window.firstResponder === picker)
            XCTAssertEqual(window.toolbar?.selectedItemIdentifier, SettingsPage.general.itemID)
            XCTAssertEqual(window.toolbar?.items.map(\.label), toolbarLabels)
            XCTAssertEqual(window.toolbar?.visibleItems?.map(\.label), toolbarLabels)
            let labels = views(in: content).compactMap { ($0 as? NSTextField)?.stringValue }
            XCTAssertTrue(labels.contains(permissionLabel), "\(choice)")
            XCTAssertTrue(labels.contains(L10n.text("已授权")))
            XCTAssertEqual(picker.titleOfSelectedItem, choice.displayName)
            L10n.load(from: defaults, preferences: ["de-DE"])
            XCTAssertEqual(L10n.language, choice)
            XCTAssertEqual(L10n.text("辅助功能权限"), permissionLabel)
        }
    }

    @MainActor
    private func views(in root: NSView) -> [NSView] {
        root.subviews.filter { !$0.isHidden }.flatMap { [$0] + views(in: $0) }
    }
}
