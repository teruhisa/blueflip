import AppKit
import Foundation
import XCTest
@testable import BlueFlip

@MainActor
private final class MockMacActivityChecker: MacActivityChecking {
    var isScreenLocked = false
    var isOnConsoleSession = true
    var hasAwakeDisplay = true
}

@MainActor
final class WakeObserverTests: XCTestCase {
    func testIsMacActiveRequiresAllSixSignals() {
        let workspace = NotificationCenter()
        let distributed = NotificationCenter()
        let checker = MockMacActivityChecker()
        let observer = WakeObserver(
            workspaceCenter: workspace,
            distributedCenter: distributed,
            activityChecker: checker
        )
        observer.start(onBecomeActive: {}, onBecomeInactive: {})
        defer { observer.stop() }

        XCTAssertTrue(observer.isMacActive)

        checker.isScreenLocked = true
        XCTAssertFalse(observer.isMacActive)
        checker.isScreenLocked = false

        checker.isOnConsoleSession = false
        XCTAssertFalse(observer.isMacActive)
        checker.isOnConsoleSession = true

        checker.hasAwakeDisplay = false
        XCTAssertFalse(observer.isMacActive)
        checker.hasAwakeDisplay = true

        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertFalse(observer.isMacActive)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertTrue(observer.isMacActive)

        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        XCTAssertFalse(observer.isMacActive)
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        XCTAssertTrue(observer.isMacActive)

        distributed.post(name: WakeObserver.screenLockedNotification, object: nil)
        XCTAssertFalse(observer.isMacActive)
        distributed.post(name: WakeObserver.screenUnlockedNotification, object: nil)
        XCTAssertTrue(observer.isMacActive)
    }

    func testDarkWakeAndLockScreenNeverTriggerActiveCallback() {
        let workspace = NotificationCenter()
        let distributed = NotificationCenter()
        let checker = MockMacActivityChecker()
        var activeCount = 0

        let observer = WakeObserver(
            workspaceCenter: workspace,
            distributedCenter: distributed,
            activityChecker: checker,
            debounceInterval: 5
        )
        observer.start(onBecomeActive: { activeCount += 1 })
        defer { observer.stop() }

        // Screen locked -> display wake should NOT trigger.
        checker.isScreenLocked = true
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertEqual(activeCount, 0)

        // Display asleep (Power Nap / closed lid) -> session active should NOT trigger.
        checker.isScreenLocked = false
        checker.hasAwakeDisplay = false
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        XCTAssertEqual(activeCount, 0)

        // Background Fast User Switching session -> unlock should NOT trigger.
        checker.hasAwakeDisplay = true
        checker.isOnConsoleSession = false
        distributed.post(name: WakeObserver.screenUnlockedNotification, object: nil)
        XCTAssertEqual(activeCount, 0)
    }

    func testUnlockTrustsEventAndDebounceCollapsesRapidTransitions() {
        let workspace = NotificationCenter()
        let distributed = NotificationCenter()
        let checker = MockMacActivityChecker()
        var currentTime = Date(timeIntervalSince1970: 1_000)
        var activeCount = 0
        var inactiveCount = 0

        let observer = WakeObserver(
            workspaceCenter: workspace,
            distributedCenter: distributed,
            activityChecker: checker,
            debounceInterval: 5,
            now: { currentTime }
        )
        observer.start(
            onBecomeActive: { activeCount += 1 },
            onBecomeInactive: { inactiveCount += 1 }
        )
        defer { observer.stop() }

        // Even if CGSession still reports locked briefly when screenIsUnlocked arrives, trustUnlocked fires once.
        checker.isScreenLocked = true
        distributed.post(name: WakeObserver.screenUnlockedNotification, object: nil)
        XCTAssertEqual(activeCount, 1)

        // Subsequent display wake within debounce window is collapsed.
        checker.isScreenLocked = false
        currentTime = currentTime.addingTimeInterval(2)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertEqual(activeCount, 1)

        // Sleep cancels via onBecomeInactive; waking after debounce window triggers again.
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        XCTAssertEqual(inactiveCount, 1)

        currentTime = currentTime.addingTimeInterval(6)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertEqual(activeCount, 2)

        // Stopping removes observers.
        observer.stop()
        currentTime = currentTime.addingTimeInterval(10)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertEqual(activeCount, 2)
    }

