import Foundation
import IOBluetooth

/// kIOReturnTimeout (a function-like macro, so not imported into Swift).
let ioReturnTimeout = IOReturn(bitPattern: 0xE00002D6)
let ioReturnError = IOReturn(bitPattern: 0xE00002BC)

/// Minimal pairing surface so PairingSession cancellation and delegate behavior can be unit tested.
protocol BluetoothDevicePairing: AnyObject {
    func setPairingDelegate(_ delegate: IOBluetoothDevicePairDelegate?)
    func start() -> IOReturn
    func stop()
}

extension IOBluetoothDevicePair: BluetoothDevicePairing {
    func setPairingDelegate(_ delegate: IOBluetoothDevicePairDelegate?) {
        self.delegate = delegate
    }
}

/// Wraps -openConnection:target / -connectionComplete:status: in async/await.
/// Safely handles task cancellation, off-main Obj-C callbacks, and late callbacks after timeout.
@MainActor
final class ConnectionWaiter: NSObject {
    private static var activeWaiters: Set<ConnectionWaiter> = []
    /// How long to retain a timed-out or cancelled waiter so a late IOBluetooth
    /// `-connectionComplete:status:` callback never messages a deallocated target.
    nonisolated static let defaultLateCallbackGracePeriod: TimeInterval = 30.0

    private let gracePeriod: TimeInterval
    private var continuation: CheckedContinuation<IOReturn, Never>?
    private var timeoutWorkItem: DispatchWorkItem?
    private var cleanupWorkItem: DispatchWorkItem?
    private var isFinished = false
    private var hasIssuedOpen = false
    private var receivedCallback = false

    private init(gracePeriod: TimeInterval = defaultLateCallbackGracePeriod) {
        self.gracePeriod = gracePeriod
        super.init()
    }

    @objc nonisolated func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                self.handleConnectionComplete(status)
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.handleConnectionComplete(status)
                }
            }
        }
    }

    private nonisolated func cancelFromAnyThread() {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                self.handleTimeoutOrCancel(ioReturnTimeout)
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.handleTimeoutOrCancel(ioReturnTimeout)
                }
            }
        }
    }

    private func start(
        timeout: TimeInterval,
        continuation cont: CheckedContinuation<IOReturn, Never>,
        issueOpen: @MainActor (ConnectionWaiter) -> IOReturn
    ) {
        if isFinished || Task.isCancelled {
            isFinished = true
            cont.resume(returning: ioReturnTimeout)
            return
        }

        continuation = cont
        Self.activeWaiters.insert(self)

        let status = issueOpen(self)
        if status != kIOReturnSuccess {
            finish(status)
            releaseFromActiveSet()
            return
        }

        hasIssuedOpen = true

        // If connectionComplete fired synchronously inside openConnection, we're already done.
        guard !isFinished else { return }

        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.handleTimeoutOrCancel(ioReturnTimeout)
            }
        }
        timeoutWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, timeout), execute: workItem)
    }

    private func handleConnectionComplete(_ status: IOReturn) {
        receivedCallback = true
        finish(status)
        releaseFromActiveSet()
    }

    private func handleTimeoutOrCancel(_ status: IOReturn) {
        finish(status)
        if hasIssuedOpen && !receivedCallback {
            scheduleGraceCleanup()
        } else {
            releaseFromActiveSet()
        }
    }

    private func finish(_ status: IOReturn) {
        guard !isFinished else { return }
        isFinished = true
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        if let cont = continuation {
            continuation = nil
            cont.resume(returning: status)
        }
    }

    private func scheduleGraceCleanup() {
        guard cleanupWorkItem == nil else { return }
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.releaseFromActiveSet()
            }
        }
        cleanupWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, gracePeriod), execute: workItem)
    }

    private func releaseFromActiveSet() {
        cleanupWorkItem?.cancel()
        cleanupWorkItem = nil
        Self.activeWaiters.remove(self)
    }

    /// Converts a timeout in seconds to HCI baseband slots (0.625 ms per slot, matching
    /// `BluetoothGetSlotsFromSeconds` / `kDefaultPageTimeout = 0x2710` in `<IOBluetooth/Bluetooth.h>`).
    nonisolated static func pageTimeout(for timeout: TimeInterval) -> BluetoothHCIPageTimeout {
        guard timeout.isFinite, timeout > 0 else {
            return BluetoothHCIPageTimeout(kDefaultPageTimeout.rawValue)
        }
        let clampedSlots = min(Double(UInt16.max), max(1.0, (timeout / 0.000625).rounded()))
        return BluetoothHCIPageTimeout(clampedSlots)
    }

    static func open(_ device: IOBluetoothDevice, timeout: TimeInterval) async -> IOReturn {
        if Task.isCancelled { return ioReturnTimeout }
        if device.isConnected() { return kIOReturnSuccess }
        let pageTimeout = Self.pageTimeout(for: timeout)
        return await open(timeout: timeout) { waiter in
            device.openConnection(
                waiter,
                withPageTimeout: pageTimeout,
                authenticationRequired: false
            )
        }
    }

    static func open(
        timeout: TimeInterval,
        gracePeriod: TimeInterval = defaultLateCallbackGracePeriod,
        issueOpen: @escaping @MainActor (ConnectionWaiter) -> IOReturn
    ) async -> IOReturn {
        if Task.isCancelled { return ioReturnTimeout }
        let waiter = ConnectionWaiter(gracePeriod: gracePeriod)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                waiter.start(timeout: timeout, continuation: cont, issueOpen: issueOpen)
            }
        } onCancel: {
            waiter.cancelFromAnyThread()
        }
    }
}

