import Foundation
import IOBluetooth

/// kIOReturnTimeout (a function-like macro, so not imported into Swift).
let ioReturnTimeout = IOReturn(bitPattern: 0xE00002D6)
let ioReturnError = IOReturn(bitPattern: 0xE00002BC)

/// Wraps -openConnection:target / -connectionComplete:status: in async/await.
/// Must be used from the main thread (IOBluetooth delivers callbacks on the main run loop).
@MainActor
final class ConnectionWaiter: NSObject {
    private var continuation: CheckedContinuation<IOReturn, Never>?

    @objc func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        finish(status)
    }

    private func finish(_ status: IOReturn) {
        continuation?.resume(returning: status)
        continuation = nil
    }

    static func open(_ device: IOBluetoothDevice, timeout: TimeInterval) async -> IOReturn {
        if device.isConnected() { return kIOReturnSuccess }
        let waiter = ConnectionWaiter()
        return await withCheckedContinuation { cont in
            waiter.continuation = cont
            let r = device.openConnection(waiter)
            if r != kIOReturnSuccess { waiter.finish(r); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                MainActor.assumeIsolated { waiter.finish(ioReturnTimeout) }
            }
        }
    }
}

/// Wraps IOBluetoothDevicePair and its delegate in async/await.
@MainActor
final class PairingSession: NSObject, IOBluetoothDevicePairDelegate {
    private var continuation: CheckedContinuation<IOReturn, Never>?
    private var pair: IOBluetoothDevicePair?

    nonisolated func devicePairingFinished(_ sender: Any!, error: IOReturn) {
        MainActor.assumeIsolated { finish(error) }
    }

    /// Secure Simple Pairing "numeric comparison": accessories without a display (trackpads,
    /// mice, keyboards) use "just works", so accept automatically.
    nonisolated func devicePairingUserConfirmationRequest(_ sender: Any!, numericValue: BluetoothNumericValue) {
        (sender as? IOBluetoothDevicePair)?.replyUserConfirmation(true)
    }

    private func finish(_ status: IOReturn) {
        guard let cont = continuation else { return }
        continuation = nil
        if status != kIOReturnSuccess { pair?.stop() }
        pair?.delegate = nil
        pair = nil
        cont.resume(returning: status)
    }

    static func pair(_ device: IOBluetoothDevice, timeout: TimeInterval) async -> IOReturn {
        let session = PairingSession()
        return await withCheckedContinuation { cont in
            session.continuation = cont
            guard let p = IOBluetoothDevicePair(device: device) else {
                session.finish(ioReturnError); return
            }
            session.pair = p
            p.delegate = session
            let r = p.start()
            if r != kIOReturnSuccess { session.finish(r); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                MainActor.assumeIsolated { session.finish(ioReturnTimeout) }
            }
        }
    }
}
