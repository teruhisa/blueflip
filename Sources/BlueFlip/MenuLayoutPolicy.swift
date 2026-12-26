import CoreGraphics
import Foundation

/// Pure layout and auto-collapse policy for the menu bar popover's device list.
enum MenuLayoutPolicy {
    /// Maximum height (in points) for the scrollable device list before vertical scrolling engages.
    static let maxDeviceListHeight: CGFloat = 420

    /// Minimum total visible device count at which inactive secondary categories auto-collapse.
    static let autoCollapseDeviceThreshold = 8

    /// Primary categories that remain expanded by default regardless of device count or connection state.
    static let primaryCategories: Set<DeviceCategory> = [.input, .audio]

    /// Returns whether a category is eligible for automatic collapsing when the device list is large.
    static func isAutoCollapsible(_ category: DeviceCategory) -> Bool {
        !primaryCategories.contains(category)
    }

    /// Returns the total number of visible devices across all category groups.
    static func totalVisibleDeviceCount(in groups: [DeviceCategoryGroup]) -> Int {
        groups.reduce(0) { $0 + $1.devices.count }
    }

    /// Computes the default set of collapsed categories before applying any manual user overrides.
    /// When total visible devices >= `autoCollapseDeviceThreshold`, non-primary categories
    /// (`.devices`, `.other`) with zero connected devices are auto-collapsed.
    static func defaultCollapsedCategories(for groups: [DeviceCategoryGroup]) -> Set<DeviceCategory> {
        guard totalVisibleDeviceCount(in: groups) >= autoCollapseDeviceThreshold else {
            return []
        }

        var collapsed: Set<DeviceCategory> = []
        for group in groups where isAutoCollapsible(group.category) && group.connectedCount == 0 {
            collapsed.insert(group.category)
        }
        return collapsed
    }

    /// Resolves the effective collapsed categories by layering manual user overrides on top of
    /// the default auto-collapse policy.
    static func resolvedCollapsedCategories(
        for groups: [DeviceCategoryGroup],
        userOverrides: [DeviceCategory: Bool]
    ) -> Set<DeviceCategory> {
        let presentCategories = Set(groups.map(\.category))
        var collapsed = defaultCollapsedCategories(for: groups)

        for (category, isCollapsed) in userOverrides where presentCategories.contains(category) {
            if isCollapsed {
                collapsed.insert(category)
            } else {
                collapsed.remove(category)
            }
        }
        return collapsed
    }

    /// Returns updated user overrides after manually toggling a category's collapsed state.
    static func toggling(
        _ category: DeviceCategory,
        for groups: [DeviceCategoryGroup],
        userOverrides: [DeviceCategory: Bool]
    ) -> [DeviceCategory: Bool] {
        let currentlyCollapsed = resolvedCollapsedCategories(
            for: groups,
            userOverrides: userOverrides
        ).contains(category)

        var updated = userOverrides
        updated[category] = !currentlyCollapsed
        return updated
    }

    /// Clamps measured device-list content height so compact lists shrink to fit while long lists
    /// cap at `maxDeviceListHeight` and scroll.
    static func clampedDeviceListHeight(for contentHeight: CGFloat) -> CGFloat? {
        guard contentHeight.isFinite, contentHeight > 0 else { return nil }
        return min(ceil(contentHeight), maxDeviceListHeight)
    }
}

/// Persists manual category collapse/expand overrides across popover rebuilds and app restarts.
enum CategoryCollapseStore {
    static let defaultsKey = "categoryCollapseOverrides"

    static func load(from defaults: UserDefaults = .standard) -> [DeviceCategory: Bool] {
        guard let rawDict = defaults.dictionary(forKey: defaultsKey) else {
            return [:]
        }

        var overrides: [DeviceCategory: Bool] = [:]
        for (rawKey, rawValue) in rawDict {
            guard let category = DeviceCategory(rawValue: rawKey),
                  let number = rawValue as? NSNumber,
                  CFGetTypeID(number) == CFBooleanGetTypeID() else {
                continue
            }
            overrides[category] = number.boolValue
        }
        return overrides
    }

    static func save(_ overrides: [DeviceCategory: Bool], to defaults: UserDefaults = .standard) {
        let rawDict = Dictionary(uniqueKeysWithValues: overrides.map { ($0.key.rawValue, $0.value) })
        defaults.set(rawDict, forKey: defaultsKey)
    }
}
