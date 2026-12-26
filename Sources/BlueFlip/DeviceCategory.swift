import Foundation
import IOBluetooth

/// High-level visual categories for grouping Bluetooth devices in the menu.
enum DeviceCategory: String, CaseIterable, Codable, Identifiable, Hashable {
    case input
    case audio
    case devices
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .input: return "Input"
        case .audio: return "Audio"
        case .devices: return "Computers & Phones"
        case .other: return "Other"
        }
    }

    var symbolName: String {
        switch self {
        case .input: return "keyboard"
        case .audio: return "headphones"
        case .devices: return "laptopcomputer.and.iphone"
        case .other: return "dot.radiowaves.left.and.right"
        }
    }
}

/// Pure snapshot of Bluetooth class metadata used to classify a device without depending on IOBluetoothDevice.
struct BluetoothDeviceDescriptor: Equatable {
    let name: String
    let deviceClassMajor: UInt32
    let deviceClassMinor: UInt32
    let serviceClassMajor: UInt32

    init(
        name: String,
        deviceClassMajor: UInt32,
        deviceClassMinor: UInt32 = 0,
        serviceClassMajor: UInt32 = 0
    ) {
        self.name = name
        self.deviceClassMajor = deviceClassMajor
        self.deviceClassMinor = deviceClassMinor
        self.serviceClassMajor = serviceClassMajor
    }

    init(device: IOBluetoothDevice) {
        self.name = device.name ?? device.addressString ?? ""
        self.deviceClassMajor = device.deviceClassMajor
        self.deviceClassMinor = device.deviceClassMinor
        self.serviceClassMajor = device.serviceClassMajor
    }
}

/// Classification result pairing a grouping category with a device-specific SF Symbol.
struct DeviceClassification: Equatable {
    let category: DeviceCategory
    let symbolName: String
}

/// Pure, stateless classifier mapping Bluetooth Class of Device and name heuristics into visual categories.
enum DeviceCategoryClassifier {
    private static let majorMiscellaneous = UInt32(kBluetoothDeviceClassMajorMiscellaneous)
    private static let majorComputer = UInt32(kBluetoothDeviceClassMajorComputer)
    private static let majorPhone = UInt32(kBluetoothDeviceClassMajorPhone)
    private static let majorAudio = UInt32(kBluetoothDeviceClassMajorAudio)
    private static let majorPeripheral = UInt32(kBluetoothDeviceClassMajorPeripheral)
    private static let majorWearable = UInt32(kBluetoothDeviceClassMajorWearable)
    private static let majorUnclassified = UInt32(kBluetoothDeviceClassMajorUnclassified)
    private static let serviceAudio = UInt32(kBluetoothServiceClassMajorAudio)

    private static let minorAudioLoudspeaker = UInt32(kBluetoothDeviceClassMinorAudioLoudspeaker)
    private static let minorAudioPortable = UInt32(kBluetoothDeviceClassMinorAudioPortable)
    private static let minorAudioHiFi = UInt32(kBluetoothDeviceClassMinorAudioHiFi)
    private static let minorAudioMicrophone = UInt32(kBluetoothDeviceClassMinorAudioMicrophone)

    private static let minorPeripheralKeyboard = UInt32(kBluetoothDeviceClassMinorPeripheral1Keyboard)
    private static let minorPeripheralPointing = UInt32(kBluetoothDeviceClassMinorPeripheral1Pointing)
    private static let minorPeripheralCombo = UInt32(kBluetoothDeviceClassMinorPeripheral1Combo)
    private static let minorPeripheralJoystick = UInt32(kBluetoothDeviceClassMinorPeripheral2Joystick)
    private static let minorPeripheralGamepad = UInt32(kBluetoothDeviceClassMinorPeripheral2Gamepad)
    private static let minorPeripheralDigitizerTablet = UInt32(kBluetoothDeviceClassMinorPeripheral2DigitizerTablet)

