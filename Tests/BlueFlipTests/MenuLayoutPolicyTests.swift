import CoreGraphics
import XCTest
@testable import BlueFlip

final class MenuLayoutPolicyTests: XCTestCase {
    // MARK: - Helpers

    private func makeDevice(
        index: Int,
        category: DeviceCategory,
        isConnected: Bool = false
    ) -> ManagedDevice {
        ManagedDevice(
            address: String(format: "aa-bb-cc-dd-ee-%02x", index),
            name: "\(category.title) \(index)",
            isPaired: true,
            isConnected: isConnected,
            isSwitchable: false,
            isPrimarySwitchable: false,
            category: category,
            symbolName: category.symbolName
        )
    }

    private func makeGroup(
        _ category: DeviceCategory,
        count: Int,
        connected: Int = 0,
        startIndex: Int = 0
    ) -> DeviceCategoryGroup {
        let devices = (0..<count).map { offset in
            makeDevice(
                index: startIndex + offset,
                category: category,
                isConnected: offset < connected
            )
        }
        return DeviceCategoryGroup(category: category, devices: devices)
    }

    // MARK: - Threshold (< 8 vs >= 8)

    func testEmptyGroupsAndBelowThresholdNeverAutoCollapse() {
        XCTAssertEqual(MenuLayoutPolicy.totalVisibleDeviceCount(in: []), 0)
        XCTAssertEqual(MenuLayoutPolicy.defaultCollapsedCategories(for: []), [])

        // 7 total devices (just below threshold of 8), all disconnected.
        let sevenDevices: [DeviceCategoryGroup] = [
            makeGroup(.input, count: 2, connected: 0, startIndex: 0),
            makeGroup(.audio, count: 1, connected: 0, startIndex: 2),
            makeGroup(.devices, count: 2, connected: 0, startIndex: 3),
            makeGroup(.other, count: 2, connected: 0, startIndex: 5),
        ]

        XCTAssertEqual(MenuLayoutPolicy.totalVisibleDeviceCount(in: sevenDevices), 7)
        XCTAssertEqual(MenuLayoutPolicy.defaultCollapsedCategories(for: sevenDevices), [])
        XCTAssertEqual(
            MenuLayoutPolicy.resolvedCollapsedCategories(for: sevenDevices, userOverrides: [:]),
            []
        )
    }

    func testThresholdBoundaryAtEightDevicesAutoCollapsesInactiveSecondaryCategoriesOnly() {
        // Exactly 8 devices, 0 connected across all categories.
        let eightDevices: [DeviceCategoryGroup] = [
            makeGroup(.input, count: 2, connected: 0, startIndex: 0),
            makeGroup(.audio, count: 2, connected: 0, startIndex: 2),
            makeGroup(.devices, count: 2, connected: 0, startIndex: 4),
            makeGroup(.other, count: 2, connected: 0, startIndex: 6),
        ]

        XCTAssertEqual(MenuLayoutPolicy.totalVisibleDeviceCount(in: eightDevices), 8)
        XCTAssertEqual(
            MenuLayoutPolicy.defaultCollapsedCategories(for: eightDevices),
            [.devices, .other]
        )
    }

    // MARK: - Connected Devices & Primary Categories

    func testConnectedSecondaryCategoryStaysExpandedWhileInactiveSecondaryAutoCollapses() {
        let groupsWithConnectedDevice: [DeviceCategoryGroup] = [
            makeGroup(.input, count: 3, connected: 1, startIndex: 0),
            makeGroup(.audio, count: 3, connected: 0, startIndex: 3),
            makeGroup(.devices, count: 2, connected: 1, startIndex: 6),
            makeGroup(.other, count: 2, connected: 0, startIndex: 8),
        ]

        XCTAssertEqual(
            MenuLayoutPolicy.defaultCollapsedCategories(for: groupsWithConnectedDevice),
            [.other]
        )

        let groupsWithBothSecondaryConnected: [DeviceCategoryGroup] = [
            makeGroup(.input, count: 2, connected: 0, startIndex: 0),
            makeGroup(.audio, count: 2, connected: 0, startIndex: 2),
            makeGroup(.devices, count: 3, connected: 1, startIndex: 4),
            makeGroup(.other, count: 3, connected: 2, startIndex: 7),
        ]

        XCTAssertEqual(
            MenuLayoutPolicy.defaultCollapsedCategories(for: groupsWithBothSecondaryConnected),
            []
        )
    }

