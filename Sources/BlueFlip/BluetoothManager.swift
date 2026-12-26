import CoreBluetooth
import Foundation
import IOBluetooth
import UserNotifications

struct DeviceInfo: Identifiable, Hashable {
    let address: String
    let name: String
    let isConnected: Bool
    let category: DeviceCategory
    let symbolName: String
    var isAudioDevice: Bool { category == .audio }
    var id: String { address }
}

/// Abstracts Bluetooth host radio power state so operation guards are testable without hardware.
@MainActor
protocol BluetoothPowerChecking {
    var isBluetoothPoweredOn: Bool { get }
}

@MainActor
struct IOBluetoothPowerChecker: BluetoothPowerChecking {
    var isBluetoothPoweredOn: Bool {
        guard let controller = IOBluetoothHostController.default() else { return false }
        return controller.powerState == kBluetoothHCIPowerStateON
    }
}

/// High-level Bluetooth availability state surfaced to the UI.
enum BluetoothAccessState: Equatable {
    case ready
    case poweredOff
    case permissionDenied

    static func resolve(isBluetoothPoweredOn: Bool, isPermissionDenied: Bool) -> BluetoothAccessState {
        if isPermissionDenied {
            return .permissionDenied
        }
        if !isBluetoothPoweredOn {
            return .poweredOff
        }
        return .ready
    }
}

/// Abstracts Bluetooth TCC authorization state so access-state logic is testable without prompts.
@MainActor
protocol BluetoothAuthorizationChecking {
    var isBluetoothPermissionDenied: Bool { get }
}

@MainActor
struct CoreBluetoothAuthorizationChecker: BluetoothAuthorizationChecking {
    static func isDenied(_ authorization: CBManagerAuthorization) -> Bool {
        authorization == .denied || authorization == .restricted
    }

    var isBluetoothPermissionDenied: Bool {
        Self.isDenied(CBManager.authorization)
    }
}

@MainActor
struct AlwaysAllowedBluetoothAuthorizationChecker: BluetoothAuthorizationChecking {
    var isBluetoothPermissionDenied: Bool { false }
}

/// Pure decision helper for guarding Bluetooth operations against unavailable host access.
enum BluetoothOperationGuard {
    static let radioOffBeforeActionMessage =
        "Bluetooth is turned off. Turn on Bluetooth to connect or switch devices."
    static let radioOffMidAttemptMessage =
        "Bluetooth is turned off. Turn on Bluetooth and try again."
    static let permissionDeniedMessage =
        "Bluetooth access denied. Allow BlueFlip in System Settings → Privacy & Security → Bluetooth."

    static func preflightError(isBluetoothPoweredOn: Bool) -> String? {
        preflightError(
            accessState: BluetoothAccessState.resolve(
                isBluetoothPoweredOn: isBluetoothPoweredOn,
                isPermissionDenied: false
            )
        )
    }

    static func preflightError(accessState: BluetoothAccessState) -> String? {
        switch accessState {
        case .ready:
            return nil
        case .poweredOff:
            return radioOffBeforeActionMessage
        case .permissionDenied:
            return permissionDeniedMessage
        }
    }

    static let pairAttemptTimeout: TimeInterval = 12
    static let postPairConnectTimeout: TimeInterval = 8
    static let postPairConnectGraceTimeout: TimeInterval = 2

    static func canUnpairAfterFailedReconnect(isBluetoothPoweredOn: Bool) -> Bool {
        isBluetoothPoweredOn
    }

    /// Clamps a per-attempt step timeout against the remaining time before the overall deadline.
    static func clampedStepTimeout(
        preferred: TimeInterval,
        remaining: TimeInterval,
        minimum: TimeInterval = 0
    ) -> TimeInterval {
        guard preferred.isFinite, preferred > 0 else { return 0 }
        let safeMinimum = minimum.isFinite ? min(preferred, max(0, minimum)) : 0
        let safeRemaining: TimeInterval
        if remaining.isNaN {
            safeRemaining = 0
        } else if remaining == .infinity {
            safeRemaining = preferred
        } else {
            safeRemaining = max(0, remaining)
        }
        return min(preferred, max(safeMinimum, safeRemaining))
    }

    /// Returns the retry delay before the next pairing attempt, or `nil` when sleeping would
    /// reach or pass the overall deadline.
    static func retryDelayBeforeNextAttempt(
        preferred: Duration,
        remaining: TimeInterval
    ) -> Duration? {
        guard !remaining.isNaN, remaining > 0 else { return nil }
        guard preferred > .zero else { return .zero }
        let preferredSeconds =
            Double(preferred.components.seconds) +
            Double(preferred.components.attoseconds) / 1e18
        guard remaining > preferredSeconds else { return nil }
        return preferred
    }
}

