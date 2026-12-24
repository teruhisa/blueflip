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
}