    func testInputAndAudioAreNeverAutoCollapsedEvenWhenLargeAndDisconnected() {
        let primaryOnlyLarge: [DeviceCategoryGroup] = [
            makeGroup(.input, count: 6, connected: 0, startIndex: 0),
            makeGroup(.audio, count: 6, connected: 0, startIndex: 6),
        ]

        XCTAssertFalse(MenuLayoutPolicy.isAutoCollapsible(.input))
        XCTAssertFalse(MenuLayoutPolicy.isAutoCollapsible(.audio))
        XCTAssertTrue(MenuLayoutPolicy.isAutoCollapsible(.devices))
        XCTAssertTrue(MenuLayoutPolicy.isAutoCollapsible(.other))
        XCTAssertEqual(MenuLayoutPolicy.defaultCollapsedCategories(for: primaryOnlyLarge), [])
    }

    // MARK: - User Override Preservation

    func testExpandingAutoCollapsedCategoryPersistsAcrossRefreshes() {
        let initialGroups: [DeviceCategoryGroup] = [
            makeGroup(.input, count: 3, connected: 1, startIndex: 0),
            makeGroup(.audio, count: 2, connected: 1, startIndex: 3),
            makeGroup(.devices, count: 3, connected: 0, startIndex: 5),
            makeGroup(.other, count: 2, connected: 0, startIndex: 8),
        ]

        // Initial load: .devices and .other are auto-collapsed.
        XCTAssertEqual(
            MenuLayoutPolicy.resolvedCollapsedCategories(for: initialGroups, userOverrides: [:]),
            [.devices, .other]
        )

        // User expands .devices manually.
        let overrides = MenuLayoutPolicy.toggling(.devices, for: initialGroups, userOverrides: [:])
        XCTAssertEqual(overrides[.devices], false)
        XCTAssertEqual(
            MenuLayoutPolicy.resolvedCollapsedCategories(for: initialGroups, userOverrides: overrides),
            [.other]
        )

        // Subsequent refresh with even more devices still respects user's expansion of .devices.
        let refreshedGroups: [DeviceCategoryGroup] = [
            makeGroup(.input, count: 4, connected: 1, startIndex: 0),
            makeGroup(.audio, count: 4, connected: 1, startIndex: 4),
            makeGroup(.devices, count: 4, connected: 0, startIndex: 8),
            makeGroup(.other, count: 3, connected: 0, startIndex: 12),
        ]
        XCTAssertEqual(
            MenuLayoutPolicy.resolvedCollapsedCategories(for: refreshedGroups, userOverrides: overrides),
            [.other]
        )

        // If a device in untouched .other later connects, .other auto-expands while .devices stays expanded.
        let otherConnectedGroups: [DeviceCategoryGroup] = [
            makeGroup(.input, count: 4, connected: 1, startIndex: 0),
            makeGroup(.audio, count: 4, connected: 1, startIndex: 4),
            makeGroup(.devices, count: 4, connected: 0, startIndex: 8),
            makeGroup(.other, count: 3, connected: 1, startIndex: 12),
        ]
        XCTAssertEqual(
            MenuLayoutPolicy.resolvedCollapsedCategories(for: otherConnectedGroups, userOverrides: overrides),
            []
        )
    }