    static func classify(_ descriptor: BluetoothDeviceDescriptor) -> DeviceClassification {
        let lowerName = normalizeWhitespace(descriptor.name.lowercased())

        switch descriptor.deviceClassMajor {
        case majorAudio:
            return DeviceClassification(
                category: .audio,
                symbolName: audioSymbol(minor: descriptor.deviceClassMinor, lowerName: lowerName)
            )
        case majorPeripheral:
            return DeviceClassification(
                category: .input,
                symbolName: inputSymbol(minor: descriptor.deviceClassMinor, lowerName: lowerName)
            )
        case majorComputer:
            return DeviceClassification(category: .devices, symbolName: "laptopcomputer")
        case majorPhone:
            return DeviceClassification(category: .devices, symbolName: "iphone")
        case majorWearable:
            if (descriptor.serviceClassMajor & serviceAudio) != 0 || matchesAudioName(lowerName) {
                return DeviceClassification(
                    category: .audio,
                    symbolName: audioSymbol(minor: descriptor.deviceClassMinor, lowerName: lowerName)
                )
            }
            return DeviceClassification(category: .devices, symbolName: "applewatch")
        case majorMiscellaneous, majorUnclassified:
            if let byName = classifyByName(lowerName) {
                return byName
            }
            if (descriptor.serviceClassMajor & serviceAudio) != 0 {
                return DeviceClassification(
                    category: .audio,
                    symbolName: audioSymbol(minor: descriptor.deviceClassMinor, lowerName: lowerName)
                )
            }
            return DeviceClassification(category: .other, symbolName: DeviceCategory.other.symbolName)
        default:
            if let byName = classifyByName(lowerName) {
                return byName
            }
            if (descriptor.serviceClassMajor & serviceAudio) != 0 {
                return DeviceClassification(
                    category: .audio,
                    symbolName: audioSymbol(minor: descriptor.deviceClassMinor, lowerName: lowerName)
                )
            }
            return DeviceClassification(category: .other, symbolName: DeviceCategory.other.symbolName)
        }
    }

    private static func classifyByName(_ lowerName: String) -> DeviceClassification? {
        if matchesInputName(lowerName) {
            return DeviceClassification(category: .input, symbolName: inputSymbol(minor: 0, lowerName: lowerName))
        }
        if matchesAudioName(lowerName) {
            return DeviceClassification(category: .audio, symbolName: audioSymbol(minor: 0, lowerName: lowerName))
        }
        if matchesDeviceName(lowerName) {
            return DeviceClassification(category: .devices, symbolName: deviceSymbol(lowerName: lowerName))
        }
        return nil
    }

    private static func matchesAudioName(_ lowerName: String) -> Bool {
        containsAny(lowerName, substrings: [
            "airpods", "headphone", "headset", "earbud", "earphone", "buds", "beats",
            "speaker", "soundbar", "homepod", "shokz", "aftershokz", "bose",
            "sennheiser", "jabra", "wh-1000", "wf-1000", "microphone",
            "sonos", "marshall", "stanmore", "jbl", "soundcore", "bang & olufsen",
        ]) || containsWholeWord(lowerName, words: ["pods", "audio", "mic"])
    }

    private static func matchesInputName(_ lowerName: String) -> Bool {
        containsAny(lowerName, substrings: [
            "trackpad", "mouse", "keyboard", "keychron", "hhkb", "numpad",
            "mx master", "mx keys", "mx mechanical", "mx anywhere", "mx vertical", "mx ergo",
            "nuphy", "lofree", "ergo k860", "wacom", "stream deck", "logitech lift",
            "gamepad", "controller", "dualsense", "dualshock", "joy-con",
            "stylus", "apple pencil",
        ])
    }

    private static func matchesDeviceName(_ lowerName: String) -> Bool {
        containsAny(lowerName, substrings: [
            "iphone", "ipad", "macbook", "imac", "mac mini", "mac studio",
            "mac pro", "apple watch", "pixel", "galaxy",
        ])
    }

    private static func audioSymbol(minor: UInt32, lowerName: String) -> String {
        if minor == minorAudioMicrophone || lowerName.contains("microphone") || containsWholeWord(lowerName, words: ["mic"]) {
            return "mic"
        }
        if minor == minorAudioLoudspeaker || minor == minorAudioPortable || minor == minorAudioHiFi
            || containsAny(lowerName, substrings: ["speaker", "soundbar", "homepod", "sonos", "stanmore"]) {
            return "speaker.wave.2"
        }
        return "headphones"
    }