/// Pure helper mapping IOKit and Bluetooth HCI `IOReturn` codes into plain-English descriptions.
enum BluetoothErrorFormatter {
    static let hciPageTimeout: IOReturn = IOReturn(kBluetoothHCIErrorPageTimeout)
    static let hciConnectionTimeout: IOReturn = IOReturn(kBluetoothHCIErrorConnectionTimeout)
    static let hciAuthenticationFailure: IOReturn = IOReturn(kBluetoothHCIErrorAuthenticationFailure)
    static let hciPairingNotAllowed: IOReturn = IOReturn(kBluetoothHCIErrorPairingNotAllowed)

    static func describe(_ code: IOReturn) -> String {
        switch code {
        case ioReturnTimeout, hciPageTimeout, hciConnectionTimeout, kIOReturnNotResponding:
            return "timed out — make sure the device is powered on and in range"
        case kIOReturnNotOpen, kIOReturnNotAttached, kIOReturnOffline, kIOReturnNoDevice:
            return "Bluetooth is unavailable"
        case kIOReturnNotPermitted, kIOReturnNotPrivileged:
            return "Bluetooth permission denied"
        case hciAuthenticationFailure, hciPairingNotAllowed:
            return "pairing was rejected — put the device in pairing mode and try again"
        case kIOReturnAborted:
            return "operation was interrupted"
        case kIOReturnBusy:
            return "Bluetooth is busy — try again in a moment"
        default:
            return "connection failed (\(hex(code)))"
        }
    }

    static func hex(_ code: IOReturn) -> String {
        String(format: "0x%08X", UInt32(bitPattern: code))
    }
}

/// Minimal device control surface so BluetoothManager actions can be unit tested without hardware.
@MainActor
protocol BluetoothDeviceControlling: AnyObject {
    var addressString: String? { get }
    var name: String? { get }
    func isConnected() -> Bool
    func isPaired() -> Bool
    func openConnection(timeout: TimeInterval) async -> IOReturn
    @discardableResult func closeConnection() -> IOReturn
    func pair(timeout: TimeInterval) async -> IOReturn
    func unpair() throws
}

@MainActor
final class IOBluetoothDeviceController: BluetoothDeviceControlling {
    private let device: IOBluetoothDevice

    init(device: IOBluetoothDevice) {
        self.device = device
    }

    var addressString: String? { device.addressString }
    var name: String? { device.name }
    func isConnected() -> Bool { device.isConnected() }
    func isPaired() -> Bool { device.isPaired() }

    func openConnection(timeout: TimeInterval) async -> IOReturn {
        await ConnectionWaiter.open(device, timeout: timeout)
    }

    @discardableResult
    func closeConnection() -> IOReturn {
        device.closeConnection()
    }

    func pair(timeout: TimeInterval) async -> IOReturn {
        await PairingSession.pair(device, timeout: timeout)
    }

    func unpair() throws {
        // Private API (same call blueutil --unpair uses). Guarded in case Apple removes it.
        let sel = Selector(("remove"))
        guard device.responds(to: sel) else {
            throw BTError("This macOS version doesn't support unpairing from apps; remove the device in System Settings")
        }
        device.perform(sel)
    }
}

/// Captures a recently forgotten unpaired remembered device and its original slot so Undo can restore it.
struct ForgottenUnpairedDevice: Equatable {
    let device: RememberedDevice
    let originalIndex: Int
}

@MainActor
final class BluetoothManager: NSObject, ObservableObject {
    static let shared = BluetoothManager()

    @Published private(set) var paired: [DeviceInfo] = []
    @Published private(set) var remembered: [RememberedDevice]
    @Published private(set) var hiddenAddresses: Set<String>
    @Published private(set) var autoConnectOnWake: Bool
    @Published private(set) var autoConnectAddresses: Set<String>
    @Published private(set) var wakeProbing: Set<String> = []
    @Published private(set) var busy: Set<String> = []
    @Published private(set) var status: String = ""
    @Published private(set) var statusIsError: Bool = false
    @Published private(set) var bluetoothAccessState: BluetoothAccessState
    @Published private(set) var lastForgottenUnpaired: ForgottenUnpairedDevice? = nil

