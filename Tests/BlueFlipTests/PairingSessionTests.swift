import IOBluetooth
import XCTest
@testable import BlueFlip

final class PairingSessionTests: XCTestCase {
    func testPageTimeoutMatchesDefaultAt6Point25Seconds() {
        let expected = BluetoothHCIPageTimeout(kDefaultPageTimeout.rawValue)
        XCTAssertEqual(expected, 10_000)
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: 6.25), expected)
    }

    func testPageTimeoutConvertsSecondsToHCISlots() {
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: 4.0), 6_400)
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: 6.0), 9_600)
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: 10.0), 16_000)
    }

    func testPageTimeoutClampsLargeValuesToUInt16Max() {
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: 60.0), UInt16.max)
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: 1000.0), UInt16.max)
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: .greatestFiniteMagnitude), UInt16.max)
    }

    func testPageTimeoutClampsTinyPositiveValuesToMinimumSlot() {
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: 0.0001), 1)
    }

    func testPageTimeoutReturnsDefaultForInvalidOrNonPositiveValues() {
        let defaultTimeout = BluetoothHCIPageTimeout(kDefaultPageTimeout.rawValue)
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: 0.0), defaultTimeout)
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: -0.0), defaultTimeout)
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: -1.0), defaultTimeout)
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: -6.25), defaultTimeout)
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: .nan), defaultTimeout)
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: .infinity), defaultTimeout)
        XCTAssertEqual(ConnectionWaiter.pageTimeout(for: -.infinity), defaultTimeout)
    }
}