/// Wraps IOBluetoothDevicePair and its delegate in async/await.
@MainActor
final class PairingSession: NSObject, IOBluetoothDevicePairDelegate {
    private static var activeSessions: Set<PairingSession> = []

    private var continuation: CheckedContinuation<IOReturn, Never>?
    private var pair: BluetoothDevicePairing?
    private var timeoutWorkItem: DispatchWorkItem?
    private var isFinished = false

    nonisolated func devicePairingFinished(_ sender: Any!, error: IOReturn) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                self.finish(error)
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.finish(error)
                }
            }
        }
    }

    /// Secure Simple Pairing "numeric comparison": accessories without a display (trackpads,
    /// mice, keyboards) use "just works", so accept automatically.
    nonisolated func devicePairingUserConfirmationRequest(_ sender: Any!, numericValue: BluetoothNumericValue) {
        (sender as? IOBluetoothDevicePair)?.replyUserConfirmation(true)
    }

    private nonisolated func cancelFromAnyThread() {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                self.finish(ioReturnTimeout)
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.finish(ioReturnTimeout)
                }
            }
        }
    }

    private func start(
        timeout: TimeInterval,
        continuation cont: CheckedContinuation<IOReturn, Never>,
        makePair: @MainActor () -> BluetoothDevicePairing?
    ) {
        if isFinished || Task.isCancelled {
            isFinished = true
            cont.resume(returning: ioReturnTimeout)
            return
        }

        continuation = cont
        Self.activeSessions.insert(self)

        guard let pairing = makePair() else {
            finish(ioReturnError)
            return
        }
        pair = pairing
        pairing.setPairingDelegate(self)

        let status = pairing.start()
        if status != kIOReturnSuccess {
            finish(status)
            return
        }

        // If devicePairingFinished fired synchronously inside start(), we're already done.
        guard !isFinished else { return }

        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.finish(ioReturnTimeout)
            }
        }
        timeoutWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, timeout), execute: workItem)
    }

    private func finish(_ status: IOReturn) {
        guard !isFinished else { return }
        isFinished = true
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        Self.activeSessions.remove(self)
        if status != kIOReturnSuccess {
            pair?.stop()
        }
        pair?.setPairingDelegate(nil)
        pair = nil
        if let cont = continuation {
            continuation = nil
            cont.resume(returning: status)
        }
    }

    static func pair(_ device: IOBluetoothDevice, timeout: TimeInterval) async -> IOReturn {
        await pair(timeout: timeout) {
            IOBluetoothDevicePair(device: device)
        }
    }

    static func pair(
        timeout: TimeInterval,
        makePair: @escaping @MainActor () -> BluetoothDevicePairing?
    ) async -> IOReturn {
        if Task.isCancelled { return ioReturnTimeout }
        let session = PairingSession()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                session.start(timeout: timeout, continuation: cont, makePair: makePair)
            }
        } onCancel: {
            session.cancelFromAnyThread()
        }
    }
}
