import XCTest
@testable import MeetingScribeKit

final class BrowserInspectorTests: XCTestCase {
    func test_script_knownBrowsersNonNil_unknownNil() {
        XCTAssertNotNil(BrowserInspector.script(forBundleID: "com.brave.Browser"))
        XCTAssertNotNil(BrowserInspector.script(forBundleID: "com.google.Chrome"))
        XCTAssertNotNil(BrowserInspector.script(forBundleID: "com.apple.Safari"))
        XCTAssertNil(BrowserInspector.script(forBundleID: "com.unknown.app"))
    }
}
