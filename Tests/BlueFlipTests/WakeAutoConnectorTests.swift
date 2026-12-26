import Foundation
import IOBluetooth
import XCTest
@testable import BlueFlip

@MainActor
private final class MockWakeBluetoothProber: WakeBluetoothProbing {
    var isBluetoothPoweredOn = true
    var paired: Set<String> = []
    var connected: Set<String> = []
    var names: [String: String] = [:]
    var attempts: [String] = []
    var openHandler: ((String, Int) async -> IOReturn)?

    func isPaired(_ address: String) -> Bool { paired.contains(address) }
    func isConnected(_ address: String) -> Bool { connected.contains(address) }
    func displayName(for address: String) -> String { names[address] ?? address }

    func openConnection(_ address: String, timeout: TimeInterval) async -> IOReturn {
        attempts.append(address)
        let attemptNumber = attempts.filter { $0 == address }.count
        if let openHandler {
            return await openHandler(address, attemptNumber)
        }
        return ioReturnTimeout
    }
}

@MainActor
final class WakeAutoConnectorTests: XCTestCase {
    private var fastConfig: WakeAutoConnector.Config {
        WakeAutoConnector.Config(
            settleDelay: 0,
            powerWaitAttempts: 2,
            powerWaitInterval: 0.01,
            maxRounds: 3,
            connectTimeout: 0.5,
            retryDelay: 0.01
        )
    }

    func testConnectsEligibleDeviceOnRetryAndSkipsIneligible() async {
        let prober = MockWakeBluetoothProber()
        let headset = "aa-bb-cc-dd-ee-01"
        let alreadyConnected = "aa-bb-cc-dd-ee-02"
        let unpaired = "aa-bb-cc-dd-ee-03"
        let busyDevice = "aa-bb-cc-dd-ee-04"

        prober.paired = [headset, alreadyConnected, busyDevice]
        prober.connected = [alreadyConnected]
        prober.names = [headset: "Studio Headphones"]
        prober.openHandler = { addr, attempt in
            if addr == headset && attempt == 2 {
                prober.connected.insert(addr)
                return kIOReturnSuccess
            }
            return ioReturnTimeout
        }

        let connector = WakeAutoConnector(prober: prober, config: fastConfig)
        let connectedExp = expectation(description: "headset connected on round 2")
        var connectedEvents: [(String, String)] = []
        var probingHistory: [Set<String>] = []

        connector.triggerWakeProbe(
            addresses: { [headset, alreadyConnected, unpaired, busyDevice] },
            isMacActive: { true },
            isBusy: { $0 == busyDevice },
            onProbingChanged: { probingHistory.append($0) },
            onConnected: { addr, name in
                connectedEvents.append((addr, name))
                connectedExp.fulfill()
            }
        )

        await fulfillment(of: [connectedExp], timeout: 2.0)
        // Let defer cleanup settle.
        try? await Task.sleep(for: .milliseconds(30))

        XCTAssertEqual(prober.attempts, [headset, headset])
        XCTAssertEqual(connectedEvents.count, 1)
        XCTAssertEqual(connectedEvents[0].0, headset)
        XCTAssertEqual(connectedEvents[0].1, "Studio Headphones")
        XCTAssertEqual(probingHistory.last, [])
    }

    func testAbortsWhenBluetoothStaysPoweredOff() async {
        let prober = MockWakeBluetoothProber()
        prober.isBluetoothPoweredOn = false
        prober.paired = ["aa-bb-cc-dd-ee-01"]

        let connector = WakeAutoConnector(prober: prober, config: fastConfig)
        let doneExp = expectation(description: "probe finishes cleanly with empty probing set")
        var didConnect = false

        connector.triggerWakeProbe(
            addresses: { ["aa-bb-cc-dd-ee-01"] },
            isMacActive: { true },
            isBusy: { _ in false },
            onProbingChanged: { set in
                if set.isEmpty { doneExp.fulfill() }
            },
            onConnected: { _, _ in didConnect = true }
        )

        await fulfillment(of: [doneExp], timeout: 2.0)
        XCTAssertTrue(prober.attempts.isEmpty)
        XCTAssertFalse(didConnect)
    }

