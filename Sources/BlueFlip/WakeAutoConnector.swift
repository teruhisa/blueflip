import Foundation
import IOBluetooth

/// Minimal Bluetooth interface needed by WakeAutoConnector so probing logic stays testable.
@MainActor
protocol WakeBluetoothProbing: AnyObject {
    var isBluetoothPoweredOn: Bool { get }
    func isPaired(_ address: String) -> Bool
    func isConnected(_ address: String) -> Bool
    func displayName(for address: String) -> String
    func openConnection(_ address: String, timeout: TimeInterval) async -> IOReturn
}

/// Live IOBluetooth implementation of WakeBluetoothProbing.
@MainActor
final class IOBluetoothWakeProber: WakeBluetoothProbing {
    var isBluetoothPoweredOn: Bool {
        guard let controller = IOBluetoothHostController.default() else { return false }
        return controller.powerState == kBluetoothHCIPowerStateON
    }

    func isPaired(_ address: String) -> Bool {
        IOBluetoothDevice(addressString: address)?.isPaired() ?? false
    }

    func isConnected(_ address: String) -> Bool {
        IOBluetoothDevice(addressString: address)?.isConnected() ?? false
    }

    func displayName(for address: String) -> String {
        IOBluetoothDevice(addressString: address)?.name ?? address
    }

    func openConnection(_ address: String, timeout: TimeInterval) async -> IOReturn {
        guard let device = IOBluetoothDevice(addressString: address) else {
            return ioReturnError
        }
        return await ConnectionWaiter.open(device, timeout: timeout)
    }
}

/// Silently probes paired auto-connect devices after Mac wake using direct openConnection
/// attempts across a short retry window. Never unpairs or emits failure errors if a headset
/// is powered off or out of range.
@MainActor
final class WakeAutoConnector {
    struct Config {
        var settleDelay: TimeInterval = 2.0
        var powerWaitAttempts: Int = 5
        var powerWaitInterval: TimeInterval = 1.0
        var maxRounds: Int = 3
        var connectTimeout: TimeInterval = 4.0
        var retryDelay: TimeInterval = 2.0
    }

    private let prober: WakeBluetoothProbing
    private let config: Config
    private var activeTask: Task<Void, Never>?
    private var inFlightDeviceProbe: (address: String, task: Task<IOReturn, Never>)?
    private var cancelledAddresses: Set<String> = []
    private var probeGeneration: UInt64 = 0

    init(prober: WakeBluetoothProbing? = nil, config: Config = Config()) {
        self.prober = prober ?? IOBluetoothWakeProber()
        self.config = config
    }

    func triggerWakeProbe(
        addresses: @escaping @MainActor () -> [String],
        isMacActive: @escaping @MainActor () -> Bool = { true },
        isBusy: @escaping @MainActor (String) -> Bool,
        onProbingChanged: @escaping @MainActor (Set<String>) -> Void,
        onConnected: @escaping @MainActor (String, String) -> Void
    ) {
        probeGeneration &+= 1
        let generation = probeGeneration
        inFlightDeviceProbe?.task.cancel()
        inFlightDeviceProbe = nil
        activeTask?.cancel()
        activeTask = nil
        cancelledAddresses.removeAll()

        guard !addresses().isEmpty else {
            onProbingChanged([])
            return
        }

        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.probeGeneration == generation {
                    self.inFlightDeviceProbe?.task.cancel()
                    self.inFlightDeviceProbe = nil
                    onProbingChanged([])
                    self.activeTask = nil
                }
            }

            if self.config.settleDelay > 0 {
                try? await Task.sleep(for: .seconds(self.config.settleDelay))
            }
            guard self.probeGeneration == generation, !Task.isCancelled, isMacActive() else { return }

            guard await self.waitForBluetoothPower(isMacActive: isMacActive) else { return }

            for round in 1...max(1, self.config.maxRounds) {
                guard self.probeGeneration == generation, !Task.isCancelled, isMacActive() else { return }

                let candidates = self.eligibleCandidates(from: addresses(), isBusy: isBusy)
                guard !candidates.isEmpty else { return }

                for address in candidates {
                    guard self.probeGeneration == generation, !Task.isCancelled, isMacActive() else { return }
                    guard self.isStillEligible(address, activeAddresses: addresses(), isBusy: isBusy) else {
                        continue
                    }

                    guard self.probeGeneration == generation else { return }
                    onProbingChanged([address])
                    guard self.probeGeneration == generation, !Task.isCancelled else { return }
                    guard !self.cancelledAddresses.contains(address) else {
                        onProbingChanged([])
                        continue
                    }

                    let timeout = self.config.connectTimeout
                    let probeTask = Task<IOReturn, Never> { @MainActor [weak self] in
                        guard let self, !Task.isCancelled else { return ioReturnTimeout }
                        return await self.prober.openConnection(address, timeout: timeout)
                    }
                    self.inFlightDeviceProbe = (address: address, task: probeTask)
                    let status = await probeTask.value
                    if self.probeGeneration == generation, self.inFlightDeviceProbe?.task == probeTask {
                        self.inFlightDeviceProbe = nil
                    }
                    guard self.probeGeneration == generation else { return }
                    onProbingChanged([])

                    guard self.probeGeneration == generation, !Task.isCancelled, !self.cancelledAddresses.contains(address) else {
                        continue
                    }
                    if status == kIOReturnSuccess || self.prober.isConnected(address) {
                        guard self.probeGeneration == generation else { return }
                        onConnected(address, self.prober.displayName(for: address))
                    }
                }

                if round < self.config.maxRounds {
                    guard self.probeGeneration == generation, !Task.isCancelled, isMacActive() else { return }
                    let remaining = self.eligibleCandidates(from: addresses(), isBusy: isBusy)
                    guard !remaining.isEmpty else { return }
                    if self.config.retryDelay > 0 {
                        try? await Task.sleep(for: .seconds(self.config.retryDelay))
                    }
                }
            }
        }
    }

    func cancel(address: String) {
        cancelledAddresses.insert(address)
        if inFlightDeviceProbe?.address == address {
            inFlightDeviceProbe?.task.cancel()
            inFlightDeviceProbe = nil
        }
    }

    func cancelAll() {
        probeGeneration &+= 1
        inFlightDeviceProbe?.task.cancel()
        inFlightDeviceProbe = nil
        activeTask?.cancel()
        activeTask = nil
        cancelledAddresses.removeAll()
    }

    private func waitForBluetoothPower(isMacActive: @escaping @MainActor () -> Bool) async -> Bool {
        if !isMacActive() { return false }
        if prober.isBluetoothPoweredOn { return true }
        for _ in 0..<config.powerWaitAttempts {
            try? await Task.sleep(for: .seconds(config.powerWaitInterval))
            if Task.isCancelled || !isMacActive() { return false }
            if prober.isBluetoothPoweredOn { return true }
        }
        return false
    }

    private func eligibleCandidates(
        from addresses: [String],
        isBusy: @MainActor (String) -> Bool
    ) -> [String] {
        addresses.filter { address in
            !cancelledAddresses.contains(address)
                && !isBusy(address)
                && prober.isPaired(address)
                && !prober.isConnected(address)
        }
    }

    private func isStillEligible(
        _ address: String,
        activeAddresses: [String],
        isBusy: @MainActor (String) -> Bool
    ) -> Bool {
        activeAddresses.contains(address)
            && !cancelledAddresses.contains(address)
            && !isBusy(address)
            && prober.isPaired(address)
            && !prober.isConnected(address)
    }
}