    func testWillSleepThenDidWakeClearsSleepingAndTriggersActive() {
        let workspace = NotificationCenter()
        let distributed = NotificationCenter()
        let checker = MockMacActivityChecker()
        var activeCount = 0
        var inactiveCount = 0

        let observer = WakeObserver(
            workspaceCenter: workspace,
            distributedCenter: distributed,
            activityChecker: checker
        )
        observer.start(
            onBecomeActive: { activeCount += 1 },
            onBecomeInactive: { inactiveCount += 1 }
        )
        defer { observer.stop() }

        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertFalse(observer.isMacActive)
        XCTAssertEqual(inactiveCount, 1)

        // Real wake where only didWakeNotification fires (without screensDidWakeNotification).
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertTrue(observer.isMacActive)
        XCTAssertEqual(activeCount, 1)
    }

    func testWillSleepThenDarkWakeClearsSleepingWithoutTriggeringActive() {
        let workspace = NotificationCenter()
        let distributed = NotificationCenter()
        let checker = MockMacActivityChecker()
        var activeCount = 0

        let observer = WakeObserver(
            workspaceCenter: workspace,
            distributedCenter: distributed,
            activityChecker: checker
        )
        observer.start(onBecomeActive: { activeCount += 1 })
        defer { observer.stop() }

        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertFalse(observer.isMacActive)

        // Dark Wake: system wakes while display remains asleep.
        checker.hasAwakeDisplay = false
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(activeCount, 0)
        XCTAssertFalse(observer.isMacActive)

        // Confirm isSleeping was cleared (not stuck true): once display is awake, isMacActive is true.
        checker.hasAwakeDisplay = true
        XCTAssertTrue(observer.isMacActive)
    }

    func testRapidInactiveTransitionsResetDebounceWhileDuplicateActiveEventsRemainDebounced() {
        let workspace = NotificationCenter()
        let distributed = NotificationCenter()
        let checker = MockMacActivityChecker()
        var currentTime = Date(timeIntervalSince1970: 2_000)
        var activeCount = 0
        var inactiveCount = 0

        let observer = WakeObserver(
            workspaceCenter: workspace,
            distributedCenter: distributed,
            activityChecker: checker,
            debounceInterval: 5,
            now: { currentTime }
        )
        observer.start(
            onBecomeActive: { activeCount += 1 },
            onBecomeInactive: { inactiveCount += 1 }
        )
        defer { observer.stop() }

        // Initial unlock triggers active.
        distributed.post(name: WakeObserver.screenUnlockedNotification, object: nil)
        XCTAssertEqual(activeCount, 1)

        // Duplicate active event without an inactive transition stays debounced.
        currentTime = currentTime.addingTimeInterval(1)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(activeCount, 1)

        // Quick lock -> re-unlock within debounceInterval must trigger a second time.
        currentTime = currentTime.addingTimeInterval(1)
        distributed.post(name: WakeObserver.screenLockedNotification, object: nil)
        XCTAssertEqual(inactiveCount, 1)

        currentTime = currentTime.addingTimeInterval(1)
        distributed.post(name: WakeObserver.screenUnlockedNotification, object: nil)
        XCTAssertEqual(activeCount, 2)

        // Quick sleep -> didWake within debounceInterval also resets debounce.
        currentTime = currentTime.addingTimeInterval(1)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertEqual(inactiveCount, 2)

        currentTime = currentTime.addingTimeInterval(1)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(activeCount, 3)

        // Quick session resign -> becomeActive within debounceInterval also resets debounce.
        currentTime = currentTime.addingTimeInterval(1)
        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        XCTAssertEqual(inactiveCount, 3)

        currentTime = currentTime.addingTimeInterval(1)
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        XCTAssertEqual(activeCount, 4)

        // Immediate duplicate active event right after remains debounced.
        currentTime = currentTime.addingTimeInterval(1)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertEqual(activeCount, 4)
    }

    func testSystemMacActivityCheckerFailsClosedOnNilSessionDictionary() {
        let nilSessionChecker = SystemMacActivityChecker(sessionDictionaryProvider: { nil })
        XCTAssertTrue(nilSessionChecker.isScreenLocked)
        XCTAssertFalse(nilSessionChecker.isOnConsoleSession)

        let activeUnlockedChecker = SystemMacActivityChecker(sessionDictionaryProvider: {
            [kCGSessionOnConsoleKey as String: true]
        })
        XCTAssertFalse(activeUnlockedChecker.isScreenLocked)
        XCTAssertTrue(activeUnlockedChecker.isOnConsoleSession)

        let lockedOffConsoleChecker = SystemMacActivityChecker(sessionDictionaryProvider: {
            [
                "CGSSessionScreenIsLocked": true,
                kCGSessionOnConsoleKey as String: false,
            ]
        })
        XCTAssertTrue(lockedOffConsoleChecker.isScreenLocked)
        XCTAssertFalse(lockedOffConsoleChecker.isOnConsoleSession)
    }
}