    func testAbortsImmediatelyWhenMacBecomesInactive() async {
        let prober = MockWakeBluetoothProber()
        prober.paired = ["aa-bb-cc-dd-ee-01"]

        var macActive = false
        let connector = WakeAutoConnector(prober: prober, config: fastConfig)
        let doneExp = expectation(description: "probe aborts when inactive")

        connector.triggerWakeProbe(
            addresses: { ["aa-bb-cc-dd-ee-01"] },
            isMacActive: { macActive },
            isBusy: { _ in false },
            onProbingChanged: { set in
                if set.isEmpty { doneExp.fulfill() }
            },
            onConnected: { _, _ in XCTFail("Should not connect while Mac is inactive") }
        )

        await fulfillment(of: [doneExp], timeout: 2.0)
        macActive = true
        XCTAssertTrue(prober.attempts.isEmpty)
    }

    func testCancelAddressSuppressesConnectedCallback() async {
        let prober = MockWakeBluetoothProber()
        let addr = "aa-bb-cc-dd-ee-01"
        prober.paired = [addr]

        let connector = WakeAutoConnector(prober: prober, config: fastConfig)
        let doneExp = expectation(description: "probe completes after cancel")
        var fulfilled = false
        var connectedCount = 0

        prober.openHandler = { target, _ in
            connector.cancel(address: target)
            return kIOReturnSuccess
        }

        connector.triggerWakeProbe(
            addresses: { [addr] },
            isMacActive: { true },
            isBusy: { _ in false },
            onProbingChanged: { set in
                if set.isEmpty && !prober.attempts.isEmpty && !fulfilled {
                    fulfilled = true
                    doneExp.fulfill()
                }
            },
            onConnected: { _, _ in connectedCount += 1 }
        )

        await fulfillment(of: [doneExp], timeout: 2.0)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(connectedCount, 0)
    }

    func testCancelAddressAbortsInFlightOpenConnectionAndProceedsImmediatelyToNextDevice() async {
        let prober = MockWakeBluetoothProber()
        let deviceA = "aa-bb-cc-dd-ee-01"
        let deviceB = "aa-bb-cc-dd-ee-02"
        prober.paired = [deviceA, deviceB]
        prober.names = [deviceA: "Headset A", deviceB: "Headset B"]

        let deviceAStarted = expectation(description: "Device A entered openConnection")
        let deviceACancelled = expectation(description: "Device A openConnection cancelled immediately")
        let deviceBConnected = expectation(description: "Device B connected immediately after Device A cancel")

        prober.openHandler = { addr, _ in
            if addr == deviceA {
                deviceAStarted.fulfill()
                do {
                    try await Task.sleep(for: .seconds(10))
                    return kIOReturnSuccess
                } catch {
                    deviceACancelled.fulfill()
                    return ioReturnTimeout
                }
            } else if addr == deviceB {
                prober.connected.insert(addr)
                return kIOReturnSuccess
            }
            return ioReturnTimeout
        }

        let longTimeoutConfig = WakeAutoConnector.Config(
            settleDelay: 0,
            powerWaitAttempts: 2,
            powerWaitInterval: 0.01,
            maxRounds: 3,
            connectTimeout: 10.0,
            retryDelay: 0.01
        )
        let connector = WakeAutoConnector(prober: prober, config: longTimeoutConfig)
        var connectedEvents: [(String, String)] = []
        var probingHistory: [Set<String>] = []

        connector.triggerWakeProbe(
            addresses: { [deviceA, deviceB] },
            isMacActive: { true },
            isBusy: { _ in false },
            onProbingChanged: { probingHistory.append($0) },
            onConnected: { addr, name in
                connectedEvents.append((addr, name))
                if addr == deviceB {
                    deviceBConnected.fulfill()
                }
            }
        )

        await fulfillment(of: [deviceAStarted], timeout: 2.0)

        let cancelStartTime = Date()
        connector.cancel(address: deviceA)

        await fulfillment(of: [deviceACancelled, deviceBConnected], timeout: 2.0)
        let elapsed = Date().timeIntervalSince(cancelStartTime)
        // Let defer cleanup settle.
        try? await Task.sleep(for: .milliseconds(30))

        XCTAssertLessThan(elapsed, 1.0, "Cancelling in-flight device should abort immediately without waiting for timeout")
        XCTAssertEqual(prober.attempts, [deviceA, deviceB])
        XCTAssertEqual(connectedEvents.count, 1)
        XCTAssertEqual(connectedEvents[0].0, deviceB)
        XCTAssertEqual(connectedEvents[0].1, "Headset B")
        XCTAssertEqual(probingHistory.last, [])
    }

