import Foundation

/// A device the user wants to move between Macs. Kept by address so it stays
/// listed (and grabbable) even after it has been unpaired from this Mac.
struct RememberedDevice: Codable, Identifiable, Hashable {
    var address: String
    var name: String
    var category: DeviceCategory?
    var symbolName: String?
    var id: String { address }
}

enum RememberedStore {
    private static let key = "rememberedDevices"

    static func load(from defaults: UserDefaults = .standard) -> [RememberedDevice] {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([RememberedDevice].self, from: data)
        else { return [] }
        return list
    }

    static func save(_ list: [RememberedDevice], to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: key)
        }
    }
}

/// Normalises "AA:BB:CC:DD:EE:FF" / "aa-bb-..." / "aabbcc..." into IOBluetooth's "aa-bb-cc-dd-ee-ff".
func normalizeAddress(_ raw: String) -> String? {
    let hex = raw.lowercased().filter { $0.isHexDigit }
    guard hex.count == 12 else { return nil }
    var parts: [String] = []
    var idx = hex.startIndex
    for _ in 0..<6 {
        let next = hex.index(idx, offsetBy: 2)
        parts.append(String(hex[idx..<next]))
        idx = next
    }
    return parts.joined(separator: "-")
}
