import AppKit
import XCTest
@testable import HyperHelper

final class LaunchTests: XCTestCase {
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