    func testCancelDifferentAddressDoesNotAbortInFlightOpenConnection() async {
        let prober = MockWakeBluetoothProber()
        let deviceA = "aa-bb-cc-dd-ee-01"
        let deviceB = "aa-bb-cc-dd-ee-02"
        prober.paired = [deviceA, deviceB]
        prober.names = [deviceA: "Headset A", deviceB: "Headset B"]

        let deviceAStarted = expectation(description: "Device A entered openConnection")
        let deviceAConnected = expectation(description: "Device A completes connection")
        var deviceAContinuation: CheckedContinuation<IOReturn, Never>?
        var deviceAWasCancelled = false

        prober.openHandler = { addr, _ in
            guard addr == deviceA else {
                XCTFail("Cancelled device B should not be probed")
                return ioReturnTimeout
            }
            return await withTaskCancellationHandler {
                await withCheckedContinuation { cont in
                    deviceAContinuation = cont
                    deviceAStarted.fulfill()
                }
            } onCancel: {
                Task { @MainActor in
                    deviceAWasCancelled = true
                    deviceAContinuation?.resume(returning: ioReturnTimeout)
                    deviceAContinuation = nil
                }
            }
        }

        let connector = WakeAutoConnector(prober: prober, config: fastConfig)
        var connectedEvents: [(String, String)] = []

        connector.triggerWakeProbe(
            addresses: { [deviceA, deviceB] },
            isMacActive: { true },
            isBusy: { _ in false },
            onProbingChanged: { _ in },
            onConnected: { addr, name in
                connectedEvents.append((addr, name))
                deviceAConnected.fulfill()
            }
        )

        await fulfillment(of: [deviceAStarted], timeout: 2.0)

        // Cancel Device B while Device A is in-flight.
        connector.cancel(address: deviceB)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(deviceAWasCancelled, "Cancelling Device B must not cancel Device A's in-flight probe")

        // Resume Device A with success.
        prober.connected.insert(deviceA)
        deviceAContinuation?.resume(returning: kIOReturnSuccess)
        deviceAContinuation = nil

        await fulfillment(of: [deviceAConnected], timeout: 2.0)
        try? await Task.sleep(for: .milliseconds(30))

        XCTAssertEqual(prober.attempts, [deviceA])
        XCTAssertEqual(connectedEvents.count, 1)
        XCTAssertEqual(connectedEvents[0].0, deviceA)
    }

