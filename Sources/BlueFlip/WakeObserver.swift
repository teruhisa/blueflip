import AppKit
import CoreGraphics
import Foundation

/// Queries live macOS session and display state so wake auto-connect never runs
/// while the Mac is locked, asleep, closed, or in a background user session.
@MainActor
protocol MacActivityChecking: AnyObject {
    var isScreenLocked: Bool { get }
    var isOnConsoleSession: Bool { get }
    var hasAwakeDisplay: Bool { get }
}

@MainActor
final class SystemMacActivityChecker: MacActivityChecking {
    private let sessionDictionaryProvider: () -> [String: Any]?

    init(
        sessionDictionaryProvider: @escaping () -> [String: Any]? = {
            CGSessionCopyCurrentDictionary() as? [String: Any]
        }
    ) {
        self.sessionDictionaryProvider = sessionDictionaryProvider
    }

    var isScreenLocked: Bool {
        guard let dict = sessionDictionaryProvider() else {
            return true
        }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    var isOnConsoleSession: Bool {
        guard let dict = sessionDictionaryProvider() else {
            return false
        }
        return (dict[kCGSessionOnConsoleKey as String] as? Bool) ?? false
    }

    var hasAwakeDisplay: Bool {
        var displayCount: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &displayCount) == .success else {
            return false
        }
        return displays.prefix(Int(displayCount)).contains { CGDisplayIsAsleep($0) == 0 }
    }
}

/// Observes macOS display wake, screen unlock, and console-session transitions.
/// Triggers `onBecomeActive` only when the Mac is actually active (unlocked, on console,
/// and display is on) and triggers `onBecomeInactive` immediately on sleep, lock, or
/// session switch so any in-flight auto-connect probe cancels.
@MainActor
final class WakeObserver {
    static let screenLockedNotification = Notification.Name("com.apple.screenIsLocked")
    static let screenUnlockedNotification = Notification.Name("com.apple.screenIsUnlocked")

    private let workspaceCenter: NotificationCenter
    private let distributedCenter: NotificationCenter
    private let activityChecker: MacActivityChecking
    private let debounceInterval: TimeInterval
    private let now: () -> Date

    private var workspaceTokens: [NSObjectProtocol] = []
    private var distributedTokens: [NSObjectProtocol] = []
    private var lastTrigger: Date?

    private var isSleeping = false
    private var isLockedByEvent = false
    private var isSessionResigned = false

    init(
        workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        distributedCenter: NotificationCenter = DistributedNotificationCenter.default(),
        activityChecker: MacActivityChecking? = nil,
        debounceInterval: TimeInterval = 5,
        now: @escaping () -> Date = Date.init
    ) {
        self.workspaceCenter = workspaceCenter
        self.distributedCenter = distributedCenter
        self.activityChecker = activityChecker ?? SystemMacActivityChecker()
        self.debounceInterval = debounceInterval
        self.now = now
    }

    /// True only when the Mac is awake, display is on, screen is unlocked, and this
    /// user session is active on the console.
    var isMacActive: Bool {
        !isSleeping
            && !isLockedByEvent
            && !isSessionResigned
            && !activityChecker.isScreenLocked
            && activityChecker.isOnConsoleSession
            && activityChecker.hasAwakeDisplay
    }

    func start(
        onBecomeActive: @escaping @MainActor () -> Void,
        onBecomeInactive: @escaping @MainActor () -> Void = {}
    ) {
        stop()

        // Active triggers: system/display wake, console session activation, and screen unlock.
        let wakeNames: [Notification.Name] = [
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.didWakeNotification,
        ]
        for name in wakeNames {
            workspaceTokens.append(
                workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.isSleeping = false
                        self.triggerIfActive(trustUnlocked: false, onBecomeActive: onBecomeActive)
                    }
                }
            )
        }

        workspaceTokens.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.sessionDidBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isSessionResigned = false
                    self.triggerIfActive(trustUnlocked: false, onBecomeActive: onBecomeActive)
                }
            }
        )

        distributedTokens.append(
            distributedCenter.addObserver(
                forName: Self.screenUnlockedNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isLockedByEvent = false
                    self.isSleeping = false
                    self.triggerIfActive(trustUnlocked: true, onBecomeActive: onBecomeActive)
                }
            }
        )

        // Inactive transitions: immediately cancel any in-flight wake probes and clear debounce.
        let sleepNames: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
        ]
        for name in sleepNames {
            workspaceTokens.append(
                workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.isSleeping = true
                        self.lastTrigger = nil
                        onBecomeInactive()
                    }
                }
            )
        }

        workspaceTokens.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.sessionDidResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isSessionResigned = true
                    self.lastTrigger = nil
                    onBecomeInactive()
                }
            }
        )

        distributedTokens.append(
            distributedCenter.addObserver(
                forName: Self.screenLockedNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isLockedByEvent = true
                    self.lastTrigger = nil
                    onBecomeInactive()
                }
            }
        )
    }

    func stop() {
        for token in workspaceTokens {
            workspaceCenter.removeObserver(token)
        }
        workspaceTokens.removeAll()

        for token in distributedTokens {
            distributedCenter.removeObserver(token)
        }
        distributedTokens.removeAll()
    }

    private func triggerIfActive(
        trustUnlocked: Bool,
        onBecomeActive: @escaping @MainActor () -> Void
    ) {
        let unlocked = trustUnlocked ? !isLockedByEvent : (!isLockedByEvent && !activityChecker.isScreenLocked)
        let active = !isSleeping
            && !isSessionResigned
            && unlocked
            && activityChecker.isOnConsoleSession
            && activityChecker.hasAwakeDisplay
        guard active else { return }

        let current = now()
        if let lastTrigger, current.timeIntervalSince(lastTrigger) < debounceInterval {
            return
        }
        lastTrigger = current
        onBecomeActive()
    }
}
