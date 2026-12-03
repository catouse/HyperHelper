import AppKit
import XCTest
@testable import HyperHelper

final class LaunchTests: XCTestCase {
    func testSettingsAtLaunchDefaultsToOffAndRemembersBothChoices() throws {
        let suite = "HyperHelperTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = RulePreferences(defaults: defaults)
        XCTAssertFalse(preferences.showSettingsAtLaunch)

        preferences.showSettingsAtLaunch = true
        let reopened = RulePreferences(defaults: defaults)
        XCTAssertTrue(reopened.showSettingsAtLaunch)
        reopened.showSettingsAtLaunch = false
        XCTAssertFalse(RulePreferences(defaults: defaults).showSettingsAtLaunch)
    }

    @MainActor
    func testManualOpenIsDistinguishedFromBackgroundLaunchReasons() {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
                                           eventID: AEEventID(kAEOpenApplication),
                                           targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        XCTAssertTrue(AppDelegate.isManualOpen(event))
        for reason in [keyAELaunchedAsLogInItem, keyAELaunchedAsServiceItem] {
            event.setParam(NSAppleEventDescriptor(enumCode: OSType(reason)), forKeyword: AEKeyword(keyAEPropData))
            XCTAssertFalse(AppDelegate.isManualOpen(event))
        }
        XCTAssertFalse(AppDelegate.isManualOpen(nil))
    }
}