    func testOverlappingWakeProbeDoesNotClobberNewerProbeStateActiveTaskOrFireStaleConnected() async {
        let prober = MockWakeBluetoothProber()
        let addr1 = "aa-bb-cc-dd-ee-01"
        let addr2 = "aa-bb-cc-dd-ee-02"
        prober.paired = [addr1, addr2]
        prober.names = [addr1: "Headset One", addr2: "Headset Two"]

        let task1Started = expectation(description: "task 1 entered openConnection")
        let task2Started = expectation(description: "task 2 entered openConnection")
        let task2Cancelled = expectation(description: "task 2 cancelled by cancelAll")

        var task1Continuation: CheckedContinuation<IOReturn, Never>?
        var task2Continuation: CheckedContinuation<IOReturn, Never>?

        prober.openHandler = { addr, _ in
            if addr == addr1 {
                // Intentionally ignore task cancellation so Task 1 exits AFTER Task 2 starts.
                return await withCheckedContinuation { cont in
                    task1Continuation = cont
                    task1Started.fulfill()
                }
            } else {
                return await withTaskCancellationHandler {
                    await withCheckedContinuation { cont in
                        task2Continuation = cont
                        task2Started.fulfill()
                    }
                } onCancel: {
                    Task { @MainActor in
                        task2Cancelled.fulfill()
                        task2Continuation?.resume(returning: ioReturnTimeout)
                        task2Continuation = nil
                    }
                }
            }
        }

        let connector = WakeAutoConnector(prober: prober, config: fastConfig)
        var currentProbing: Set<String> = []
        var task2ProbingUpdates: [Set<String>] = []
        var task1ConnectedCount = 0
        var task2ConnectedCount = 0

        connector.triggerWakeProbe(
            addresses: { [addr1] },
            isMacActive: { true },
            isBusy: { _ in false },
            onProbingChanged: { currentProbing = $0 },
            onConnected: { _, _ in task1ConnectedCount += 1 }
        )

        await fulfillment(of: [task1Started], timeout: 2.0)
        XCTAssertEqual(currentProbing, [addr1])

        // Start a second overlapping probe while Task 1 is still suspended in openConnection.
        connector.triggerWakeProbe(
            addresses: { [addr2] },
            isMacActive: { true },
            isBusy: { _ in false },
            onProbingChanged: {
                currentProbing = $0
                task2ProbingUpdates.append($0)
            },
            onConnected: { _, _ in task2ConnectedCount += 1 }
        )

        await fulfillment(of: [task2Started], timeout: 2.0)
        XCTAssertEqual(currentProbing, [addr2])

        // Now let Task 1 complete with success AFTER Task 2 is already active.
        prober.connected.insert(addr1)
        task1Continuation?.resume(returning: kIOReturnSuccess)
        task1Continuation = nil

        // Let Task 1 unwind completely including its defer block.
        try? await Task.sleep(for: .milliseconds(50))

        // Task 1 must NOT wipe Task 2's probing UI state or fire stale onConnected.
        XCTAssertEqual(currentProbing, [addr2])
        XCTAssertEqual(task2ProbingUpdates, [[addr2]])
        XCTAssertEqual(task1ConnectedCount, 0)

        // Task 1 must NOT have cleared activeTask, so cancelAll() still cancels Task 2.
        connector.cancelAll()
        await fulfillment(of: [task2Cancelled], timeout: 2.0)
        try? await Task.sleep(for: .milliseconds(30))

        XCTAssertEqual(task1ConnectedCount, 0)
        XCTAssertEqual(task2ConnectedCount, 0)
    }

    func testConnectionWaiterCancellationResumesImmediatelyAndRetainsUntilLateOffMainCallback() async throws {
        let openIssued = expectation(description: "open issued")
        weak var capturedWaiter: ConnectionWaiter?

        let startTime = Date()
        let task = Task<IOReturn, Never> { @MainActor in
            await ConnectionWaiter.open(timeout: 10.0, gracePeriod: 5.0) { waiter in
                capturedWaiter = waiter
                openIssued.fulfill()
                return kIOReturnSuccess
            }
        }

        await fulfillment(of: [openIssued], timeout: 2.0)
        task.cancel()
        let status = await task.value
        let elapsed = Date().timeIntervalSince(startTime)

        XCTAssertEqual(status, ioReturnTimeout)
        XCTAssertLessThan(elapsed, 1.0, "Cancellation should resume immediately rather than wait for timeout")
        XCTAssertNotNil(capturedWaiter, "Waiter must remain retained until late callback or grace cleanup")

        let callbackDispatched = expectation(description: "late off-main callback invoked")
        do {
            let waiter = try XCTUnwrap(capturedWaiter)
            DispatchQueue.global(qos: .userInitiated).async {
                waiter.connectionComplete(nil, status: kIOReturnSuccess)
                callbackDispatched.fulfill()
            }
        }

        await fulfillment(of: [callbackDispatched], timeout: 2.0)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(capturedWaiter, "Waiter should be released after late callback arrives")
    }