    private static func inputSymbol(minor: UInt32, lowerName: String) -> String {
        let lowBits = minor & 0x0F
        if lowBits == minorPeripheralGamepad || lowBits == minorPeripheralJoystick
            || containsAny(lowerName, substrings: ["gamepad", "controller", "dualsense", "dualshock", "joy-con"]) {
            return "gamecontroller"
        }
        if lowBits == minorPeripheralDigitizerTablet || containsAny(lowerName, substrings: ["trackpad", "wacom"]) {
            return "rectangle.and.hand.point.up.left"
        }
        let highBits = minor & 0x30
        if highBits == minorPeripheralPointing || lowerName.contains("mouse")
            || containsAny(lowerName, substrings: ["mx master", "mx anywhere", "mx vertical", "mx ergo", "logitech lift"]) {
            return "computermouse"
        }
        if highBits == minorPeripheralKeyboard || highBits == minorPeripheralCombo
            || containsAny(lowerName, substrings: [
                "keyboard", "keychron", "hhkb", "mx keys", "mx mechanical",
                "nuphy", "lofree", "ergo k860", "numpad", "stream deck",
            ]) {
            return "keyboard"
        }
        return "keyboard"
    }

    private static func deviceSymbol(lowerName: String) -> String {
        if lowerName.contains("ipad") { return "ipad" }
        if lowerName.contains("watch") { return "applewatch" }
        if containsAny(lowerName, substrings: ["macbook", "imac", "mac mini", "mac studio", "mac pro"]) {
            return "laptopcomputer"
        }
        return "iphone"
    }

    private static func normalizeWhitespace(_ text: String) -> String {
        String(text.map { $0.isWhitespace ? " " : $0 })
    }

    private static func containsAny(_ text: String, substrings: [String]) -> Bool {
        substrings.contains { text.contains($0) }
    }

    private static func containsWholeWord(_ text: String, words: [String]) -> Bool {
        let tokens = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return words.contains { tokens.contains($0) }
    }
}

/// Unified row model merging paired Bluetooth devices with starred switchable devices
/// (including switchable devices currently unpaired from this Mac).
struct ManagedDevice: Identifiable, Equatable {
    let address: String
    let name: String
    let isPaired: Bool
    let isConnected: Bool
    let isSwitchable: Bool
    let isPrimarySwitchable: Bool
    let category: DeviceCategory
    let symbolName: String

    var id: String { address }
}

/// Ordered category section containing devices sorted with connected items first,
/// then switchable items, then alphabetically.
struct DeviceCategoryGroup: Identifiable, Equatable {
    let category: DeviceCategory
    let devices: [ManagedDevice]

    var id: DeviceCategory { category }
    var connectedCount: Int { devices.filter(\.isConnected).count }
}

/// Pure merger & grouper that unifies paired and remembered devices into non-empty category sections.
enum DeviceCategoryGrouper {
    static func canonicalAddress(_ raw: String) -> String {
        normalizeAddress(raw) ?? raw.lowercased()
    }

    static func deduplicatePaired(_ paired: [DeviceInfo]) -> [DeviceInfo] {
        var order: [String] = []
        order.reserveCapacity(paired.count)
        var byAddress: [String: DeviceInfo] = [:]
        byAddress.reserveCapacity(paired.count)

        for device in paired {
            let key = canonicalAddress(device.address)
            if let existing = byAddress[key] {
                byAddress[key] = preferredPairedDevice(existing, device)
            } else {
                order.append(key)
                byAddress[key] = device
            }
        }

        return order.compactMap { byAddress[$0] }
    }

    static func deduplicateRemembered(_ remembered: [RememberedDevice]) -> [RememberedDevice] {
        var order: [String] = []
        order.reserveCapacity(remembered.count)
        var byAddress: [String: RememberedDevice] = [:]
        byAddress.reserveCapacity(remembered.count)

        for item in remembered {
            let key = canonicalAddress(item.address)
            if let existing = byAddress[key] {
                byAddress[key] = preferredRememberedDevice(existing, item)
            } else {
                order.append(key)
                byAddress[key] = item
            }
        }

        return order.compactMap { byAddress[$0] }
    }

