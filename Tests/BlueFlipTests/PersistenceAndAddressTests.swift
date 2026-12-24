import Foundation
import XCTest
@testable import BlueFlip

final class PersistenceAndAddressTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "io.github.teruhisa.blueflip.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testNormalizeAddressFormatsValidAddresses() {
        XCTAssertEqual(normalizeAddress("AA:BB:CC:DD:EE:FF"), "aa-bb-cc-dd-ee-ff")
        XCTAssertEqual(normalizeAddress("aA-bB-cC-dD-eE-fF"), "aa-bb-cc-dd-ee-ff")
        XCTAssertEqual(normalizeAddress("0123456789ab"), "01-23-45-67-89-ab")
        XCTAssertEqual(normalizeAddress("  01 23 45 67 89 AB  "), "01-23-45-67-89-ab")
    }

    func testNormalizeAddressRejectsInvalidAddresses() {
        XCTAssertNil(normalizeAddress(""))
        XCTAssertNil(normalizeAddress("AA:BB:CC"))
        XCTAssertNil(normalizeAddress("AA:BB:CC:DD:EE:FF:00"))
        XCTAssertNil(normalizeAddress("GG:HH:II:JJ:KK:LL"))
    }

    func testRememberedDeviceLegacyCodableAndStoreRoundTrip() throws {
        // Legacy payload without category / symbolName must still decode cleanly.
        let legacyJSON = #"[{"address":"aa-bb-cc-dd-ee-ff","name":"Magic Trackpad"}]"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode([RememberedDevice].self, from: legacyJSON)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].address, "aa-bb-cc-dd-ee-ff")
        XCTAssertNil(decoded[0].category)
        XCTAssertNil(decoded[0].symbolName)

        let items = [
            RememberedDevice(address: "aa-bb-cc-dd-ee-01", name: "Magic Trackpad", category: .input, symbolName: "rectangle.and.hand.point.up.left"),
            RememberedDevice(address: "aa-bb-cc-dd-ee-02", name: "Studio Headphones", category: .audio, symbolName: "headphones"),
        ]
        RememberedStore.save(items, to: defaults)
        XCTAssertEqual(RememberedStore.load(from: defaults), items)
    }

    func testHiddenDevicesStoreRoundTripAndNormalization() {
        defaults.set(["AA:BB:CC:DD:EE:01", "not-a-mac", "112233445566"], forKey: "hiddenDeviceAddresses")
        let loaded = HiddenDevicesStore.load(from: defaults)
        XCTAssertEqual(loaded, ["aa-bb-cc-dd-ee-01", "11-22-33-44-55-66"])

        HiddenDevicesStore.save(["ff-ee-dd-cc-bb-aa"], to: defaults)
        XCTAssertEqual(HiddenDevicesStore.load(from: defaults), ["ff-ee-dd-cc-bb-aa"])
    }

    func testAutoConnectStoreRoundTripAndDefaults() {
        let initial = AutoConnectStore.load(from: defaults)
        XCTAssertFalse(initial.isEnabled)
        XCTAssertTrue(initial.deviceAddresses.isEmpty)

        let prefs = AutoConnectPreferences(isEnabled: true, deviceAddresses: ["aa-bb-cc-dd-ee-01", "aa-bb-cc-dd-ee-02"])
        AutoConnectStore.save(prefs, to: defaults)
        XCTAssertEqual(AutoConnectStore.load(from: defaults), prefs)
    }
}
