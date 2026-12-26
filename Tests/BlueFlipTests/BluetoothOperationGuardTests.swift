import Combine
import Foundation
import IOBluetooth
import XCTest
@testable import BlueFlip

@MainActor
private final class MockBluetoothPowerChecker: BluetoothPowerChecking {
    var isBluetoothPoweredOn: Bool

    init(isBluetoothPoweredOn: Bool) {
        self.isBluetoothPoweredOn = isBluetoothPoweredOn
    }
}

@MainActor
private final class MockBluetoothDeviceController: BluetoothDeviceControlling {
    let addressString: String?
    let name: String?
    var connected: Bool
    var paired: Bool

    private(set) var openCalls: [TimeInterval] = []
    private(set) var closeCallCount = 0
    private(set) var pairCalls: [TimeInterval] = []
    private(set) var unpairCallCount = 0

    var openHandler: ((Int) async -> IOReturn)?
    var closeHandler: (() -> IOReturn)?
    var pairHandler: ((Int) async -> IOReturn)?
    var unpairHandler: (() throws -> Void)?
    var unpairClearsPaired = true

    init(
        address: String,
        name: String? = "Keychron K2",
        connected: Bool = false,
        paired: Bool = true
    ) {
        self.addressString = address
        self.name = name
        self.connected = connected
        self.paired = paired
    }

    func isConnected() -> Bool { connected }
    func isPaired() -> Bool { paired }

    func openConnection(timeout: TimeInterval) async -> IOReturn {
        openCalls.append(timeout)
        if let openHandler {
            return await openHandler(openCalls.count)
        }
        return ioReturnTimeout
    }

    @discardableResult
    func closeConnection() -> IOReturn {
        closeCallCount += 1
        if let closeHandler {
            return closeHandler()
        }
        connected = false
        return kIOReturnSuccess
    }

    func pair(timeout: TimeInterval) async -> IOReturn {
        pairCalls.append(timeout)
        if let pairHandler {
            return await pairHandler(pairCalls.count)
        }
        return ioReturnTimeout
    }

    func unpair() throws {
        unpairCallCount += 1
        if let unpairHandler {
            try unpairHandler()
        }
        if unpairClearsPaired {
            paired = false
        }
    }
}

@MainActor
final class BluetoothOperationGuardTests: XCTestCase {
    private let sampleAddress = "aa-bb-cc-dd-ee-ff"
    /// Bluetooth HCI error code `ConnectionAlreadyExists` (`0x0B`).
    private let connectionAlreadyExists: IOReturn = 0x0B

    func testOperationGuardPureDecisions() {
        XCTAssertEqual(
            BluetoothOperationGuard.preflightError(isBluetoothPoweredOn: false),
            "Bluetooth is turned off. Turn on Bluetooth to connect or switch devices."
        )
        XCTAssertNil(BluetoothOperationGuard.preflightError(isBluetoothPoweredOn: true))
        XCTAssertFalse(BluetoothOperationGuard.canUnpairAfterFailedReconnect(isBluetoothPoweredOn: false))
        XCTAssertTrue(BluetoothOperationGuard.canUnpairAfterFailedReconnect(isBluetoothPoweredOn: true))
    }

