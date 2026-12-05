import XCTest
@testable import Dormouse

final class AppRuntimeTests: XCTestCase {
    /// The hosted test target must not build browser windows or start WebKit.
    func testTestHostIsDetected() {
        XCTAssertTrue(AppRuntime.isRunningTests)
    }
}
