import Foundation

/// Persists global and per-device preferences for auto-connecting on Mac wake.
struct AutoConnectPreferences: Equatable {
    var isEnabled: Bool
    var deviceAddresses: Set<String>
}

enum AutoConnectStore {
    private static let enabledKey = "autoConnectOnWakeEnabled"
    private static let addressesKey = "autoConnectOnWakeAddresses"

    static func load(from defaults: UserDefaults = .standard) -> AutoConnectPreferences {
        let isEnabled = defaults.bool(forKey: enabledKey)
        let rawList = defaults.stringArray(forKey: addressesKey) ?? []
        let addresses = Set(rawList.compactMap { normalizeAddress($0) })
        return AutoConnectPreferences(isEnabled: isEnabled, deviceAddresses: addresses)
    }

    static func save(_ prefs: AutoConnectPreferences, to defaults: UserDefaults = .standard) {
        defaults.set(prefs.isEnabled, forKey: enabledKey)
        defaults.set(prefs.deviceAddresses.sorted(), forKey: addressesKey)
    }
}
