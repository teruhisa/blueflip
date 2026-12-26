import Combine
import CoreBluetooth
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
private final class MockBluetoothAuthorizationChecker: BluetoothAuthorizationChecking {
    var isBluetoothPermissionDenied: Bool

    init(isBluetoothPermissionDenied: Bool) {
        self.isBluetoothPermissionDenied = isBluetoothPermissionDenied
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
        XCTAssertEqual(finalStatus, "Could not connect Keychron K2: connection failed (0x0000000B)")
        XCTAssertEqual(manager.status, "Could not connect Keychron K2: connection failed (0x0000000B)")
        XCTAssertTrue(manager.statusIsError)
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
            "Could not pair Keychron K2: timed out — make sure the device is powered on and in range. Release it on the other Mac, or switch it off and on, then try again."
        )
        XCTAssertFalse(manager.status.contains("0x00000000"))
        XCTAssertFalse(manager.status.contains("0xE00002D6"))
        XCTAssertTrue(manager.statusIsError)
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

    func testHideDeviceRemovesFromAutoConnectAndCancelsWakeProbing() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let prober = MockWakeProber(
            pairedAddresses: [sampleAddress],
            connectedAddresses: []
        )
        let probeStartedExp = expectation(description: "wake probe starts for device")
        var probeContinuation: CheckedContinuation<IOReturn, Never>?
        prober.openHandler = { _ in
            probeStartedExp.fulfill()
            return await withCheckedContinuation { continuation in
                probeContinuation = continuation
            }
        }

        let connector = WakeAutoConnector(
            prober: prober,
            config: .init(
                settleDelay: 0,
                powerWaitAttempts: 1,
                powerWaitInterval: 0,
                maxRounds: 2,
                connectTimeout: 1,
                retryDelay: 0
            )
        )

