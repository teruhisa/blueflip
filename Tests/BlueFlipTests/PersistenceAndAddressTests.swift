import Foundation
import IOBluetooth
import XCTest
@testable import BlueFlip

@MainActor
private final class StubPowerChecker: BluetoothPowerChecking {
    var isBluetoothPoweredOn: Bool

    init(isBluetoothPoweredOn: Bool = true) {
        self.isBluetoothPoweredOn = isBluetoothPoweredOn
    }
}

@MainActor
private final class StubDeviceController: BluetoothDeviceControlling {
    let addressString: String?
    let name: String?
    var connected = false
    var paired = true
    var openHandler: (() async -> IOReturn)?

    init(address: String, name: String? = nil) {
        self.addressString = address
        self.name = name
    }

    func isConnected() -> Bool { connected }
    func isPaired() -> Bool { paired }

    func openConnection(timeout: TimeInterval) async -> IOReturn {
        if let openHandler {
            return await openHandler()
        }
        connected = true
        return kIOReturnSuccess
    }

    @discardableResult
    func closeConnection() -> IOReturn {
        connected = false
        return kIOReturnSuccess
    }

    func pair(timeout: TimeInterval) async -> IOReturn { kIOReturnSuccess }
    func unpair() throws { paired = false }
}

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

    func testRememberedStoreLoadNormalizesDropsInvalidAndDeduplicatesPreservingPrimaryOrder() throws {
        let rawItems = [
            // First-seen primary device has uppercase/colon MAC and empty name/metadata.
            RememberedDevice(address: "AA:BB:CC:DD:EE:01", name: "", category: nil, symbolName: nil),
            // Invalid MACs should be dropped.
            RememberedDevice(address: "not-a-mac", name: "Garbage", category: .other, symbolName: "questionmark"),
            RememberedDevice(address: "", name: "Empty", category: nil, symbolName: nil),
            // Second device with bare hex address and populated metadata.
            RememberedDevice(address: "112233445566", name: "AirPods Pro", category: .audio, symbolName: "airpodspro"),
            // Duplicate of first device with bare hex address and populated name/category/symbolName.
            RememberedDevice(address: "aabbccddee01", name: "Magic Trackpad", category: .input, symbolName: "rectangle.and.hand.point.up.left"),
            // Duplicate of second device with conflicting non-empty metadata; first-seen populated values must win.
            RememberedDevice(address: "11:22:33:44:55:66", name: "Duplicate AirPods", category: .other, symbolName: "headphones"),
            // Third device with mixed-case dash MAC and partial metadata, followed by duplicate filling missing symbolName.
            RememberedDevice(address: "Aa-Bb-Cc-Dd-Ee-03", name: "Keychron K2", category: .input, symbolName: nil),
            RememberedDevice(address: "AA:BB:CC:DD:EE:03", name: "", category: nil, symbolName: "keyboard"),
        ]
        let rawData = try JSONEncoder().encode(rawItems)
        defaults.set(rawData, forKey: "rememberedDevices")

        let loaded = RememberedStore.load(from: defaults)
        XCTAssertEqual(loaded, [
            RememberedDevice(
                address: "aa-bb-cc-dd-ee-01",
                name: "Magic Trackpad",
                category: .input,
                symbolName: "rectangle.and.hand.point.up.left"
            ),
            RememberedDevice(
                address: "11-22-33-44-55-66",
                name: "AirPods Pro",
                category: .audio,
                symbolName: "airpodspro"
            ),
            RememberedDevice(
                address: "aa-bb-cc-dd-ee-03",
                name: "Keychron K2",
                category: .input,
                symbolName: "keyboard"
            ),
        ])

        // Saving unnormalized duplicates also produces a clean normalized round-trip.
        RememberedStore.save(rawItems, to: defaults)
        XCTAssertEqual(RememberedStore.load(from: defaults), loaded)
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

    @MainActor
    func testBluetoothManagerLookupsAndForgetNormalizeAddressFormats() {
        let canonicalA = "aa-bb-cc-dd-ee-01"
        let canonicalB = "11-22-33-44-55-66"
        let pairedInfo = DeviceInfo(
            address: canonicalA,
            name: "Magic Trackpad",
            isConnected: true,
            category: .input,
            symbolName: "rectangle.and.hand.point.up.left"
        )

        let manager = BluetoothManager(
            powerChecker: StubPowerChecker(isBluetoothPoweredOn: true),
            deviceProvider: { _ in nil },
            pairedDevicesProvider: { [pairedInfo] },
            remembered: [
                RememberedDevice(address: "AA:BB:CC:DD:EE:01", name: "Magic Trackpad"),
            ],
            hiddenAddresses: ["11:22:33:44:55:66"],
            autoConnectAddresses: ["AABBCCDDEE01"]
        )
        manager.refresh()

        // Lookup methods accept uppercase/colon, bare hex, and mixed-case formats.
        XCTAssertEqual(manager.info(for: "AA:BB:CC:DD:EE:01"), pairedInfo)
        XCTAssertEqual(manager.info(for: "aabbccddee01"), pairedInfo)
        XCTAssertEqual(manager.info(for: "Aa-Bb-Cc-Dd-Ee-01"), pairedInfo)

        XCTAssertTrue(manager.isRemembered("AA:BB:CC:DD:EE:01"))
        XCTAssertTrue(manager.isRemembered("aabbccddee01"))
        XCTAssertFalse(manager.isRemembered("11:22:33:44:55:66"))

        XCTAssertTrue(manager.isAutoConnectEnabled(for: "AA:BB:CC:DD:EE:01"))
        XCTAssertTrue(manager.isAutoConnectEnabled(for: "aabbccddee01"))
        XCTAssertFalse(manager.isAutoConnectEnabled(for: canonicalB))

        XCTAssertTrue(manager.isHidden("11:22:33:44:55:66"))
        XCTAssertTrue(manager.isHidden("112233445566"))
        XCTAssertFalse(manager.isHidden("AA:BB:CC:DD:EE:01"))

        // forget(_:) removes remembered device regardless of address formatting.
        manager.forget("AA:BB:CC:DD:EE:01")
        XCTAssertFalse(manager.isRemembered(canonicalA))
        XCTAssertTrue(manager.remembered.isEmpty)
    }

    @MainActor
    func testBluetoothManagerRunNormalizesAddressForBusyAndDeviceProvider() async {
        let canonical = "aa-bb-cc-dd-ee-01"
        var providedAddresses: [String] = []
        var openContinuation: CheckedContinuation<IOReturn, Never>?
        let device = StubDeviceController(address: "AA:BB:CC:DD:EE:01", name: nil)
        device.openHandler = {
            await withCheckedContinuation { continuation in
                openContinuation = continuation
            }
        }

        let manager = BluetoothManager(
            powerChecker: StubPowerChecker(isBluetoothPoweredOn: true),
            deviceProvider: { addr in
                providedAddresses.append(addr)
                return device
            },
            remembered: [
                RememberedDevice(address: canonical, name: "Magic Trackpad"),
            ]
        )

        manager.connect("AA:BB:CC:DD:EE:01")
        XCTAssertEqual(providedAddresses, [canonical])
        XCTAssertEqual(manager.busy, [canonical])
        XCTAssertEqual(manager.status, "Connecting Magic Trackpad…")

        // A second call with a different MAC format for the same device must be deduplicated by busy.
        manager.connect("aabbccddee01")
        XCTAssertEqual(providedAddresses, [canonical])

        // Wait until openHandler has stored the continuation, then finish it.
        for _ in 0..<20 where openContinuation == nil {
            await Task.yield()
        }
        device.connected = true
        openContinuation?.resume(returning: kIOReturnSuccess)

        for _ in 0..<20 where !manager.busy.isEmpty {
            await Task.yield()
        }
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(manager.status, "Connected Magic Trackpad")
    }
}