    static func mergeAndGroup(
        paired: [DeviceInfo],
        remembered: [RememberedDevice],
        hiddenAddresses: Set<String>
    ) -> [DeviceCategoryGroup] {
        let uniquePaired = deduplicatePaired(paired)
        let uniqueRemembered = deduplicateRemembered(remembered)
        let pairedByAddress = Dictionary(
            uniquePaired.map { (canonicalAddress($0.address), $0) },
            uniquingKeysWith: preferredPairedDevice
        )
        let rememberedSet = Set(uniqueRemembered.map { canonicalAddress($0.address) })
        let hiddenSet = Set(hiddenAddresses.map(canonicalAddress))
        let primaryAddress = uniqueRemembered.first.map { canonicalAddress($0.address) }

        var merged: [ManagedDevice] = []
        merged.reserveCapacity(uniquePaired.count + uniqueRemembered.count)

        for device in uniquePaired {
            let address = canonicalAddress(device.address)
            let isSwitchable = rememberedSet.contains(address)
            if !isSwitchable && hiddenSet.contains(address) {
                continue
            }
            merged.append(ManagedDevice(
                address: address,
                name: device.name,
                isPaired: true,
                isConnected: device.isConnected,
                isSwitchable: isSwitchable,
                isPrimarySwitchable: address == primaryAddress,
                category: device.category,
                symbolName: device.symbolName
            ))
        }

        // Include starred switchable devices even when currently unpaired from this Mac.
        for item in uniqueRemembered where pairedByAddress[canonicalAddress(item.address)] == nil {
            let address = canonicalAddress(item.address)
            let fallback = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
                name: item.name,
                deviceClassMajor: UInt32(kBluetoothDeviceClassMajorUnclassified)
            ))
            merged.append(ManagedDevice(
                address: address,
                name: item.name,
                isPaired: false,
                isConnected: false,
                isSwitchable: true,
                isPrimarySwitchable: address == primaryAddress,
                category: item.category ?? fallback.category,
                symbolName: item.symbolName ?? fallback.symbolName
            ))
        }

        return group(merged)
    }

    static func group(_ devices: [ManagedDevice]) -> [DeviceCategoryGroup] {
        let grouped = Dictionary(grouping: devices, by: \.category)
        return DeviceCategory.allCases.compactMap { category in
            guard let items = grouped[category], !items.isEmpty else { return nil }
            let sorted = items.sorted { lhs, rhs in
                if lhs.isConnected != rhs.isConnected {
                    return lhs.isConnected
                }
                if lhs.isSwitchable != rhs.isSwitchable {
                    return lhs.isSwitchable
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            return DeviceCategoryGroup(category: category, devices: sorted)
        }
    }

    private static func preferredPairedDevice(_ existing: DeviceInfo, _ candidate: DeviceInfo) -> DeviceInfo {
        if existing.isConnected != candidate.isConnected {
            return existing.isConnected ? existing : candidate
        }
        let existingScore = nameQualityScore(existing.name, address: existing.address)
        let candidateScore = nameQualityScore(candidate.name, address: candidate.address)
        if candidateScore > existingScore {
            return candidate
        }
        return existing
    }

    private static func preferredRememberedDevice(
        _ existing: RememberedDevice,
        _ candidate: RememberedDevice
    ) -> RememberedDevice {
        let existingScore = nameQualityScore(existing.name, address: existing.address)
        let candidateScore = nameQualityScore(candidate.name, address: candidate.address)
        if candidateScore != existingScore {
            return candidateScore > existingScore ? candidate : existing
        }
        let existingHasMetadata = existing.category != nil && existing.symbolName != nil
        let candidateHasMetadata = candidate.category != nil && candidate.symbolName != nil
        if candidateHasMetadata && !existingHasMetadata {
            return candidate
        }
        return existing
    }

    private static func nameQualityScore(_ name: String, address: String) -> Int {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return 0
        }
        if canonicalAddress(trimmed) == canonicalAddress(address) {
            return 1
        }
        return 2
    }
}
