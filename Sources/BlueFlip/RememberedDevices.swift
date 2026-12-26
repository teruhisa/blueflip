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
        return normalize(list)
    }

    static func save(_ list: [RememberedDevice], to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(normalize(list)) {
            defaults.set(data, forKey: key)
        }
    }

    /// Normalizes MAC addresses, drops invalid entries, and deduplicates by canonical address
    /// while preserving first-seen order and preferring populated metadata on duplicates.
    static func normalize(_ list: [RememberedDevice]) -> [RememberedDevice] {
        var order: [String] = []
        order.reserveCapacity(list.count)
        var byAddress: [String: RememberedDevice] = [:]
        byAddress.reserveCapacity(list.count)

        for item in list {
            guard let normalizedAddress = normalizeAddress(item.address) else { continue }
            var normalizedItem = item
            normalizedItem.address = normalizedAddress

            if let existing = byAddress[normalizedAddress] {
                byAddress[normalizedAddress] = mergeDuplicate(existing, normalizedItem)
            } else {
                order.append(normalizedAddress)
                byAddress[normalizedAddress] = normalizedItem
            }
        }

        return order.compactMap { byAddress[$0] }
    }

    private static func mergeDuplicate(
        _ existing: RememberedDevice,
        _ candidate: RememberedDevice
    ) -> RememberedDevice {
        let existingName = existing.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateName = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)

        let mergedName: String
        if existingName.isEmpty && !candidateName.isEmpty {
            mergedName = candidate.name
        } else if !existingName.isEmpty,
                  normalizeAddress(existingName) == existing.address,
                  !candidateName.isEmpty,
                  normalizeAddress(candidateName) != existing.address {
            mergedName = candidate.name
        } else {
            mergedName = existing.name
        }

        let mergedCategory = existing.category ?? candidate.category

        let existingSymbol = existing.symbolName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let candidateSymbol = candidate.symbolName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let mergedSymbol: String?
        if !existingSymbol.isEmpty {
            mergedSymbol = existing.symbolName
        } else if !candidateSymbol.isEmpty {
            mergedSymbol = candidate.symbolName
        } else {
            mergedSymbol = existing.symbolName ?? candidate.symbolName
        }

        return RememberedDevice(
            address: existing.address,
            name: mergedName,
            category: mergedCategory,
            symbolName: mergedSymbol
        )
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