    func testManualCollapseOfPrimaryOrConnectedCategoryIsPreservedAndToggleable() {
        let groups: [DeviceCategoryGroup] = [
            makeGroup(.input, count: 3, connected: 1, startIndex: 0),
            makeGroup(.audio, count: 3, connected: 1, startIndex: 3),
            makeGroup(.devices, count: 3, connected: 1, startIndex: 6),
        ]

        // Collapse primary category (.input) and connected secondary category (.devices).
        var overrides = MenuLayoutPolicy.toggling(.input, for: groups, userOverrides: [:])
        overrides = MenuLayoutPolicy.toggling(.devices, for: groups, userOverrides: overrides)

        XCTAssertEqual(
            MenuLayoutPolicy.resolvedCollapsedCategories(for: groups, userOverrides: overrides),
            [.input, .devices]
        )

        // Even if total device count drops below 8, explicit user collapse stays respected.
        let smallerGroups: [DeviceCategoryGroup] = [
            makeGroup(.input, count: 1, connected: 1, startIndex: 0),
            makeGroup(.devices, count: 1, connected: 1, startIndex: 1),
        ]
        XCTAssertEqual(
            MenuLayoutPolicy.resolvedCollapsedCategories(for: smallerGroups, userOverrides: overrides),
            [.input, .devices]
        )

        // Toggling .input again expands it back.
        overrides = MenuLayoutPolicy.toggling(.input, for: smallerGroups, userOverrides: overrides)
        XCTAssertEqual(
            MenuLayoutPolicy.resolvedCollapsedCategories(for: smallerGroups, userOverrides: overrides),
            [.devices]
        )
    }

    func testOverridesForTemporarilyAbsentCategoriesReapplyWhenCategoryReturns() {
        let withOther: [DeviceCategoryGroup] = [
            makeGroup(.input, count: 2, connected: 1, startIndex: 0),
            makeGroup(.other, count: 1, connected: 0, startIndex: 2),
        ]
        let overrides = MenuLayoutPolicy.toggling(.other, for: withOther, userOverrides: [:])
        XCTAssertEqual(overrides[.other], true)

        let withoutOther: [DeviceCategoryGroup] = [
            makeGroup(.input, count: 2, connected: 1, startIndex: 0),
        ]
        XCTAssertEqual(
            MenuLayoutPolicy.resolvedCollapsedCategories(for: withoutOther, userOverrides: overrides),
            []
        )

        // When .other reappears, the saved manual collapse still applies.
        XCTAssertEqual(
            MenuLayoutPolicy.resolvedCollapsedCategories(for: withOther, userOverrides: overrides),
            [.other]
        )
    }

    // MARK: - ScrollView Height Clamping

    func testClampedDeviceListHeightShrinksForCompactListsAndCapsOverflowingLists() {
        XCTAssertNil(MenuLayoutPolicy.clampedDeviceListHeight(for: 0))
        XCTAssertNil(MenuLayoutPolicy.clampedDeviceListHeight(for: -40))
        XCTAssertNil(MenuLayoutPolicy.clampedDeviceListHeight(for: .nan))
        XCTAssertNil(MenuLayoutPolicy.clampedDeviceListHeight(for: .infinity))

        // Compact lists fit content height closely (rounded up to avoid subpixel clipping).
        XCTAssertEqual(MenuLayoutPolicy.clampedDeviceListHeight(for: 120), 120)
        XCTAssertEqual(MenuLayoutPolicy.clampedDeviceListHeight(for: 148.2), 149)
        XCTAssertEqual(
            MenuLayoutPolicy.clampedDeviceListHeight(for: MenuLayoutPolicy.maxDeviceListHeight),
            MenuLayoutPolicy.maxDeviceListHeight
        )

        // Long lists cap cleanly at maxDeviceListHeight so scrolling takes over.
        XCTAssertEqual(
            MenuLayoutPolicy.clampedDeviceListHeight(for: MenuLayoutPolicy.maxDeviceListHeight + 0.5),
            MenuLayoutPolicy.maxDeviceListHeight
        )
        XCTAssertEqual(
            MenuLayoutPolicy.clampedDeviceListHeight(for: 920),
            MenuLayoutPolicy.maxDeviceListHeight
        )
    }
}
