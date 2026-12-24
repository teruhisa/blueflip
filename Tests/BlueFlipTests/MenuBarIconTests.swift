import AppKit
import XCTest
@testable import BlueFlip

final class MenuBarIconTests: XCTestCase {
    func testConnectedAndIdleIconsAreTemplateVectorImagesWithDistinctRenders() {
        let connected = MenuBarIcon.image(isConnected: true)
        let idle = MenuBarIcon.image(isConnected: false)

        XCTAssertEqual(connected.size, NSSize(width: 18, height: 18))
        XCTAssertEqual(idle.size, NSSize(width: 18, height: 18))
        XCTAssertTrue(connected.isTemplate)
        XCTAssertTrue(idle.isTemplate)

        let connectedTIFF = connected.tiffRepresentation
        let idleTIFF = idle.tiffRepresentation
        XCTAssertNotNil(connectedTIFF)
        XCTAssertNotNil(idleTIFF)
        XCTAssertNotEqual(connectedTIFF, idleTIFF)
    }
}
