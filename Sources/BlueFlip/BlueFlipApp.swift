import Carbon
import SwiftUI
import UserNotifications

@main
struct BlueFlipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var bt = BluetoothManager.shared
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var hotKeys = HotKeyCenter.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(bt)
                .environmentObject(updater)
                .environmentObject(hotKeys)
        } label: {
            Image(nsImage: MenuBarIcon.image(isConnected: bt.hasActiveConnection))
                .accessibilityLabel(bt.hasActiveConnection ? "BlueFlip — Connected" : "BlueFlip")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        }
        let mods = controlKey | optionKey | cmdKey
        HotKeyCenter.shared.register(keyCode: kVK_ANSI_G, modifiers: mods, label: "⌃⌥⌘G") {
            MainActor.assumeIsolated { BluetoothManager.shared.grabPrimary() }
        }
        HotKeyCenter.shared.register(keyCode: kVK_ANSI_R, modifiers: mods, label: "⌃⌥⌘R") {
            MainActor.assumeIsolated { BluetoothManager.shared.releasePrimary() }
        }
        BluetoothManager.shared.startWakeMonitoring()
        _ = AppUpdater.shared
    }
}