    func testConnectionWaiterOffMainCallbackResumesWithStatusAndReleasesWaiter() async {
        weak var capturedWaiter: ConnectionWaiter?

        let status = await ConnectionWaiter.open(timeout: 5.0, gracePeriod: 5.0) { waiter in
            capturedWaiter = waiter
            DispatchQueue.global(qos: .userInitiated).async {
                waiter.connectionComplete(nil, status: kIOReturnSuccess)
            }
            return kIOReturnSuccess
        }

        XCTAssertEqual(status, kIOReturnSuccess)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(capturedWaiter)
    }

    func testConnectionWaiterGracePeriodReleasesWaiterWhenCallbackNeverArrives() async {
        weak var capturedWaiter: ConnectionWaiter?

        let status = await ConnectionWaiter.open(timeout: 0.02, gracePeriod: 0.05) { waiter in
            capturedWaiter = waiter
            return kIOReturnSuccess
        }

        XCTAssertEqual(status, ioReturnTimeout)
        XCTAssertNotNil(capturedWaiter)

        try? await Task.sleep(for: .milliseconds(120))
        XCTAssertNil(capturedWaiter)
    }

    func testPairingSessionCancellationStopsPairAndResumesImmediately() async {
        let pairStarted = expectation(description: "pairing started")
        let mockPair = MockBluetoothDevicePairing()
        mockPair.onStart = {
            pairStarted.fulfill()
            return kIOReturnSuccess
        }

        let startTime = Date()
        let task = Task<IOReturn, Never> { @MainActor in
            await PairingSession.pair(timeout: 10.0) { mockPair }
        }

        await fulfillment(of: [pairStarted], timeout: 2.0)
        task.cancel()
        let status = await task.value
        let elapsed = Date().timeIntervalSince(startTime)

        XCTAssertEqual(status, ioReturnTimeout)
        XCTAssertLessThan(elapsed, 1.0, "Pairing cancellation should resume immediately")
        XCTAssertEqual(mockPair.stopCount, 1)
        XCTAssertNil(mockPair.delegate)
    }

    func testPairingSessionOffMainFinishedCallbackResumesSafely() async {
        let mockPair = MockBluetoothDevicePairing()
        mockPair.onStart = {
            let session = mockPair.delegate as? PairingSession
            DispatchQueue.global(qos: .userInitiated).async {
                session?.devicePairingFinished(nil, error: kIOReturnSuccess)
            }
            return kIOReturnSuccess
        }

        let status = await PairingSession.pair(timeout: 5.0) { mockPair }

        XCTAssertEqual(status, kIOReturnSuccess)
        XCTAssertEqual(mockPair.stopCount, 0)
        XCTAssertNil(mockPair.delegate)
    }
}

private final class MockBluetoothDevicePairing: BluetoothDevicePairing {
    weak var delegate: IOBluetoothDevicePairDelegate?
    var onStart: (() -> IOReturn)?
    var stopCount = 0

    func setPairingDelegate(_ delegate: IOBluetoothDevicePairDelegate?) {
        self.delegate = delegate
    }

    func start() -> IOReturn {
        onStart?() ?? kIOReturnSuccess
    }

    func stop() {
        stopCount += 1
        delegate = nil
    }
}