    private var timer: Timer?
    private var connectNote: IOBluetoothUserNotification?
    private(set) var disconnectNotificationAddresses: Set<String> = []
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    private var operationTasks: [String: Task<Void, Never>] = [:]
    private var operationGenerations: [String: UInt64] = [:]
    private var operationNames: [String: String] = [:]
    private var nextOperationGeneration: UInt64 = 0
    private let wakeObserver = WakeObserver()
    private let wakeAutoConnector: WakeAutoConnector
    private let isMacActiveOverride: (@MainActor () -> Bool)?
    private let powerChecker: BluetoothPowerChecking
    private let authorizationChecker: BluetoothAuthorizationChecking
    private let deviceProvider: @MainActor (String) -> (any BluetoothDeviceControlling)?
    private let pairedDevicesProvider: (@MainActor () -> [DeviceInfo])?
    private let disconnectNotificationRegistrar: (@MainActor (String) -> Bool)?
    private let liveHardwareEnabled: Bool
    private let disconnectPollDelay: Duration
    private let postReleaseDelay: Duration
    private let postUnpairDelay: Duration
    private let pairRetryDelay: Duration
    private let pairDeadline: TimeInterval
    private let onStatusChange: (@MainActor (String, Bool) -> Void)?

    private static let disconnectPollAttempts = 6

    var isBluetoothPoweredOn: Bool { powerChecker.isBluetoothPoweredOn }

    override init() {
        let prefs = AutoConnectStore.load()
        self.remembered = RememberedStore.load()
        self.hiddenAddresses = HiddenDevicesStore.load()
        self.autoConnectOnWake = prefs.isEnabled
        self.autoConnectAddresses = prefs.deviceAddresses
        self.wakeAutoConnector = WakeAutoConnector()
        self.isMacActiveOverride = nil
        let powerChecker = IOBluetoothPowerChecker()
        let authorizationChecker = CoreBluetoothAuthorizationChecker()
        self.powerChecker = powerChecker
        self.authorizationChecker = authorizationChecker
        self.bluetoothAccessState = BluetoothAccessState.resolve(
            isBluetoothPoweredOn: powerChecker.isBluetoothPoweredOn,
            isPermissionDenied: authorizationChecker.isBluetoothPermissionDenied
        )
        self.deviceProvider = { address in
            IOBluetoothDevice(addressString: address).map(IOBluetoothDeviceController.init)
        }
        self.pairedDevicesProvider = nil
        self.disconnectNotificationRegistrar = nil
        self.liveHardwareEnabled = true
        self.disconnectPollDelay = .milliseconds(50)
        self.postReleaseDelay = .milliseconds(500)
        self.postUnpairDelay = .seconds(1)
        self.pairRetryDelay = .seconds(2)
        self.pairDeadline = 25
        self.onStatusChange = nil
        super.init()
        connectNote = IOBluetoothDevice.register(forConnectNotifications: self,
                                                 selector: #selector(deviceConnected(_:device:)))
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    init(
        powerChecker: BluetoothPowerChecking,
        authorizationChecker: BluetoothAuthorizationChecking? = nil,
        deviceProvider: @escaping @MainActor (String) -> (any BluetoothDeviceControlling)?,
        pairedDevicesProvider: @escaping @MainActor () -> [DeviceInfo] = { [] },
        disconnectNotificationRegistrar: (@MainActor (String) -> Bool)? = nil,
        remembered: [RememberedDevice] = [],
        hiddenAddresses: Set<String> = [],
        autoConnectOnWake: Bool = false,
        autoConnectAddresses: Set<String> = [],
        wakeAutoConnector: WakeAutoConnector? = nil,
        isMacActive: (@MainActor () -> Bool)? = nil,
        disconnectPollDelay: Duration = .zero,
        postReleaseDelay: Duration = .zero,
        postUnpairDelay: Duration = .zero,
        pairRetryDelay: Duration = .zero,
        pairDeadline: TimeInterval = 5,
        onStatusChange: (@MainActor (String, Bool) -> Void)? = nil
    ) {
        self.remembered = RememberedStore.normalize(remembered)
        self.hiddenAddresses = Set(hiddenAddresses.compactMap { normalizeAddress($0) })
        self.autoConnectOnWake = autoConnectOnWake
        self.autoConnectAddresses = Set(autoConnectAddresses.compactMap { normalizeAddress($0) })
        self.wakeAutoConnector = wakeAutoConnector ?? WakeAutoConnector()
        self.isMacActiveOverride = isMacActive
        let resolvedAuthorizationChecker = authorizationChecker ?? AlwaysAllowedBluetoothAuthorizationChecker()
        self.powerChecker = powerChecker
        self.authorizationChecker = resolvedAuthorizationChecker
        self.bluetoothAccessState = BluetoothAccessState.resolve(
            isBluetoothPoweredOn: powerChecker.isBluetoothPoweredOn,
            isPermissionDenied: resolvedAuthorizationChecker.isBluetoothPermissionDenied
        )
        self.deviceProvider = deviceProvider
        self.pairedDevicesProvider = pairedDevicesProvider
        self.disconnectNotificationRegistrar = disconnectNotificationRegistrar
        self.liveHardwareEnabled = false
        self.disconnectPollDelay = disconnectPollDelay
        self.postReleaseDelay = postReleaseDelay
        self.postUnpairDelay = postUnpairDelay
        self.pairRetryDelay = pairRetryDelay
        self.pairDeadline = pairDeadline
        self.onStatusChange = onStatusChange
        super.init()
    }

    @objc private func deviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        registerDisconnectNotificationIfNeeded(for: device)
        refresh()
    }

    @objc private func deviceDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        note.unregister()
        if let address = normalizedAddress(for: device) {
            disconnectNotificationAddresses.remove(address)
            if let stored = disconnectNotifications.removeValue(forKey: address), stored !== note {
                stored.unregister()
            }
        } else if let matchedAddress = disconnectNotifications.first(where: { $0.value === note })?.key {
            disconnectNotificationAddresses.remove(matchedAddress)
            disconnectNotifications.removeValue(forKey: matchedAddress)
        }
        refresh()
    }