        var statusMessages: [String] = []
        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil },
            pairedDevicesProvider: { [sampleAddress] in
                [
                    DeviceInfo(
                        address: sampleAddress,
                        name: "AirPods Pro",
                        isConnected: false,
                        category: .audio,
                        symbolName: "airpodspro"
                    ),
                ]
            },
            autoConnectOnWake: true,
            autoConnectAddresses: [sampleAddress],
            wakeAutoConnector: connector,
            isMacActive: { true },
            onStatusChange: { text, _ in
                statusMessages.append(text)
            }
        )

        manager.handleSystemWake()
        await fulfillment(of: [probeStartedExp], timeout: 2.0)

        XCTAssertEqual(manager.wakeProbing, [sampleAddress])
        XCTAssertTrue(manager.autoConnectAddresses.contains(sampleAddress))

        manager.hideDevice(sampleAddress)

        XCTAssertTrue(manager.isHidden(sampleAddress))
        XCTAssertFalse(manager.autoConnectAddresses.contains(sampleAddress))
        XCTAssertTrue(manager.activeAutoConnectAddresses.isEmpty)
        XCTAssertTrue(manager.wakeProbing.isEmpty)

        // Even if the in-flight openConnection resolves with success after hiding,
        // the cancelled probe must not report auto-connected or start another round.
        probeContinuation?.resume(returning: kIOReturnSuccess)
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(prober.openedAddresses, [sampleAddress])
        XCTAssertTrue(statusMessages.isEmpty)
        XCTAssertTrue(manager.wakeProbing.isEmpty)
    }

    func testOrphanedAndHiddenAutoConnectAddressesExcludedFromActiveSetWakeAndMenuBarState() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let orphanedAddress = "99-88-77-66-55-44"
        let hiddenAutoConnectAddress = "22-33-44-55-66-77"
        let visibleConnectedAddress = "11-22-33-44-55-66"

        let prober = MockWakeProber(
            pairedAddresses: [hiddenAutoConnectAddress, visibleConnectedAddress],
            connectedAddresses: [visibleConnectedAddress]
        )
        let connector = WakeAutoConnector(
            prober: prober,
            config: .init(
                settleDelay: 0,
                powerWaitAttempts: 1,
                powerWaitInterval: 0,
                maxRounds: 1,
                connectTimeout: 1,
                retryDelay: 0
            )
        )

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil },
            pairedDevicesProvider: {
                [
                    DeviceInfo(
                        address: visibleConnectedAddress,
                        name: "Keychron K2",
                        isConnected: true,
                        category: .input,
                        symbolName: "keyboard"
                    ),
                    DeviceInfo(
                        address: hiddenAutoConnectAddress,
                        name: "Old Headset",
                        isConnected: false,
                        category: .audio,
                        symbolName: "headphones"
                    ),
                ]
            },
            hiddenAddresses: [hiddenAutoConnectAddress],
            autoConnectOnWake: true,
            autoConnectAddresses: [orphanedAddress, hiddenAutoConnectAddress],
            wakeAutoConnector: connector,
            isMacActive: { true }
        )

        manager.refresh()

        // Orphaned and hidden non-remembered addresses are excluded from activeAutoConnectAddresses
        // so empty-selection onboarding state is not suppressed.
        XCTAssertEqual(manager.autoConnectAddresses, [orphanedAddress, hiddenAutoConnectAddress])
        XCTAssertTrue(manager.activeAutoConnectAddresses.isEmpty)

        // Menu bar active connection falls back to non-hidden connected paired devices.
        XCTAssertTrue(manager.hasActiveConnection)

        // System wake does not probe orphaned or hidden non-remembered devices.
        manager.handleSystemWake()
        for _ in 0..<5 {
            await Task.yield()
        }
        XCTAssertTrue(prober.openedAddresses.isEmpty)

        // Enabling auto-connect on a visible paired device includes it in activeAutoConnectAddresses.
        manager.toggleAutoConnect(for: visibleConnectedAddress)
        XCTAssertEqual(manager.activeAutoConnectAddresses, [visibleConnectedAddress])
        XCTAssertTrue(manager.hasActiveConnection)

        // A remembered (even unpaired) device is included in activeAutoConnectAddresses
        // and scopes hasActiveConnection to tracked devices rather than falling back.
        let rememberedUnpairedAddress = "aa-11-bb-22-cc-33"
        manager.toggleAutoConnect(for: visibleConnectedAddress)
        manager.remember(address: rememberedUnpairedAddress, name: "Magic Trackpad")
        manager.toggleAutoConnect(for: rememberedUnpairedAddress)
        XCTAssertEqual(manager.activeAutoConnectAddresses, [rememberedUnpairedAddress])
        XCTAssertFalse(manager.hasActiveConnection)
    }

    func testAutoConnectButtonPresentationForPairedAndUnpairedDevices() {
        let unpairedEnabledOn = AutoConnectButtonPresentation(
            isPaired: false,
            isEnabled: true,
            autoConnectOnWake: true
        )
        XCTAssertEqual(unpairedEnabledOn.symbolName, "bolt.fill")
        XCTAssertEqual(unpairedEnabledOn.tone, .secondary)
        XCTAssertEqual(
            unpairedEnabledOn.helpText,
            "Will auto-connect on wake once paired on this Mac (click to disable)"
        )

        let unpairedEnabledOff = AutoConnectButtonPresentation(
            isPaired: false,
            isEnabled: true,
            autoConnectOnWake: false
        )
        XCTAssertEqual(unpairedEnabledOff.symbolName, "bolt.fill")
        XCTAssertEqual(unpairedEnabledOff.tone, .secondary)
        XCTAssertEqual(
            unpairedEnabledOff.helpText,
            "Will auto-connect on wake once paired on this Mac (click to disable)"
        )

        let unpairedDisabled = AutoConnectButtonPresentation(
            isPaired: false,
            isEnabled: false,
            autoConnectOnWake: true
        )
        XCTAssertEqual(unpairedDisabled.symbolName, "bolt")
        XCTAssertEqual(unpairedDisabled.tone, .muted)
        XCTAssertEqual(unpairedDisabled.helpText, "Auto-connect on wake once paired")

        let pairedEnabledOn = AutoConnectButtonPresentation(
            isPaired: true,
            isEnabled: true,
            autoConnectOnWake: true
        )
        XCTAssertEqual(pairedEnabledOn.symbolName, "bolt.fill")
        XCTAssertEqual(pairedEnabledOn.tone, .accent)
        XCTAssertEqual(pairedEnabledOn.helpText, "Auto-connects when Mac wakes (click to disable)")

        let pairedEnabledOff = AutoConnectButtonPresentation(
            isPaired: true,
            isEnabled: true,
            autoConnectOnWake: false
        )
        XCTAssertEqual(pairedEnabledOff.symbolName, "bolt.fill")
        XCTAssertEqual(pairedEnabledOff.tone, .secondary)
        XCTAssertEqual(
            pairedEnabledOff.helpText,
            "Selected for wake auto-connect (turn on 'Auto-connect on wake' below)"
        )

        let pairedDisabled = AutoConnectButtonPresentation(
            isPaired: true,
            isEnabled: false,
            autoConnectOnWake: true
        )
        XCTAssertEqual(pairedDisabled.symbolName, "bolt")
        XCTAssertEqual(pairedDisabled.tone, .muted)
        XCTAssertEqual(pairedDisabled.helpText, "Auto-connect when Mac opens")
    }

    func testBluetoothAccessStatePureResolutionAndAuthorizationMapping() {
        XCTAssertEqual(
            BluetoothAccessState.resolve(isBluetoothPoweredOn: true, isPermissionDenied: false),
            .ready
        )
        XCTAssertEqual(
            BluetoothAccessState.resolve(isBluetoothPoweredOn: false, isPermissionDenied: false),
            .poweredOff
        )
        XCTAssertEqual(
            BluetoothAccessState.resolve(isBluetoothPoweredOn: true, isPermissionDenied: true),
            .permissionDenied
        )
        // Permission denied takes precedence even when the Bluetooth radio is also off.
        XCTAssertEqual(
            BluetoothAccessState.resolve(isBluetoothPoweredOn: false, isPermissionDenied: true),
            .permissionDenied
        )

        XCTAssertTrue(CoreBluetoothAuthorizationChecker.isDenied(.denied))
        XCTAssertTrue(CoreBluetoothAuthorizationChecker.isDenied(.restricted))
        XCTAssertFalse(CoreBluetoothAuthorizationChecker.isDenied(.allowedAlways))
        XCTAssertFalse(CoreBluetoothAuthorizationChecker.isDenied(.notDetermined))
    }

    func testBluetoothAccessStateUpdatesOnRefreshWithoutSpuriousObjectWillChange() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let auth = MockBluetoothAuthorizationChecker(isBluetoothPermissionDenied: false)

        let manager = BluetoothManager(
            powerChecker: power,
            authorizationChecker: auth,
            deviceProvider: { _ in nil }
        )

        XCTAssertEqual(manager.bluetoothAccessState, .ready)
        XCTAssertTrue(manager.isBluetoothPoweredOn)

        var changeCount = 0
        let cancellable = manager.objectWillChange.sink {
            changeCount += 1
        }
        defer { cancellable.cancel() }

        // Repeated idle refreshes while ready emit zero objectWillChange events.
        manager.refresh()
        manager.refresh()
        XCTAssertEqual(changeCount, 0)
        XCTAssertEqual(manager.bluetoothAccessState, .ready)

        // Radio powers off -> transitions to .poweredOff with exactly one emission.
        power.isBluetoothPoweredOn = false
        manager.refresh()
        XCTAssertEqual(manager.bluetoothAccessState, .poweredOff)
        XCTAssertFalse(manager.isBluetoothPoweredOn)
        XCTAssertEqual(changeCount, 1)

        // Repeated refreshes while powered off emit nothing.
        manager.refresh()
        manager.refresh()
        XCTAssertEqual(changeCount, 1)

        // Permission becomes denied while radio is still off -> .permissionDenied takes precedence.
        auth.isBluetoothPermissionDenied = true
        manager.refresh()
        XCTAssertEqual(manager.bluetoothAccessState, .permissionDenied)
        XCTAssertEqual(changeCount, 2)

        // Turning Bluetooth back on while still denied keeps .permissionDenied with no spurious emission.
        power.isBluetoothPoweredOn = true
        manager.refresh()
        XCTAssertEqual(manager.bluetoothAccessState, .permissionDenied)
        XCTAssertTrue(manager.isBluetoothPoweredOn)
        XCTAssertEqual(changeCount, 2)

        // Restoring permission while powered on returns to .ready.
        auth.isBluetoothPermissionDenied = false
        manager.refresh()
        XCTAssertEqual(manager.bluetoothAccessState, .ready)
        XCTAssertEqual(changeCount, 3)

        // Denying permission while powered on transitions directly to .permissionDenied.
        auth.isBluetoothPermissionDenied = true
        manager.refresh()
        XCTAssertEqual(manager.bluetoothAccessState, .permissionDenied)
        XCTAssertEqual(changeCount, 4)

        // Restoring permission while radio is off transitions to .poweredOff.
        power.isBluetoothPoweredOn = false
        auth.isBluetoothPermissionDenied = false
        manager.refresh()
        XCTAssertEqual(manager.bluetoothAccessState, .poweredOff)
        XCTAssertEqual(changeCount, 5)
    }

    func testBluetoothAccessBannerPresentationAndEmptyDeviceListMessage() {
        XCTAssertNil(BluetoothAccessBannerPresentation(state: .ready))

        let poweredOff = BluetoothAccessBannerPresentation(state: .poweredOff)
        XCTAssertEqual(poweredOff?.tone, .warning)
        XCTAssertEqual(poweredOff?.symbolName, "exclamationmark.triangle.fill")
        XCTAssertEqual(poweredOff?.title, "Bluetooth is turned off")
        XCTAssertEqual(poweredOff?.subtitle, "Turn on Bluetooth to connect or switch devices.")
        XCTAssertEqual(poweredOff?.actionTitle, "Settings…")
        XCTAssertEqual(
            poweredOff?.settingsURL?.absoluteString,
            "x-apple.systempreferences:com.apple.BluetoothSettings"
        )

        let permissionDenied = BluetoothAccessBannerPresentation(state: .permissionDenied)
        XCTAssertEqual(permissionDenied?.tone, .error)
        XCTAssertEqual(permissionDenied?.symbolName, "lock.fill")
        XCTAssertEqual(permissionDenied?.title, "Bluetooth access denied")
        XCTAssertEqual(
            permissionDenied?.subtitle,
            "Allow BlueFlip in Privacy & Security → Bluetooth."
        )
        XCTAssertEqual(permissionDenied?.actionTitle, "Open Settings")
        XCTAssertEqual(
            permissionDenied?.settingsURL?.absoluteString,
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
        )

        XCTAssertEqual(
            BluetoothAccessBannerPresentation.emptyDeviceListMessage(
                accessState: .permissionDenied,
                hasHiddenPaired: false
            ),
            "Paired devices cannot be listed without Bluetooth permission."
        )
        XCTAssertEqual(
            BluetoothAccessBannerPresentation.emptyDeviceListMessage(
                accessState: .permissionDenied,
                hasHiddenPaired: true
            ),
            "Paired devices cannot be listed without Bluetooth permission."
        )
        XCTAssertEqual(
            BluetoothAccessBannerPresentation.emptyDeviceListMessage(
                accessState: .poweredOff,
                hasHiddenPaired: false
            ),
            "No paired devices"
        )
        XCTAssertEqual(
            BluetoothAccessBannerPresentation.emptyDeviceListMessage(
                accessState: .ready,
                hasHiddenPaired: false
            ),
            "No paired devices"
        )
        XCTAssertEqual(
            BluetoothAccessBannerPresentation.emptyDeviceListMessage(
                accessState: .ready,
                hasHiddenPaired: true
            ),
            "All paired devices are hidden"
        )
    }

    func testSetPrimaryRememberedPromotesSecondaryDevicePreservesOrderAndUpdatesHotkeyTarget() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let addrA = "11-22-33-44-55-66"
        let addrB = "22-33-44-55-66-77"
        let addrC = "33-44-55-66-77-88"

        let deviceA = MockBluetoothDeviceController(address: addrA, name: "Keychron K2", connected: false, paired: true)
        let deviceB = MockBluetoothDeviceController(address: addrB, name: "MX Master 3S", connected: false, paired: true)
        let deviceC = MockBluetoothDeviceController(address: addrC, name: "AirPods Pro", connected: false, paired: true)
        deviceC.openHandler = { _ in
            deviceC.connected = true
            return kIOReturnSuccess
        }

        let devicesByAddress: [String: MockBluetoothDeviceController] = [
            addrA: deviceA,
            addrB: deviceB,
            addrC: deviceC,
        ]
        var requestedAddresses: [String] = []
        var statusEvents: [(String, Bool)] = []
        var pendingNotifyExp: XCTestExpectation?

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { address in
                requestedAddresses.append(address)
                return devicesByAddress[address]
            },
            remembered: [
                RememberedDevice(address: addrA, name: "Keychron K2", category: .input, symbolName: "keyboard"),
                RememberedDevice(address: addrB, name: "MX Master 3S", category: .input, symbolName: "computermouse"),
                RememberedDevice(address: addrC, name: "AirPods Pro", category: .audio, symbolName: "airpodspro"),
            ],
            onStatusChange: { text, notify in
                statusEvents.append((text, notify))
                if notify {
                    pendingNotifyExp?.fulfill()
                }
            }
        )

        XCTAssertEqual(manager.primaryRememberedName, "Keychron K2")

        // Promote index 2 using uppercase colon-delimited MAC format
        manager.setPrimaryRemembered("33:44:55:66:77:88")

        XCTAssertEqual(manager.remembered.map(\.address), [addrC, addrA, addrB])
        XCTAssertEqual(manager.primaryRememberedName, "AirPods Pro")
        XCTAssertEqual(manager.status, "Hotkeys now target AirPods Pro")
        XCTAssertEqual(statusEvents.count, 1)
        XCTAssertEqual(statusEvents[0].0, "Hotkeys now target AirPods Pro")
        XCTAssertFalse(statusEvents[0].1)

        let allGrouped = manager.groupedDevices.flatMap(\.devices)
        XCTAssertEqual(allGrouped.first { $0.address == addrC }?.isPrimarySwitchable, true)
        XCTAssertEqual(allGrouped.first { $0.address == addrA }?.isPrimarySwitchable, false)
        XCTAssertEqual(allGrouped.first { $0.address == addrB }?.isPrimarySwitchable, false)

        // grabPrimary() now targets the promoted device C
        let grabExp = expectation(description: "grabPrimary targets promoted device")
        pendingNotifyExp = grabExp
        manager.grabPrimary()
        await fulfillment(of: [grabExp], timeout: 2.0)

        XCTAssertEqual(requestedAddresses, [addrC])
        XCTAssertEqual(deviceC.openCalls.count, 1)
        XCTAssertTrue(deviceA.openCalls.isEmpty)
        XCTAssertTrue(deviceB.openCalls.isEmpty)
        XCTAssertEqual(manager.status, "Connected AirPods Pro")

        // releasePrimary() also targets the promoted device C
        let releaseExp = expectation(description: "releasePrimary targets promoted device")
        pendingNotifyExp = releaseExp
        manager.releasePrimary()
        await fulfillment(of: [releaseExp], timeout: 2.0)

        XCTAssertEqual(requestedAddresses, [addrC, addrC])
        XCTAssertEqual(deviceC.closeCallCount, 1)
        XCTAssertEqual(deviceC.unpairCallCount, 1)
        XCTAssertEqual(deviceA.unpairCallCount, 0)
        XCTAssertEqual(deviceB.unpairCallCount, 0)
        XCTAssertEqual(manager.status, "Released AirPods Pro — grab it on the other Mac")
    }

    func testSetPrimaryRememberedIsNoOpForAlreadyPrimaryUnknownOrInvalidAddress() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let addrA = "11-22-33-44-55-66"
        let addrB = "22-33-44-55-66-77"
        var statusEvents: [(String, Bool)] = []

        let emptyManager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil }
        )
        XCTAssertNil(emptyManager.primaryRememberedName)
        emptyManager.setPrimaryRemembered(addrA)
        XCTAssertTrue(emptyManager.remembered.isEmpty)
        XCTAssertTrue(emptyManager.status.isEmpty)

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil },
            remembered: [
                RememberedDevice(address: addrA, name: "Keychron K2"),
                RememberedDevice(address: addrB, name: "MX Master 3S"),
            ],
            onStatusChange: { text, notify in
                statusEvents.append((text, notify))
            }
        )

        var changeCount = 0
        let cancellable = manager.objectWillChange.sink {
            changeCount += 1
        }
        defer { cancellable.cancel() }

        // Already primary (canonical and uppercase/colon), unknown valid MAC, malformed, and empty
        manager.setPrimaryRemembered(addrA)
        manager.setPrimaryRemembered("11:22:33:44:55:66")
        manager.setPrimaryRemembered("99-88-77-66-55-44")
        manager.setPrimaryRemembered("not-a-mac")
        manager.setPrimaryRemembered("")

        XCTAssertEqual(manager.remembered.map(\.address), [addrA, addrB])
        XCTAssertEqual(manager.primaryRememberedName, "Keychron K2")
        XCTAssertEqual(changeCount, 0)
        XCTAssertTrue(manager.status.isEmpty)
        XCTAssertTrue(statusEvents.isEmpty)

        // Forgetting the primary advances primaryRememberedName to the next starred device
        manager.forget(addrA)
        XCTAssertEqual(manager.primaryRememberedName, "MX Master 3S")
        manager.forget(addrB)
        XCTAssertNil(manager.primaryRememberedName)
    }

    func testBluetoothErrorFormatterTranslatesKnownAndUnknownCodes() {
        let expectedTimeout = "timed out — make sure the device is powered on and in range"
        XCTAssertEqual(BluetoothErrorFormatter.describe(ioReturnTimeout), expectedTimeout)
        XCTAssertEqual(BluetoothErrorFormatter.describe(0x04), expectedTimeout)
        XCTAssertEqual(BluetoothErrorFormatter.describe(BluetoothErrorFormatter.hciPageTimeout), expectedTimeout)
        XCTAssertEqual(BluetoothErrorFormatter.describe(BluetoothErrorFormatter.hciConnectionTimeout), expectedTimeout)
        XCTAssertEqual(BluetoothErrorFormatter.describe(kIOReturnNotResponding), expectedTimeout)

        let expectedUnavailable = "Bluetooth is unavailable"
        XCTAssertEqual(BluetoothErrorFormatter.describe(kIOReturnNotOpen), expectedUnavailable)
        XCTAssertEqual(BluetoothErrorFormatter.describe(kIOReturnNotAttached), expectedUnavailable)
        XCTAssertEqual(BluetoothErrorFormatter.describe(kIOReturnOffline), expectedUnavailable)
        XCTAssertEqual(BluetoothErrorFormatter.describe(kIOReturnNoDevice), expectedUnavailable)

        let expectedPermission = "Bluetooth permission denied"
        XCTAssertEqual(BluetoothErrorFormatter.describe(kIOReturnNotPermitted), expectedPermission)
        XCTAssertEqual(BluetoothErrorFormatter.describe(kIOReturnNotPrivileged), expectedPermission)

        XCTAssertEqual(
            BluetoothErrorFormatter.describe(ioReturnError),
            "connection failed (0xE00002BC)"
        )
        XCTAssertEqual(
            BluetoothErrorFormatter.describe(connectionAlreadyExists),
            "connection failed (0x0000000B)"
        )
        XCTAssertEqual(
            BluetoothErrorFormatter.describe(0x1234),
            "connection failed (0x00001234)"
        )
    }

    func testCancelOperationCancelsInFlightGrabClearsBusyWithoutErrorOrNotification() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)

        let openStartedExp = expectation(description: "openConnection started")
        var openContinuation: CheckedContinuation<IOReturn, Never>?
        device.openHandler = { _ in
            openStartedExp.fulfill()
            return await withCheckedContinuation { continuation in
                openContinuation = continuation
            }
        }

        var statusEvents: [(String, Bool)] = []
        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            onStatusChange: { text, notify in
                statusEvents.append((text, notify))
            }
        )

        manager.grab(sampleAddress)
        await fulfillment(of: [openStartedExp], timeout: 2.0)

        XCTAssertEqual(manager.busy, [sampleAddress])
        XCTAssertEqual(manager.status, "Grabbing Keychron K2…")
        XCTAssertFalse(manager.statusIsError)

        // Cancel using uppercase colon-delimited format to verify address normalization.
        manager.cancelOperation("AA:BB:CC:DD:EE:FF")

        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(manager.status, "Cancelled Keychron K2")
        XCTAssertFalse(manager.statusIsError)
        XCTAssertEqual(statusEvents.count, 2)
        XCTAssertEqual(statusEvents.last?.0, "Cancelled Keychron K2")
        XCTAssertEqual(statusEvents.last?.1, false)

        // Resuming the cancelled openConnection must not unpair, start pairing, or emit error/notification.
        openContinuation?.resume(returning: ioReturnTimeout)
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(device.unpairCallCount, 0)
        XCTAssertTrue(device.pairCalls.isEmpty)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(manager.status, "Cancelled Keychron K2")
        XCTAssertFalse(manager.statusIsError)
        XCTAssertFalse(statusEvents.contains { $0.1 })
    }

    func testCancelOperationDuringPairingLoopAbortsImmediatelyWithoutErrorOrNotification() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: false)

        let pairStartedExp = expectation(description: "pair started")
        var pairContinuation: CheckedContinuation<IOReturn, Never>?
        device.pairHandler = { _ in
            pairStartedExp.fulfill()
            return await withCheckedContinuation { continuation in
                pairContinuation = continuation
            }
        }

        var statusEvents: [(String, Bool)] = []
        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            pairRetryDelay: .seconds(5),
            pairDeadline: 25,
            onStatusChange: { text, notify in
                statusEvents.append((text, notify))
            }
        )

        manager.grab(sampleAddress)
        await fulfillment(of: [pairStartedExp], timeout: 2.0)

        XCTAssertEqual(manager.busy, [sampleAddress])

        manager.cancelOperation(sampleAddress)

        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(manager.status, "Cancelled Keychron K2")
        XCTAssertFalse(manager.statusIsError)

        pairContinuation?.resume(returning: kIOReturnSuccess)
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(device.pairCalls.count, 1)
        XCTAssertTrue(device.openCalls.isEmpty)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(manager.status, "Cancelled Keychron K2")
        XCTAssertFalse(manager.statusIsError)
        XCTAssertFalse(statusEvents.contains { $0.1 })
    }

    func testCancelOperationAllowsImmediateRestartWithoutStaleTaskClobberingNewOperation() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)

        let firstStartedExp = expectation(description: "first grab openConnection started")
        let secondStartedExp = expectation(description: "second grab openConnection started")
        let secondFinishedExp = expectation(description: "second grab succeeded")
        var firstContinuation: CheckedContinuation<IOReturn, Never>?
        var secondContinuation: CheckedContinuation<IOReturn, Never>?

        device.openHandler = { attempt in
            if attempt == 1 {
                firstStartedExp.fulfill()
                return await withCheckedContinuation { continuation in
                    firstContinuation = continuation
                }
            }
            secondStartedExp.fulfill()
            return await withCheckedContinuation { continuation in
                secondContinuation = continuation
            }
        }

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            onStatusChange: { text, notify in
                if notify && text == "Connected Keychron K2" {
                    secondFinishedExp.fulfill()
                }
            }
        )

        manager.grab(sampleAddress)
        await fulfillment(of: [firstStartedExp], timeout: 2.0)

        manager.cancelOperation(sampleAddress)
        XCTAssertTrue(manager.busy.isEmpty)

        // Immediately start a second grab on the same address before the first task unwinds.
        manager.grab(sampleAddress)
        await fulfillment(of: [secondStartedExp], timeout: 2.0)
        XCTAssertEqual(manager.busy, [sampleAddress])

        // Let the cancelled first task finish unwinding; it must not clear busy or clobber the second task.
        firstContinuation?.resume(returning: ioReturnTimeout)
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(manager.busy, [sampleAddress])
        XCTAssertEqual(manager.status, "Grabbing Keychron K2…")
        XCTAssertFalse(manager.statusIsError)

        // Complete the second task cleanly.
        device.connected = true
        secondContinuation?.resume(returning: kIOReturnSuccess)
        await fulfillment(of: [secondFinishedExp], timeout: 2.0)

        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(manager.status, "Connected Keychron K2")
        XCTAssertFalse(manager.statusIsError)
        XCTAssertEqual(device.unpairCallCount, 0)
    }

    func testCancelOperationIsNoOpWhenAddressIsNotBusy() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        var statusEvents: [(String, Bool)] = []
        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil },
            onStatusChange: { text, notify in
                statusEvents.append((text, notify))
            }
        )

        manager.cancelOperation(sampleAddress)

        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertTrue(manager.status.isEmpty)
        XCTAssertFalse(manager.statusIsError)
        XCTAssertTrue(statusEvents.isEmpty)
    }

    func testStatusIsErrorLifecycleAndClearStatus() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: false)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)

        var pendingNotifyExp: XCTestExpectation?
        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            onStatusChange: { _, notify in
                if notify {
                    pendingNotifyExp?.fulfill()
                }
            }
        )

        // Initial state is non-error and empty.
        XCTAssertTrue(manager.status.isEmpty)
        XCTAssertFalse(manager.statusIsError)

        // Preflight Bluetooth-off failure sets statusIsError = true.
        manager.connect(sampleAddress)
        XCTAssertEqual(manager.status, BluetoothOperationGuard.radioOffBeforeActionMessage)
        XCTAssertTrue(manager.statusIsError)

        // clearStatus resets both status and statusIsError.
        manager.clearStatus()
        XCTAssertTrue(manager.status.isEmpty)
        XCTAssertFalse(manager.statusIsError)

        // Calling clearStatus when already empty emits no spurious objectWillChange.
        var changeCount = 0
        let cancellable = manager.objectWillChange.sink {
            changeCount += 1
        }
        defer { cancellable.cancel() }
        manager.clearStatus()
        XCTAssertEqual(changeCount, 0)

        // Operation error sets statusIsError = true with plain-English message.
        power.isBluetoothPoweredOn = true
        device.openHandler = { _ in ioReturnTimeout }
        let failExp = expectation(description: "connect fails with timeout")
        pendingNotifyExp = failExp
        manager.connect(sampleAddress)
        await fulfillment(of: [failExp], timeout: 2.0)

        XCTAssertEqual(
            manager.status,
            "Could not connect Keychron K2: timed out — make sure the device is powered on and in range"
        )
        XCTAssertTrue(manager.statusIsError)

        // Subsequent successful operation resets statusIsError = false.
        device.openHandler = { _ in
            device.connected = true
            return kIOReturnSuccess
        }
        let successExp = expectation(description: "connect succeeds")
        pendingNotifyExp = successExp
        manager.connect(sampleAddress)
        await fulfillment(of: [successExp], timeout: 2.0)

        XCTAssertEqual(manager.status, "Connected Keychron K2")
        XCTAssertFalse(manager.statusIsError)

        // clearStatus clears non-error status as well.
        manager.clearStatus()
        XCTAssertTrue(manager.status.isEmpty)
        XCTAssertFalse(manager.statusIsError)
    }

    func testForgetUnpairedDevicePopulatesUndoAndRestoresPrimarySlot() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let secondAddress = "11-22-33-44-55-66"
        let primaryDevice = RememberedDevice(
            address: sampleAddress,
            name: "Keychron K2",
            category: .input,
            symbolName: "keyboard"
        )
        let secondaryDevice = RememberedDevice(
            address: secondAddress,
            name: "MX Master 3",
            category: .input,
            symbolName: "computermouse"
        )
        var statusEvents: [(String, Bool)] = []

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil },
            pairedDevicesProvider: { [] },
            remembered: [primaryDevice, secondaryDevice],
            hiddenAddresses: [sampleAddress],
            onStatusChange: { text, notify in
                statusEvents.append((text, notify))
            }
        )
        manager.refresh()

        XCTAssertNil(manager.lastForgottenUnpaired)
        XCTAssertEqual(manager.primaryRememberedName, "Keychron K2")

        manager.forget(sampleAddress)

        XCTAssertEqual(manager.remembered, [secondaryDevice])
        XCTAssertEqual(manager.primaryRememberedName, "MX Master 3")
        XCTAssertEqual(
            manager.lastForgottenUnpaired,
            ForgottenUnpairedDevice(device: primaryDevice, originalIndex: 0)
        )

        manager.undoForgetUnpaired()

        XCTAssertNil(manager.lastForgottenUnpaired)
        XCTAssertEqual(manager.remembered, [primaryDevice, secondaryDevice])
        XCTAssertEqual(manager.primaryRememberedName, "Keychron K2")
        XCTAssertFalse(manager.isHidden(sampleAddress))
        XCTAssertEqual(manager.status, "Restored Keychron K2")
        XCTAssertFalse(manager.statusIsError)
        XCTAssertEqual(statusEvents.last?.0, "Restored Keychron K2")
        XCTAssertEqual(statusEvents.last?.1, false)
    }

    func testUndoForgetUnpairedRestoresOriginalNonZeroIndexAndClampsIfListShrank() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let first = RememberedDevice(address: "11-11-11-11-11-11", name: "First")
        let second = RememberedDevice(
            address: "22-22-22-22-22-22",
            name: "Second",
            category: .input,
            symbolName: "keyboard"
        )
        let third = RememberedDevice(address: "33-33-33-33-33-33", name: "Third")
        let pairedSecond = DeviceInfo(
            address: second.address,
            name: second.name,
            isConnected: false,
            category: .input,
            symbolName: "keyboard"
        )

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil },
            pairedDevicesProvider: { [pairedSecond] },
            remembered: [first, second, third]
        )
        manager.refresh()

        // Forget unpaired device at index 2 and restore it to its exact original index.
        manager.forget(third.address)
        XCTAssertEqual(
            manager.lastForgottenUnpaired,
            ForgottenUnpairedDevice(device: third, originalIndex: 2)
        )
        XCTAssertEqual(manager.remembered, [first, second])

        manager.undoForgetUnpaired()
        XCTAssertNil(manager.lastForgottenUnpaired)
        XCTAssertEqual(manager.remembered, [first, second, third])

        // Forget unpaired device at index 2 again, then forget paired device at index 1 so list shrinks.
        manager.forget(third.address)
        manager.forget(second.address)
        XCTAssertEqual(manager.remembered, [first])
        XCTAssertEqual(
            manager.lastForgottenUnpaired,
            ForgottenUnpairedDevice(device: third, originalIndex: 2)
        )

        // Undo clamps index 2 -> count (1) safely.
        manager.undoForgetUnpaired()
        XCTAssertNil(manager.lastForgottenUnpaired)
        XCTAssertEqual(manager.remembered, [first, third])
        XCTAssertEqual(manager.status, "Restored Third")
        XCTAssertFalse(manager.statusIsError)
    }

    func testForgetPairedDeviceDoesNotPopulateLastForgottenUnpaired() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let pairedDevice = DeviceInfo(
            address: sampleAddress,
            name: "Keychron K2",
            isConnected: true,
            category: .input,
            symbolName: "keyboard"
        )
        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil },
            pairedDevicesProvider: { [pairedDevice] },
            remembered: [RememberedDevice(address: sampleAddress, name: "Keychron K2")]
        )
        manager.refresh()

        manager.forget(sampleAddress)

        XCTAssertTrue(manager.remembered.isEmpty)
        XCTAssertNil(manager.lastForgottenUnpaired)
    }

    func testDismissUndoForgetClearsPendingUndoWithoutRestoring() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let unpaired = RememberedDevice(address: sampleAddress, name: "Keychron K2")
        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil },
            pairedDevicesProvider: { [] },
            remembered: [unpaired]
        )
        manager.refresh()

        manager.forget(sampleAddress)
        XCTAssertEqual(
            manager.lastForgottenUnpaired,
            ForgottenUnpairedDevice(device: unpaired, originalIndex: 0)
        )

        manager.dismissUndoForget()

        XCTAssertNil(manager.lastForgottenUnpaired)
        XCTAssertTrue(manager.remembered.isEmpty)
        XCTAssertTrue(manager.status.isEmpty)

        // Repeated dismiss when already nil emits no spurious objectWillChange.
        var changeCount = 0
        let cancellable = manager.objectWillChange.sink {
            changeCount += 1
        }
        defer { cancellable.cancel() }
        manager.dismissUndoForget()
        XCTAssertEqual(changeCount, 0)
    }

    func testReRememberingSameAddressClearsLastForgottenUnpaired() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let otherAddress = "11-22-33-44-55-66"
        let unpaired = RememberedDevice(address: sampleAddress, name: "Keychron K2")
        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in nil },
            pairedDevicesProvider: { [] },
            remembered: [unpaired]
        )
        manager.refresh()

        manager.forget(sampleAddress)
        XCTAssertEqual(
            manager.lastForgottenUnpaired,
            ForgottenUnpairedDevice(device: unpaired, originalIndex: 0)
        )

        // Remembering a different device preserves the pending undo banner.
        manager.remember(address: otherAddress, name: "AirPods Pro")
        XCTAssertEqual(
            manager.lastForgottenUnpaired,
            ForgottenUnpairedDevice(device: unpaired, originalIndex: 0)
        )

        // Re-remembering the same address (even in colon-separated uppercase format) clears it.
        manager.remember(address: "AA:BB:CC:DD:EE:FF", name: "Keychron K2")
        XCTAssertNil(manager.lastForgottenUnpaired)
        XCTAssertTrue(manager.isRemembered(sampleAddress))
    }

    func testOperationGuardPreflightErrorByAccessState() {
        XCTAssertNil(BluetoothOperationGuard.preflightError(accessState: .ready))
        XCTAssertEqual(
            BluetoothOperationGuard.preflightError(accessState: .poweredOff),
            BluetoothOperationGuard.radioOffBeforeActionMessage
        )
        XCTAssertEqual(
            BluetoothOperationGuard.preflightError(accessState: .permissionDenied),
            BluetoothOperationGuard.permissionDeniedMessage
        )
    }

    func testActionsFailFastWhenBluetoothPermissionDeniedEvenIfPoweredOn() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let auth = MockBluetoothAuthorizationChecker(isBluetoothPermissionDenied: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)
        var lookupCount = 0
        var notifications: [(String, Bool)] = []

        let manager = BluetoothManager(
            powerChecker: power,
            authorizationChecker: auth,
            deviceProvider: { _ in
                lookupCount += 1
                return device
            },
            remembered: [RememberedDevice(address: sampleAddress, name: "Keychron K2")],
            onStatusChange: { text, notify in
                notifications.append((text, notify))
            }
        )

        XCTAssertTrue(manager.isBluetoothPoweredOn)
        XCTAssertEqual(manager.bluetoothAccessState, .permissionDenied)

        let actions: [(String, () -> Void)] = [
            ("grab", { manager.grab(self.sampleAddress) }),
            ("grabPrimary", { manager.grabPrimary() }),
            ("release", { manager.release(self.sampleAddress) }),
            ("releasePrimary", { manager.releasePrimary() }),
            ("connect", { manager.connect(self.sampleAddress) }),
            ("disconnect", { manager.disconnect(self.sampleAddress) }),
        ]

        for (index, (label, action)) in actions.enumerated() {
            manager.clearStatus()
            action()

            XCTAssertTrue(manager.busy.isEmpty, "\(label) must not mark address busy")
            XCTAssertEqual(lookupCount, 0, "\(label) must not invoke deviceProvider")
            XCTAssertTrue(device.openCalls.isEmpty, "\(label) must not open connection")
            XCTAssertEqual(device.closeCallCount, 0, "\(label) must not close connection")
            XCTAssertEqual(device.unpairCallCount, 0, "\(label) must not unpair")
            XCTAssertTrue(device.pairCalls.isEmpty, "\(label) must not pair")
            XCTAssertEqual(manager.status, BluetoothOperationGuard.permissionDeniedMessage, "\(label) status")
            XCTAssertTrue(manager.statusIsError, "\(label) must set statusIsError")
            XCTAssertEqual(notifications.count, index + 1, "\(label) must notify")
            XCTAssertEqual(notifications.last?.0, BluetoothOperationGuard.permissionDeniedMessage)
            XCTAssertEqual(notifications.last?.1, true)
        }
    }

    func testPermissionRevokedBeforeRefreshUpdatesAccessStateAndFailsFast() {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let auth = MockBluetoothAuthorizationChecker(isBluetoothPermissionDenied: false)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)
        var lookupCount = 0

        let manager = BluetoothManager(
            powerChecker: power,
            authorizationChecker: auth,
            deviceProvider: { _ in
                lookupCount += 1
                return device
            },
            remembered: [RememberedDevice(address: sampleAddress, name: "Keychron K2")]
        )

        XCTAssertEqual(manager.bluetoothAccessState, .ready)

        // Revoke permission without calling refresh() first (simulating hotkey press between poll ticks).
        auth.isBluetoothPermissionDenied = true
        manager.grabPrimary()

        XCTAssertEqual(manager.bluetoothAccessState, .permissionDenied)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertEqual(lookupCount, 0)
        XCTAssertEqual(device.unpairCallCount, 0)
        XCTAssertEqual(manager.status, BluetoothOperationGuard.permissionDeniedMessage)
        XCTAssertTrue(manager.statusIsError)
    }

    func testHandleSystemWakeSkipsProbingWhenBluetoothPermissionDenied() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let auth = MockBluetoothAuthorizationChecker(isBluetoothPermissionDenied: true)
        let prober = MockWakeProber(
            pairedAddresses: [sampleAddress],
            connectedAddresses: []
        )
        let connector = WakeAutoConnector(
            prober: prober,
            config: .init(
                settleDelay: 0,
                powerWaitAttempts: 1,
                powerWaitInterval: 0,
                maxRounds: 1,
                connectTimeout: 1,
                retryDelay: 0
            )
        )

        let manager = BluetoothManager(
            powerChecker: power,
            authorizationChecker: auth,
            deviceProvider: { _ in nil },
            pairedDevicesProvider: { [sampleAddress] in
                [
                    DeviceInfo(
                        address: sampleAddress,
                        name: "AirPods Pro",
                        isConnected: false,
                        category: .audio,
                        symbolName: "airpodspro"
                    ),
                ]
            },
            remembered: [RememberedDevice(address: sampleAddress, name: "AirPods Pro")],
            autoConnectOnWake: true,
            autoConnectAddresses: [sampleAddress],
            wakeAutoConnector: connector,
            isMacActive: { true }
        )

        manager.handleSystemWake()
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(manager.bluetoothAccessState, .permissionDenied)
        XCTAssertTrue(manager.wakeProbing.isEmpty)
        XCTAssertTrue(prober.openedAddresses.isEmpty)
    }

    func testClampedStepTimeoutAndRetryDelayPureHelpers() {
        // Pair step timeout clamping without a grace floor
        XCTAssertEqual(
            BluetoothOperationGuard.clampedStepTimeout(preferred: 12, remaining: 25),
            12
        )
        XCTAssertEqual(
            BluetoothOperationGuard.clampedStepTimeout(preferred: 12, remaining: 1.5),
            1.5
        )
        XCTAssertEqual(
            BluetoothOperationGuard.clampedStepTimeout(preferred: 12, remaining: 0),
            0
        )
        XCTAssertEqual(
            BluetoothOperationGuard.clampedStepTimeout(preferred: 12, remaining: -3),
            0
        )
        XCTAssertEqual(
            BluetoothOperationGuard.clampedStepTimeout(preferred: 12, remaining: .nan),
            0
        )
        XCTAssertEqual(
            BluetoothOperationGuard.clampedStepTimeout(preferred: 12, remaining: .infinity),
            12
        )
        XCTAssertEqual(
            BluetoothOperationGuard.clampedStepTimeout(preferred: 0, remaining: 10, minimum: 2),
            0
        )

        // Post-pair connect timeout clamping with a grace floor
        XCTAssertEqual(
            BluetoothOperationGuard.clampedStepTimeout(preferred: 8, remaining: 10, minimum: 2),
            8
        )
        XCTAssertEqual(
            BluetoothOperationGuard.clampedStepTimeout(preferred: 8, remaining: 4.5, minimum: 2),
            4.5
        )
        XCTAssertEqual(
            BluetoothOperationGuard.clampedStepTimeout(preferred: 8, remaining: 0.5, minimum: 2),
            2
        )
        XCTAssertEqual(
            BluetoothOperationGuard.clampedStepTimeout(preferred: 8, remaining: -1, minimum: 2),
            2
        )
        XCTAssertEqual(
            BluetoothOperationGuard.clampedStepTimeout(preferred: 8, remaining: 1, minimum: 12),
            8
        )

        // Retry delay eligibility against remaining deadline
        XCTAssertEqual(
            BluetoothOperationGuard.retryDelayBeforeNextAttempt(preferred: .seconds(2), remaining: 5),
            .seconds(2)
        )
        XCTAssertNil(
            BluetoothOperationGuard.retryDelayBeforeNextAttempt(preferred: .seconds(2), remaining: 2)
        )
        XCTAssertNil(
            BluetoothOperationGuard.retryDelayBeforeNextAttempt(preferred: .seconds(2), remaining: 1.5)
        )
        XCTAssertNil(
            BluetoothOperationGuard.retryDelayBeforeNextAttempt(preferred: .seconds(2), remaining: 0)
        )
        XCTAssertNil(
            BluetoothOperationGuard.retryDelayBeforeNextAttempt(preferred: .seconds(2), remaining: -1)
        )
        XCTAssertNil(
            BluetoothOperationGuard.retryDelayBeforeNextAttempt(preferred: .seconds(2), remaining: .nan)
        )
        XCTAssertEqual(
            BluetoothOperationGuard.retryDelayBeforeNextAttempt(preferred: .seconds(2), remaining: .infinity),
            .seconds(2)
        )
        XCTAssertEqual(
            BluetoothOperationGuard.retryDelayBeforeNextAttempt(preferred: .zero, remaining: 0.1),
            .zero
        )
        XCTAssertNil(
            BluetoothOperationGuard.retryDelayBeforeNextAttempt(preferred: .zero, remaining: 0)
        )
    }

    func testDisconnectSucceedsCleanlyWhenDeviceIsAlreadyDisconnectedUpfront() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: true)

        let finishedExp = expectation(description: "disconnect succeeds when already disconnected")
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

        manager.disconnect(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        XCTAssertEqual(device.closeCallCount, 0)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertFalse(manager.statusIsError)
        XCTAssertEqual(finalNotification?.0, "Keychron K2 is already disconnected")
        XCTAssertEqual(finalNotification?.1, true)
        XCTAssertEqual(manager.status, "Keychron K2 is already disconnected")
    }

    func testDisconnectSucceedsWhenCloseConnectionReturnsNotOpenAndDeviceBecomesDisconnected() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: true, paired: true)
        device.closeHandler = {
            device.connected = false
            return kIOReturnNotOpen
        }

        let finishedExp = expectation(description: "disconnect succeeds after concurrent close returning kIOReturnNotOpen")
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

        manager.disconnect(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        XCTAssertEqual(device.closeCallCount, 1)
        XCTAssertFalse(device.connected)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertFalse(manager.statusIsError)
        XCTAssertEqual(finalNotification?.0, "Disconnected Keychron K2")
        XCTAssertEqual(finalNotification?.1, true)
        XCTAssertEqual(manager.status, "Disconnected Keychron K2")
    }

    func testDisconnectThrowsErrorWhenCloseConnectionFailsAndDeviceRemainsConnected() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: true, paired: true)
        device.closeHandler = { kIOReturnNotOpen }

        let finishedExp = expectation(description: "disconnect reports error when device stays connected")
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

        manager.disconnect(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        XCTAssertEqual(device.closeCallCount, 1)
        XCTAssertTrue(device.connected)
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertTrue(manager.statusIsError)
        XCTAssertEqual(finalNotification?.0, "Could not disconnect Keychron K2: Bluetooth is unavailable")
        XCTAssertEqual(finalNotification?.1, true)
        XCTAssertEqual(manager.status, "Could not disconnect Keychron K2: Bluetooth is unavailable")
    }

    func testGrabClampsPerAttemptPairTimeoutToRemainingDeadline() async {
        let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
        let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: false)
        device.pairHandler = { _ in ioReturnTimeout }

        let finishedExp = expectation(description: "grab exits cleanly after clamped pair attempt")
        let start = Date()

        let manager = BluetoothManager(
            powerChecker: power,
            deviceProvider: { _ in device },
            pairRetryDelay: .seconds(5),
            pairDeadline: 1.5,
            onStatusChange: { _, notify in
                if notify {
                    finishedExp.fulfill()
                }
            }
        )

        manager.grab(sampleAddress)

        await fulfillment(of: [finishedExp], timeout: 2.0)

        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(device.pairCalls.count, 1)
        XCTAssertGreaterThan(device.pairCalls[0], 0)
        XCTAssertLessThanOrEqual(device.pairCalls[0], 1.5)
        XCTAssertLessThan(elapsed, 1.0, "Should skip 5s retry sleep when remaining deadline cannot fit it")
        XCTAssertTrue(manager.busy.isEmpty)
        XCTAssertTrue(manager.statusIsError)
    }

    func testGrabClampsPostPairConnectTimeoutAndPreservesGraceWindow() async {
        // Case 1: remaining deadline is between grace floor (2s) and preferred connect timeout (8s).
        do {
            let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
            let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: false)
            device.pairHandler = { _ in
                device.paired = true
                return kIOReturnSuccess
            }
            device.openHandler = { _ in
                device.connected = true
                return kIOReturnSuccess
            }

            let finishedExp = expectation(description: "grab connects with deadline-clamped timeout")
            let manager = BluetoothManager(
                powerChecker: power,
                deviceProvider: { _ in device },
                pairDeadline: 4.0,
                onStatusChange: { _, notify in
                    if notify { finishedExp.fulfill() }
                }
            )

            manager.grab(sampleAddress)
            await fulfillment(of: [finishedExp], timeout: 2.0)

            XCTAssertEqual(device.pairCalls.count, 1)
            XCTAssertLessThanOrEqual(device.pairCalls[0], 4.0)
            XCTAssertEqual(device.openCalls.count, 1)
            XCTAssertGreaterThan(device.openCalls[0], 2.0)
            XCTAssertLessThanOrEqual(device.openCalls[0], 4.0)
            XCTAssertFalse(manager.statusIsError)
            XCTAssertEqual(manager.status, "Grabbed Keychron K2")
        }

        // Case 2: pairing succeeds with less than 2s remaining — connect still gets the 2s grace window.
        do {
            let power = MockBluetoothPowerChecker(isBluetoothPoweredOn: true)
            let device = MockBluetoothDeviceController(address: sampleAddress, connected: false, paired: false)
            device.pairHandler = { _ in
                device.paired = true
                return kIOReturnSuccess
            }
            device.openHandler = { _ in
                device.connected = true
                return kIOReturnSuccess
            }

            let finishedExp = expectation(description: "grab connects with 2s grace floor after late pairing")
            let manager = BluetoothManager(
                powerChecker: power,
                deviceProvider: { _ in device },
                pairDeadline: 0.5,
                onStatusChange: { _, notify in
                    if notify { finishedExp.fulfill() }
                }
            )

            manager.grab(sampleAddress)
            await fulfillment(of: [finishedExp], timeout: 2.0)

            XCTAssertEqual(device.pairCalls.count, 1)
            XCTAssertLessThanOrEqual(device.pairCalls[0], 0.5)
            XCTAssertEqual(device.openCalls.count, 1)
            XCTAssertEqual(device.openCalls[0], BluetoothOperationGuard.postPairConnectGraceTimeout)
            XCTAssertFalse(manager.statusIsError)
            XCTAssertEqual(manager.status, "Grabbed Keychron K2")
        }
    }
}

@MainActor
private final class MockWakeProber: WakeBluetoothProbing {
    var isBluetoothPoweredOn = true
    var pairedAddresses: Set<String>
    var connectedAddresses: Set<String>
    private(set) var openedAddresses: [String] = []
    var openHandler: ((String) async -> IOReturn)?

    init(pairedAddresses: Set<String>, connectedAddresses: Set<String>) {
        self.pairedAddresses = pairedAddresses
        self.connectedAddresses = connectedAddresses
    }

    func isPaired(_ address: String) -> Bool {
        pairedAddresses.contains(address)
    }

    func isConnected(_ address: String) -> Bool {
        connectedAddresses.contains(address)
    }

    func displayName(for address: String) -> String {
        address
    }

    func openConnection(_ address: String, timeout: TimeInterval) async -> IOReturn {
        openedAddresses.append(address)
        if let openHandler {
            return await openHandler(address)
        }
        return ioReturnTimeout
    }
}
