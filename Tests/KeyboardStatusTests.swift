import XCTest
@testable import HyperHelper

final class KeyboardStatusTests: XCTestCase {
    func testSecureInputStatusClearsAndPreservesOtherIssues() {
        let suspended = KeyboardService.captureIssue(capsIssue: nil, secureInput: true, inputSourceFailure: nil)
        XCTAssertTrue(suspended?.contains("安全输入") == true)
        XCTAssertNil(KeyboardService.captureIssue(capsIssue: nil, secureInput: false, inputSourceFailure: nil))
        XCTAssertEqual(KeyboardService.captureIssue(capsIssue: "需要修复", secureInput: true, inputSourceFailure: nil), "需要修复")
        let sourceIssue = KeyboardService.captureIssue(capsIssue: nil, secureInput: false, inputSourceFailure: .rightCommand)
        XCTAssertTrue(sourceIssue?.contains("右 Command") == true)
    }
}