    private func canonicalAddress(_ address: String) -> String {
        normalizeAddress(address) ?? address.lowercased()
    }

    private func normalizedAddress(for device: IOBluetoothDevice) -> String? {
        guard let addr = device.addressString else { return nil }
        let normalized = canonicalAddress(addr)
        return normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : normalized
    }

    private func registerDisconnectNotificationIfNeeded(
        for device: IOBluetoothDevice,
        normalizedAddress: String? = nil
    ) {
        guard let address = normalizedAddress ?? self.normalizedAddress(for: device) else { return }
        guard !disconnectNotificationAddresses.contains(address) else { return }
        guard let note = device.register(
            forDisconnectNotification: self,
            selector: #selector(deviceDisconnected(_:device:))
        ) else {
            return
        }
        disconnectNotificationAddresses.insert(address)
        disconnectNotifications[address] = note
    }

    private func syncDisconnectNotifications(
        for pairedDevices: [DeviceInfo],
        liveConnectedDevices: [String: IOBluetoothDevice]
    ) {
        let connectedAddresses = Set(pairedDevices.lazy.filter(\.isConnected).map(\.address))

        let staleAddresses = disconnectNotificationAddresses.subtracting(connectedAddresses)
        for address in staleAddresses {
            disconnectNotificationAddresses.remove(address)
            disconnectNotifications.removeValue(forKey: address)?.unregister()
        }

        for device in pairedDevices where device.isConnected {
            guard !disconnectNotificationAddresses.contains(device.address) else { continue }
            if let registrar = disconnectNotificationRegistrar {
                if registrar(device.address) {
                    disconnectNotificationAddresses.insert(device.address)
                }
            } else if let ioDevice = liveConnectedDevices[device.address] {
                registerDisconnectNotificationIfNeeded(for: ioDevice, normalizedAddress: device.address)
            }
        }
    }

    // MARK: - State

    func refresh() {
        let newAccessState = BluetoothAccessState.resolve(
            isBluetoothPoweredOn: isBluetoothPoweredOn,
            isPermissionDenied: authorizationChecker.isBluetoothPermissionDenied
        )
        if newAccessState != bluetoothAccessState {
            bluetoothAccessState = newAccessState
        }

        let mapped: [DeviceInfo]
        let liveConnectedDevices: [String: IOBluetoothDevice]

        if let pairedDevicesProvider {
            mapped = pairedDevicesProvider()
            liveConnectedDevices = [:]
        } else {
            let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
            var infos: [DeviceInfo] = []
            var connectedByAddress: [String: IOBluetoothDevice] = [:]
            for d in devices {
                guard let normalizedAddress = normalizedAddress(for: d) else { continue }
                let isConnected = d.isConnected()
                if isConnected {
                    connectedByAddress[normalizedAddress] = d
                }
                let classification = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(device: d))
                infos.append(DeviceInfo(
                    address: normalizedAddress,
                    name: d.name ?? normalizedAddress,
                    isConnected: isConnected,
                    category: classification.category,
                    symbolName: classification.symbolName
                ))
            }
            mapped = infos
            liveConnectedDevices = connectedByAddress
        }

        let newPaired = DeviceCategoryGrouper.deduplicatePaired(mapped)
            .sorted {
                let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.address < $1.address
            }
        if newPaired != paired {
            paired = newPaired
        }

        syncDisconnectNotifications(for: newPaired, liveConnectedDevices: liveConnectedDevices)

