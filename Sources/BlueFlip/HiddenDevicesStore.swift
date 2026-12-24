import Foundation

/// Persists Bluetooth device addresses the user chose to hide from the paired list.
enum HiddenDevicesStore {
    private static let key = "hiddenDeviceAddresses"

    static func load(from defaults: UserDefaults = .standard) -> Set<String> {
        let rawList = defaults.stringArray(forKey: key) ?? []
        return Set(rawList.compactMap { normalizeAddress($0) })
    }

    static func save(_ addresses: Set<String>, to defaults: UserDefaults = .standard) {
        defaults.set(addresses.sorted(), forKey: key)
    }
}