    func testConnectFailsFastWhenBluetoothIsOff() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: false)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)
        var lookupCount = 0
        var notifications: [(String, Bool)] = []

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in
                lookupCount += 1
                return device
            },
            onStatusChange: { text, notify in
                notifications.append((text, notify))
            }
        )

        manager.connect(sampleAddress)

        XCTAssertFalse(manager.isBluetoothPoweredOn)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(lookupCount, 0)
        XCTAssertTrue(device.openCalls.isEmpty)
        XCTAssertEqual(device.unpairCallCount, 0)
        XCTAssertEqual(
            manager.status,
            "Bluetooth is turned off. Turn on Bluetooth to connect or switch devices."
        )
        XCTAssertEqual(notifications.count, 1)
        XCTAssertEqual(notifications[0].0, manager.status)
        XCTAssertTrue(notifications[0].1)
    }

    func testDisconnectFailsFastWhenBluetoothIsOff() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: false)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: true, paired: true)
        var lookupCount = 0
        var notifications: [(String, Bool)] = []

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in
                lookupCount += 1
                return device
            },
            onStatusChange: { text, notify in
                notifications.append((text, notify))
            }
        )

        manager.disconnect(sampleAddress)

        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(lookupCount, 0)
        XCTAssertEqual(device.closeCallCount, 0)
        XCTAssertEqual(device.unpairCallCount, 0)
        XCTAssertEqual(
            manager.status,
            "Bluetooth is turned off. Turn on Bluetooth to connect or switch devices."
        )
        XCTAssertEqual(notifications.last?.1, true)
    }

    func testReleaseFailsFastWhenBluetoothIsOffWithoutUnpairing() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: false)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: true, paired: true)
        var lookupCount = 0
        var notifications: [(String, Bool)] = []

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in
                lookupCount += 1
                return device
            },
            onStatusChange: { text, notify in
                notifications.append((text, notify))
            }
        )

        manager.release(sampleAddress)

        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(lookupCount, 0)
        XCTAssertEqual(device.closeCallCount, 0)
        XCTAssertEqual(device.unpairCallCount, 0)
        XCTAssertTrue(device.paired)
        XCTAssertEqual(
            manager.status,
            "Bluetooth is turned off. Turn on Bluetooth to connect or switch devices."
        )
        XCTAssertEqual(notifications.last?.1, true)
    }

    func testGrabFailsFastWhenBluetoothIsOffWithoutUnpairing() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: false)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)
        var lookupCount = 0
        var notifications: [(String, Bool)] = []

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in
                lookupCount += 1
                return device
            },
            onStatusChange: { text, notify in
                notifications.append((text, notify))
            }
        )

        manager.grab(sampleAddress)

        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(lookupCount, 0)
        XCTAssertTrue(device.openCalls.isEmpty)
        XCTAssertEqual(device.unpairCallCount, 0)
        XCTAssertTrue(device.pairCalls.isEmpty)
        XCTAssertTrue(device.paired)
        XCTAssertEqual(
            manager.status,
            "Bluetooth is turned off. Turn on Bluetooth to connect or switch devices."
        )
        XCTAssertEqual(notifications.last?.1, true)
    }

    func testGrabPrimaryAndReleasePrimaryFailFastWhenBluetoothIsOff() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: false)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)
        var lookupCount = 0

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in
                lookupCount += 1
                return device
            },
            remembered: [RememberedDevice(address: sampleAddress, name: "Keychron K2")]
        )

        manager.grabPrimary()
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(lookupCount, 0)
        XCTAssertEqual(device.unpairCallCount, 0)
        XCTAssertEqual(
            manager.status,
            "Bluetooth is turned off. Turn on Bluetooth to connect or switch devices."
        )

        manager.releasePrimary()
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(lookupCount, 0)
        XCTAssertEqual(device.unpairCallCount, 0)
        XCTAssertEqual(
            manager.status,
            "Bluetooth is turned off. Turn on Bluetooth to connect or switch devices."
        )
    }

    func testGrabDoesNotUnpairWhenBluetoothTurnsOffDuringReconnectAttempt() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)
        device.openHandler = { _ in
            // Simulate radio powering off while openConnection is in flight.
            power.isBluetoothPoweredOn = false
            return ioReturnTimeout
        }

        let finishedExp = expectation(description: "grab finishes with radio-off error")
        var finalNotification: (String, Bool)?

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            onStatusChange: { text, notify in
                if notify {
                    finalNotification = (text, notify)
                    finishedExp.fulfill()
                }
            }
        )

        manager.grab(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        XCTAssertEqual(device.openCalls.count, 1)
        XCTAssertEqual(device.unpairCallCount, 0)
        XCTAssertTrue(device.pairCalls.isEmpty)
        XCTAssertTrue(device.paired)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(
            finalNotification?.0,
            "Bluetooth is turned off. Turn on Bluetooth and try again."
        )
        XCTAssertEqual(finalNotification?.1, true)
        XCTAssertEqual(
            manager.status,
            "Bluetooth is turned off. Turn on Bluetooth and try again."
        )
    }

    func testGrabUnpairsAndRepairsWhenBluetoothRemainsOnAndReconnectFails() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)
        device.openHandler = { attempt in
            if attempt == 1 {
                return ioReturnTimeout
            }
            device.connected = true
            return kIOReturnSuccess
        }
        device.pairHandler = { _ in
            device.paired = true
            return kIOReturnSuccess
        }

        let finishedExp = expectation(description: "grab completes pairing when Bluetooth stays on")
        var finalStatus: String?

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            onStatusChange: { text, notify in
                if notify {
                    finalStatus = text
                    finishedExp.fulfill()
                }
            }
        )

        manager.grab(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        XCTAssertEqual(device.openCalls.count, 2)
        XCTAssertEqual(device.unpairCallCount, 1)
        XCTAssertEqual(device.pairCalls.count, 1)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(finalStatus, "Grabbed Keychron K2")
    }

    func testGrabStopsPairingLoopWhenBluetoothTurnsOffAfterUnpair() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)
        device.openHandler = { _ in ioReturnTimeout }
        device.unpairHandler = {
            power.isBluetoothPoweredOn = false
        }

        let finishedExp = expectation(description: "grab aborts pairing loop when radio turns off")
        var finalStatus: String?

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            pairDeadline: 25,
            onStatusChange: { text, notify in
                if notify {
                    finalStatus = text
                    finishedExp.fulfill()
                }
            }
        )

        manager.grab(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        XCTAssertEqual(device.unpairCallCount, 1)
        XCTAssertTrue(device.pairCalls.isEmpty)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(
            finalStatus,
            "Bluetooth is turned off. Turn on Bluetooth and try again."
        )
    }

    func testConnectSucceedsWhenOpenConnectionReturnsConnectionAlreadyExistsAndDeviceIsConnected() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)
        let errorCode = connectionAlreadyExists
        device.openHandler = { _ in
            device.connected = true
            return errorCode
        }

        let finishedExp = expectation(description: "connect succeeds when device is already connected")
        var finalNotification: (String, Bool)?

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            onStatusChange: { text, notify in
                if notify {
                    finalNotification = (text, notify)
                    finishedExp.fulfill()
                }
            }
        )

        manager.connect(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        XCTAssertEqual(device.openCalls.count, 1)
        XCTAssertEqual(device.unpairCallCount, 0)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(finalNotification?.0, "Connected Keychron K2")
        XCTAssertEqual(finalNotification?.1, true)
        XCTAssertEqual(manager.status, "Connected Keychron K2")
    }

    func testConnectFailsWhenOpenConnectionReturnsNonSuccessAndDeviceRemainsDisconnected() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)
        let errorCode = connectionAlreadyExists
        device.openHandler = { _ in errorCode }

        let finishedExp = expectation(description: "connect fails when device is not connected")
        var finalStatus: String?

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            onStatusChange: { text, notify in
                if notify {
                    finalStatus = text
                    finishedExp.fulfill()
                }
            }
        )

        manager.connect(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        XCTAssertEqual(device.openCalls.count, 1)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(finalStatus, "Could not connect (0x0000000B)")
        XCTAssertEqual(manager.status, "Could not connect (0x0000000B)")
    }

    func testGrabSucceedsWithoutUnpairingWhenOpenConnectionReturnsConnectionAlreadyExistsAndDeviceIsConnected() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)
        let errorCode = connectionAlreadyExists
        device.openHandler = { _ in
            device.connected = true
            return errorCode
        }

        let finishedExp = expectation(description: "grab succeeds without unpairing when device connects concurrently")
        var finalNotification: (String, Bool)?

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            onStatusChange: { text, notify in
                if notify {
                    finalNotification = (text, notify)
                    finishedExp.fulfill()
                }
            }
        )

        manager.grab(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        XCTAssertEqual(device.openCalls.count, 1)
        XCTAssertEqual(device.unpairCallCount, 0)
        XCTAssertTrue(device.pairCalls.isEmpty)
        XCTAssertTrue(device.paired)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(finalNotification?.0, "Connected Keychron K2")
        XCTAssertEqual(finalNotification?.1, true)
        XCTAssertEqual(manager.status, "Connected Keychron K2")
    }

    func testReleaseShortCircuitsWhenDeviceIsAlreadyUnpaired() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: false)

        let finishedExp = expectation(description: "release short-circuits for unpaired device")
        var finalNotification: (String, Bool)?

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            postReleaseDelay: .seconds(5),
            onStatusChange: { text, notify in
                if notify {
                    finalNotification = (text, notify)
                    finishedExp.fulfill()
                }
            }
        )

        manager.release(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 1.0)

        XCTAssertEqual(device.closeCallCount, 0)
        XCTAssertEqual(device.unpairCallCount, 0)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(finalNotification?.0, "Keychron K2 is already unpaired")
        XCTAssertEqual(finalNotification?.1, true)
        XCTAssertEqual(manager.status, "Keychron K2 is already unpaired")
        XCTAssertFalse(manager.status.contains("Released"))
    }

    func testReleaseThrowsErrorWhenDeviceRemainsPairedAfterUnpair() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: true, paired: true)
        device.unpairClearsPaired = false

        let finishedExp = expectation(description: "release reports error when unpair leaves device paired")
        var finalNotification: (String, Bool)?

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            onStatusChange: { text, notify in
                if notify {
                    finalNotification = (text, notify)
                    finishedExp.fulfill()
                }
            }
        )

        manager.release(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        XCTAssertEqual(device.closeCallCount, 1)
        XCTAssertEqual(device.unpairCallCount, 1)
        XCTAssertTrue(device.paired)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(
            finalNotification?.0,
            "Could not unpair Keychron K2. Remove it in System Settings → Bluetooth, then try again."
        )
        XCTAssertEqual(finalNotification?.1, true)
        XCTAssertEqual(
            manager.status,
            "Could not unpair Keychron K2. Remove it in System Settings → Bluetooth, then try again."
        )
    }

    func testReleaseSucceedsWhenDeviceBecomesUnpairedAfterUnpair() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: true, paired: true)

        let finishedExp = expectation(description: "release succeeds once device is unpaired")
        var finalNotification: (String, Bool)?

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            onStatusChange: { text, notify in
                if notify {
                    finalNotification = (text, notify)
                    finishedExp.fulfill()
                }
            }
        )

        manager.release(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        XCTAssertEqual(device.closeCallCount, 1)
        XCTAssertEqual(device.unpairCallCount, 1)
        XCTAssertFalse(device.connected)
        XCTAssertFalse(device.paired)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(finalNotification?.0, "Released Keychron K2 — grab it on the other Mac")
        XCTAssertEqual(finalNotification?.1, true)
        XCTAssertEqual(manager.status, "Released Keychron K2 — grab it on the other Mac")
    }

    func testReleaseAttemptsUnpairEvenWhenCloseConnectionFailsWhileStillConnected() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: true, paired: true)
        device.closeHandler = { ioReturnTimeout }

        let finishedExp = expectation(description: "release still attempts unpair if closeConnection fails")
        var finalStatus: String?

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            onStatusChange: { text, notify in
                if notify {
                    finalStatus = text
                    finishedExp.fulfill()
                }
            }
        )

        manager.release(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        XCTAssertEqual(device.closeCallCount, 1)
        XCTAssertEqual(device.unpairCallCount, 1)
        XCTAssertFalse(device.paired)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(finalStatus, "Released Keychron K2 — grab it on the other Mac")
    }

    func testGrabReportsOpenConnectionFailureCodeInsteadOfSuccessWhenPairSucceedsAndConnectFails() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: false)
        device.pairHandler = { _ in
            device.paired = true
            return kIOReturnSuccess
        }
        device.openHandler = { _ in ioReturnTimeout }

        let finishedExp = expectation(description: "grab fails with connection error code, not 0x00000000")
        var finalNotification: (String, Bool)?

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            pairRetryDelay: .milliseconds(50),
            pairDeadline: 0.03,
            onStatusChange: { text, notify in
                if notify {
                    finalNotification = (text, notify)
                    finishedExp.fulfill()
                }
            }
        )

        manager.grab(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        XCTAssertEqual(device.pairCalls.count, 1)
        XCTAssertEqual(device.openCalls.count, 1)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(finalNotification?.1, true)
        XCTAssertEqual(
            finalNotification?.0,
            "Could not pair Keychron K2 (0xE00002D6). Release it on the other Mac, or switch it off and on, then try again."
        )
        XCTAssertFalse(manager.status.contains("0x00000000"))
        XCTAssertTrue(manager.status.contains("0xE00002D6"))
    }

    func testRefreshEmitsNoObjectWillChangeWhenPairedDevicesAreUnchanged() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let secondAddress = "11-22-33-44-55-66"
        var snapshot = [
            DeviceInfo(
                address: sampleAddress,
                name: "Keychron K2",
                isConnected: true,
                category: .input,
                symbolName: "keyboard"
            ),
            DeviceInfo(
                address: secondAddress,
                name: "AirPods Pro",
                isConnected: false,
                category: .audio,
                symbolName: "airpodspro"
            ),
        ]

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil },
            pairedDevicesProvider: { snapshot },
            remembered: [
                RememberedDevice(
                    address: sampleAddress,
                    name: "Keychron K2",
                    category: .input,
                    symbolName: "keyboard"
                ),
            ]
        )

        // Initial populate
        manager.refresh()
        XCTAssertEqual(manager.paired.map(\.address), [secondAddress, sampleAddress])

        var changeCount = 0
        let cancellable = manager.objectWillChange.sink {
            changeCount += 1
        }
        defer { cancellable.cancel() }

        // Repeated refreshes with identical state (including reversed raw order) emit nothing
        manager.refresh()
        snapshot.reverse()
        manager.refresh()
        manager.refresh()

        XCTAssertEqual(changeCount, 0)
        XCTAssertEqual(manager.paired.map(\.address), [secondAddress, sampleAddress])
    }

    func testRefreshEmitsObjectWillChangeAndUpdatesPairedWhenConnectionStateChanges() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        var isConnected = false

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil },
            pairedDevicesProvider: { [sampleAddress] in
                [
                    DeviceInfo(
                        address: sampleAddress,
                        name: "Keychron K2",
                        isConnected: isConnected,
                        category: .input,
                        symbolName: "keyboard"
                    ),
                ]
            }
        )

        manager.refresh()
        XCTAssertEqual(manager.paired.first?.isConnected, false)

        var changeCount = 0
        let cancellable = manager.objectWillChange.sink {
            changeCount += 1
        }
        defer { cancellable.cancel() }

        // No change yet
        manager.refresh()
        XCTAssertEqual(changeCount, 0)

        // Transition to connected
        isConnected = true
        manager.refresh()
        XCTAssertEqual(changeCount, 1)
        XCTAssertEqual(manager.paired.first?.isConnected, true)

        // Idle while connected
        manager.refresh()
        XCTAssertEqual(changeCount, 1)

        // Transition back to disconnected
        isConnected = false
        manager.refresh()
        XCTAssertEqual(changeCount, 2)
        XCTAssertEqual(manager.paired.first?.isConnected, false)
    }

    func testRefreshBatchesRememberedMetadataUpdatesIntoSingleChange() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let pairedSnapshot = [
            DeviceInfo(
                address: sampleAddress,
                name: "Keychron K2 Pro",
                isConnected: false,
                category: .input,
                symbolName: "keyboard"
            ),
        ]

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil },
            pairedDevicesProvider: { pairedSnapshot },
            remembered: [
                RememberedDevice(
                    address: sampleAddress,
                    name: "Old Name",
                    category: nil,
                    symbolName: nil
                ),
            ]
        )

        var changeCount = 0
        let cancellable = manager.objectWillChange.sink {
            changeCount += 1
        }
        defer { cancellable.cancel() }

        // 1 emission for `paired`, 1 batched emission for all 3 updated `remembered` fields (not 3 separate ones)
        manager.refresh()
        XCTAssertEqual(changeCount, 2)
        XCTAssertEqual(manager.remembered.first?.name, "Keychron K2 Pro")
        XCTAssertEqual(manager.remembered.first?.category, .input)
        XCTAssertEqual(manager.remembered.first?.symbolName, "keyboard")

        // Subsequent idle refreshes emit nothing
        manager.refresh()
        manager.refresh()
        XCTAssertEqual(changeCount, 2)
    }

    func testRefreshRegistersDisconnectNotificationsWithoutDuplicatesAndPrunesDisconnected() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let secondAddress = "11-22-33-44-55-66"
        var connectedA = true
        var connectedB = false
        var registeredAddresses: [String] = []

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil },
            pairedDevicesProvider: { [sampleAddress] in
                [
                    DeviceInfo(
                        address: sampleAddress,
                        name: "Keychron K2",
                        isConnected: connectedA,
                        category: .input,
                        symbolName: "keyboard"
                    ),
                    DeviceInfo(
                        address: secondAddress,
                        name: "AirPods Pro",
                        isConnected: connectedB,
                        category: .audio,
                        symbolName: "airpodspro"
                    ),
                ]
            },
            disconnectNotificationRegistrar: { address in
                registeredAddresses.append(address)
                return true
            }
        )

        // Startup refresh registers already-connected device A only
        manager.refresh()
        XCTAssertEqual(registeredAddresses, [sampleAddress])
        XCTAssertEqual(manager.disconnectNotificationAddresses, [sampleAddress])

        // Repeated refresh while connected does not duplicate registration
        manager.refresh()
        XCTAssertEqual(registeredAddresses, [sampleAddress])

        // Newly connected device B gets registered on refresh
        connectedB = true
        manager.refresh()
        XCTAssertEqual(registeredAddresses, [sampleAddress, secondAddress])
        XCTAssertEqual(manager.disconnectNotificationAddresses, [sampleAddress, secondAddress])

        // Disconnected device A is pruned from tracking
        connectedA = false
        manager.refresh()
        XCTAssertEqual(manager.disconnectNotificationAddresses, [secondAddress])

        // Reconnecting device A registers a fresh disconnect notification
        connectedA = true
        manager.refresh()
        XCTAssertEqual(registeredAddresses, [sampleAddress, secondAddress, sampleAddress])
        XCTAssertEqual(manager.disconnectNotificationAddresses, [sampleAddress, secondAddress])
    }
}