        // Keep remembered names and classification metadata fresh while paired.
        var updatedRemembered = remembered
        var changed = false
        for i in updatedRemembered.indices {
            if let p = newPaired.first(where: { $0.address == updatedRemembered[i].address }) {
                if p.name != updatedRemembered[i].name {
                    updatedRemembered[i].name = p.name
                    changed = true
                }
                if p.category != updatedRemembered[i].category {
                    updatedRemembered[i].category = p.category
                    changed = true
                }
                if p.symbolName != updatedRemembered[i].symbolName {
                    updatedRemembered[i].symbolName = p.symbolName
                    changed = true
                }
            }
        }
        if changed {
            remembered = updatedRemembered
            if liveHardwareEnabled {
                RememberedStore.save(updatedRemembered)
            }
        }
    }

    func info(for address: String) -> DeviceInfo? {
        let addr = canonicalAddress(address)
        return paired.first { canonicalAddress($0.address) == addr }
    }

    func isRemembered(_ address: String) -> Bool {
        let addr = canonicalAddress(address)
        return remembered.contains { canonicalAddress($0.address) == addr }
    }

    func isAutoConnectEnabled(for address: String) -> Bool {
        autoConnectAddresses.contains(canonicalAddress(address))
    }

    func isHidden(_ address: String) -> Bool {
        hiddenAddresses.contains(canonicalAddress(address))
    }

    var groupedDevices: [DeviceCategoryGroup] {
        DeviceCategoryGrouper.mergeAndGroup(
            paired: paired,
            remembered: remembered,
            hiddenAddresses: hiddenAddresses
        )
    }

    var hiddenPaired: [DeviceInfo] {
        let rememberedSet = Set(remembered.map(\.address))
        return paired.filter { hiddenAddresses.contains($0.address) && !rememberedSet.contains($0.address) }
    }

    /// Subset of `autoConnectAddresses` referencing currently paired visible devices or
    /// remembered devices, excluding orphaned addresses and hidden non-remembered devices.
    var activeAutoConnectAddresses: Set<String> {
        let rememberedSet = Set(remembered.map { canonicalAddress($0.address) })
        let hiddenSet = Set(hiddenAddresses.map(canonicalAddress))
        let visiblePairedSet = Set(paired.map { canonicalAddress($0.address) })
            .subtracting(hiddenSet)
        let knownActive = rememberedSet.union(visiblePairedSet)
        return autoConnectAddresses.filter { knownActive.contains(canonicalAddress($0)) }
    }

    /// True when any switchable or active auto-connect device is connected to this Mac
    /// (falling back to any non-hidden paired device if none are tracked yet).
    var hasActiveConnection: Bool {
        let activeTracked = Set(remembered.map { canonicalAddress($0.address) })
            .union(activeAutoConnectAddresses.map(canonicalAddress))
        if !activeTracked.isEmpty {
            return paired.contains { activeTracked.contains(canonicalAddress($0.address)) && $0.isConnected }
        }
        let hiddenSet = Set(hiddenAddresses.map(canonicalAddress))
        return paired.contains { !hiddenSet.contains(canonicalAddress($0.address)) && $0.isConnected }
    }

    // MARK: - Hidden devices

    func hideDevice(_ address: String) {
        guard let addr = normalizeAddress(address) else { return }
        hiddenAddresses.insert(addr)
        if liveHardwareEnabled {
            HiddenDevicesStore.save(hiddenAddresses)
        }
        if autoConnectAddresses.contains(addr) {
            autoConnectAddresses.remove(addr)
            wakeAutoConnector.cancel(address: addr)
            wakeProbing.remove(addr)
            saveAutoConnectPreferences()
        }
    }

    func unhideDevice(_ address: String) {
        guard let addr = normalizeAddress(address) else { return }
        hiddenAddresses.remove(addr)
        if liveHardwareEnabled {
            HiddenDevicesStore.save(hiddenAddresses)
        }
    }

    func unhideAllDevices() {
        hiddenAddresses.removeAll()
        if liveHardwareEnabled {
            HiddenDevicesStore.save(hiddenAddresses)
        }
    }

    // MARK: - Auto-connect on wake

    func startWakeMonitoring() {
        wakeObserver.start(
            onBecomeActive: { [weak self] in
                self?.handleSystemWake()
            },
            onBecomeInactive: { [weak self] in
                self?.handleSystemInactive()
            }
        )
    }

    func setAutoConnectOnWake(_ enabled: Bool) {
        guard autoConnectOnWake != enabled else { return }
        autoConnectOnWake = enabled
        saveAutoConnectPreferences()
        if !enabled {
            wakeAutoConnector.cancelAll()
            wakeProbing.removeAll()
        }
    }

    func toggleAutoConnect(for address: String) {
        guard let addr = normalizeAddress(address) else { return }
        if autoConnectAddresses.contains(addr) {
            autoConnectAddresses.remove(addr)
            wakeAutoConnector.cancel(address: addr)
            wakeProbing.remove(addr)
        } else {
            autoConnectAddresses.insert(addr)
            if !autoConnectOnWake {
                autoConnectOnWake = true
            }
        }
        saveAutoConnectPreferences()
    }

    func handleSystemWake() {
        refresh()
        guard !authorizationChecker.isBluetoothPermissionDenied else { return }
        guard autoConnectOnWake, !activeAutoConnectAddresses.isEmpty else { return }
        wakeAutoConnector.triggerWakeProbe(
            addresses: { [weak self] in
                guard let self, self.autoConnectOnWake else { return [] }
                return self.orderedAutoConnectAddresses()
            },
            isMacActive: { [weak self] in
                guard let self else { return false }
                return self.isMacActiveOverride?() ?? self.wakeObserver.isMacActive
            },
            isBusy: { [weak self] addr in
                self?.busy.contains(addr) ?? false
            },
            onProbingChanged: { [weak self] probing in
                self?.wakeProbing = probing
            },
            onConnected: { [weak self] addr, fallbackName in
                guard let self else { return }
                self.refresh()
                let resolvedName = self.info(for: addr)?.name
                    ?? self.remembered.first { $0.address == addr }?.name
                    ?? fallbackName
                self.setStatus("Auto-connected \(resolvedName)", notify: true)
            }
        )
    }

    func handleSystemInactive() {
        wakeAutoConnector.cancelAll()
        wakeProbing.removeAll()
    }

    private func orderedAutoConnectAddresses() -> [String] {
        activeAutoConnectAddresses.sorted { lhs, rhs in
            let lhsAudio = info(for: lhs)?.isAudioDevice ?? false
            let rhsAudio = info(for: rhs)?.isAudioDevice ?? false
            if lhsAudio != rhsAudio { return lhsAudio }
            let lhsName = info(for: lhs)?.name ?? remembered.first { $0.address == lhs }?.name ?? lhs
            let rhsName = info(for: rhs)?.name ?? remembered.first { $0.address == rhs }?.name ?? rhs
            return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
        }
    }

    private func saveAutoConnectPreferences() {
        guard liveHardwareEnabled else { return }
        AutoConnectStore.save(AutoConnectPreferences(
            isEnabled: autoConnectOnWake,
            deviceAddresses: autoConnectAddresses
        ))
    }

    // MARK: - Remembered list

    var primaryRememberedName: String? { remembered.first?.name }

    func remember(address: String, name: String) {
        guard let addr = normalizeAddress(address), !isRemembered(addr) else { return }
        let live = info(for: addr)
        remembered.append(RememberedDevice(
            address: addr,
            name: name.isEmpty ? addr : name,
            category: live?.category,
            symbolName: live?.symbolName
        ))
        if let forgotten = lastForgottenUnpaired, canonicalAddress(forgotten.device.address) == addr {
            lastForgottenUnpaired = nil
        }
        if liveHardwareEnabled {
            RememberedStore.save(remembered)
        }
        if hiddenAddresses.remove(addr) != nil, liveHardwareEnabled {
            HiddenDevicesStore.save(hiddenAddresses)
        }
    }

    func forget(_ address: String) {
        let addr = canonicalAddress(address)
        guard let index = remembered.firstIndex(where: { canonicalAddress($0.address) == addr }) else { return }
        let removed = remembered[index]
        if info(for: addr) == nil {
            lastForgottenUnpaired = ForgottenUnpairedDevice(device: removed, originalIndex: index)
        }
        remembered.removeAll { canonicalAddress($0.address) == addr }
        if liveHardwareEnabled {
            RememberedStore.save(remembered)
        }
    }

    func undoForgetUnpaired() {
        guard let forgotten = lastForgottenUnpaired else { return }
        lastForgottenUnpaired = nil
        let addr = canonicalAddress(forgotten.device.address)
        guard !isRemembered(addr) else { return }
        let insertionIndex = max(0, min(forgotten.originalIndex, remembered.count))
        remembered.insert(forgotten.device, at: insertionIndex)
        if liveHardwareEnabled {
            RememberedStore.save(remembered)
        }
        if hiddenAddresses.remove(addr) != nil, liveHardwareEnabled {
            HiddenDevicesStore.save(hiddenAddresses)
        }
        setStatus("Restored \(forgotten.device.name)", notify: false)
    }

    func dismissUndoForget() {
        guard lastForgottenUnpaired != nil else { return }
        lastForgottenUnpaired = nil
    }

    func setPrimaryRemembered(_ address: String) {
        guard let addr = normalizeAddress(address),
              let index = remembered.firstIndex(where: { canonicalAddress($0.address) == addr }),
              index != 0
        else { return }
        var updated = remembered
        let item = updated.remove(at: index)
        updated.insert(item, at: 0)
        remembered = updated
        if liveHardwareEnabled {
            RememberedStore.save(remembered)
        }
        setStatus("Hotkeys now target \(item.name)", notify: false)
    }

    // MARK: - Actions

    func connect(_ address: String) {
        run(address, "Connecting") { [self] device in
            try Task.checkCancellation()
            let r = await device.openConnection(timeout: 10)
            try Task.checkCancellation()
            guard r == kIOReturnSuccess || device.isConnected() else {
                throw BTError("Could not connect \(name(device)): \(BluetoothErrorFormatter.describe(r))")
            }
            return "Connected \(name(device))"
        }
    }

    func disconnect(_ address: String) {
        run(address, "Disconnecting") { [self] device in
            try Task.checkCancellation()
            guard device.isConnected() else {
                return "\(name(device)) is already disconnected"
            }
            let r = device.closeConnection()
            try Task.checkCancellation()
            guard r == kIOReturnSuccess || !device.isConnected() else {
                throw BTError("Could not disconnect \(name(device)): \(BluetoothErrorFormatter.describe(r))")
            }
            return "Disconnected \(name(device))"
        }
    }

    /// Disconnect and unpair so another Mac can pair the device.
    func release(_ address: String) {
        run(address, "Releasing") { [self] device in
            try Task.checkCancellation()
            guard device.isPaired() else {
                return "\(name(device)) is already unpaired"
            }
            if device.isConnected() {
                _ = device.closeConnection()
                try await waitForDisconnect(device)
            }
            try Task.checkCancellation()
            try device.unpair()
            if postReleaseDelay > .zero {
                try await Task.sleep(for: postReleaseDelay)
            }
            try Task.checkCancellation()
            guard !device.isPaired() else {
                throw BTError("Could not unpair \(name(device)). Remove it in System Settings → Bluetooth, then try again.")
            }
            return "Released \(name(device)) — grab it on the other Mac"
        }
    }

    private func waitForDisconnect(_ device: any BluetoothDeviceControlling) async throws {
        for _ in 0..<Self.disconnectPollAttempts {
            try Task.checkCancellation()
            guard device.isConnected() else { return }
            if disconnectPollDelay > .zero {
                try await Task.sleep(for: disconnectPollDelay)
            } else {
                await Task.yield()
            }
        }
    }

    /// Take the device over on this Mac: reconnect if the bond is still valid, otherwise (re)pair.
    func grab(_ address: String) {
        run(address, "Grabbing") { [self] device in
            try Task.checkCancellation()
            if device.isConnected() { return "\(name(device)) is already connected" }

            if device.isPaired() {
                let openResult = await device.openConnection(timeout: 6)
                try Task.checkCancellation()
                if openResult == kIOReturnSuccess || device.isConnected() {
                    return "Connected \(name(device))"
                }
                // Re-check Bluetooth power before destroying an existing bond.
                guard BluetoothOperationGuard.canUnpairAfterFailedReconnect(
                    isBluetoothPoweredOn: isBluetoothPoweredOn
                ) else {
                    throw BTError(BluetoothOperationGuard.radioOffMidAttemptMessage)
                }
                try Task.checkCancellation()
                // Bond is probably stale (another Mac paired it since). Start over.
                try device.unpair()
                if postUnpairDelay > .zero {
                    try await Task.sleep(for: postUnpairDelay)
                }
            }

            let deadline = Date().addingTimeInterval(pairDeadline)
            var last: IOReturn = ioReturnTimeout
            while Date() < deadline {
                try Task.checkCancellation()
                guard isBluetoothPoweredOn else {
                    throw BTError(BluetoothOperationGuard.radioOffMidAttemptMessage)
                }
                let pairTimeout = BluetoothOperationGuard.clampedStepTimeout(
                    preferred: BluetoothOperationGuard.pairAttemptTimeout,
                    remaining: deadline.timeIntervalSinceNow
                )
                guard pairTimeout > 0 else { break }
                last = await device.pair(timeout: pairTimeout)
                try Task.checkCancellation()
                if last == kIOReturnSuccess {
                    let connectTimeout = BluetoothOperationGuard.clampedStepTimeout(
                        preferred: BluetoothOperationGuard.postPairConnectTimeout,
                        remaining: deadline.timeIntervalSinceNow,
                        minimum: BluetoothOperationGuard.postPairConnectGraceTimeout
                    )
                    let connectResult = await device.openConnection(timeout: connectTimeout)
                    try Task.checkCancellation()
                    if connectResult == kIOReturnSuccess || device.isConnected() {
                        return "Grabbed \(name(device))"
                    }
                    last = connectResult
                }
                guard let retryDelay = BluetoothOperationGuard.retryDelayBeforeNextAttempt(
                    preferred: pairRetryDelay,
                    remaining: deadline.timeIntervalSinceNow
                ) else {
                    break
                }
                if retryDelay > .zero {
                    try await Task.sleep(for: retryDelay)
                } else {
                    await Task.yield()
                }
            }
            try Task.checkCancellation()
            throw BTError("Could not pair \(name(device)): \(BluetoothErrorFormatter.describe(last)). Release it on the other Mac, or switch it off and on, then try again.")
        }
    }

    /// Cancel an in-progress connect/disconnect/grab/release operation for the given device address.
    func cancelOperation(_ address: String) {
        let addr = canonicalAddress(address)
        guard let task = operationTasks.removeValue(forKey: addr) else { return }
        operationGenerations.removeValue(forKey: addr)
        let displayName = operationNames.removeValue(forKey: addr)
            ?? info(for: addr)?.name
            ?? remembered.first(where: { canonicalAddress($0.address) == addr })?.name
            ?? addr
        busy.remove(addr)
        task.cancel()
        setStatus("Cancelled \(displayName)", notify: false, isError: false)
    }

    func clearStatus() {
        guard !status.isEmpty || statusIsError else { return }
        status = ""
        statusIsError = false
    }

    /// Hotkey targets: the first remembered device.
    func grabPrimary() {
        guard let d = remembered.first else {
            setStatus("No remembered device to grab", notify: true, isError: true)
            return
        }
        grab(d.address)
    }

    func releasePrimary() {
        guard let d = remembered.first else {
            setStatus("No remembered device to release", notify: true, isError: true)
            return
        }
        release(d.address)
    }

    // MARK: - Helpers

    private func run(_ address: String, _ verb: String,
                     _ work: @escaping @MainActor (any BluetoothDeviceControlling) async throws -> String) {
        let addr = canonicalAddress(address)
        guard !busy.contains(addr) else { return }
        let currentAccessState = BluetoothAccessState.resolve(
            isBluetoothPoweredOn: isBluetoothPoweredOn,
            isPermissionDenied: authorizationChecker.isBluetoothPermissionDenied
        )
        if currentAccessState != bluetoothAccessState {
            bluetoothAccessState = currentAccessState
        }
        if let errorMessage = BluetoothOperationGuard.preflightError(accessState: currentAccessState) {
            setStatus(errorMessage, notify: true, isError: true)
            return
        }
        wakeAutoConnector.cancel(address: addr)
        wakeProbing.remove(addr)
        guard let device = deviceProvider(addr) else {
            setStatus("Unknown device \(addr)", notify: true, isError: true)
            return
        }
        let deviceName = name(device)
        nextOperationGeneration &+= 1
        let generation = nextOperationGeneration
        operationGenerations[addr] = generation
        operationNames[addr] = deviceName
        busy.insert(addr)
        setStatus("\(verb) \(deviceName)…", notify: false, isError: false)
        let task = Task { @MainActor in
            defer {
                if operationGenerations[addr] == generation {
                    operationTasks.removeValue(forKey: addr)
                    operationGenerations.removeValue(forKey: addr)
                    operationNames.removeValue(forKey: addr)
                    busy.remove(addr)
                }
                if liveHardwareEnabled { refresh() }
            }
            do {
                try Task.checkCancellation()
                let message = try await work(device)
                guard !Task.isCancelled, operationGenerations[addr] == generation else { return }
                setStatus(message, notify: true, isError: false)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, operationGenerations[addr] == generation else { return }
                setStatus("\(error)", notify: true, isError: true)
            }
        }
        operationTasks[addr] = task
    }

    private func name(_ device: any BluetoothDeviceControlling) -> String {
        if let name = device.name { return name }
        if let rawAddress = device.addressString {
            let addr = canonicalAddress(rawAddress)
            if let rememberedName = remembered.first(where: { canonicalAddress($0.address) == addr })?.name {
                return rememberedName
            }
            return rawAddress
        }
        return "device"
    }

    private func setStatus(_ text: String, notify: Bool, isError: Bool = false) {
        status = text
        statusIsError = isError
        onStatusChange?(text, notify)
        guard liveHardwareEnabled, notify, Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "BlueFlip"
        content.body = text
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

struct BTError: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}
