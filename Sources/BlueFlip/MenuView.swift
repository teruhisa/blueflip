import ServiceManagement
import SwiftUI

struct MenuView: View {
    @EnvironmentObject var bt: BluetoothManager
    @EnvironmentObject var updater: AppUpdater
    @ObservedObject private var hotKeys = HotKeyCenter.shared
    @State private var categoryCollapseOverrides: [DeviceCategory: Bool] = CategoryCollapseStore.load()
    @State private var deviceListContentHeight: CGFloat = 0
    @State private var showHidden = false
    @State private var loginItem = LoginItemState(status: SMAppService.mainApp.status)

    private static let loginItemsSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
    )

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let banner = BluetoothAccessBannerPresentation(state: bt.bluetoothAccessState) {
                bluetoothAccessBanner(banner)
            }

            scrollableDeviceList

            Divider()

            if let forgotten = bt.lastForgottenUnpaired {
                undoForgetBanner(forgotten)
            }

            if !bt.status.isEmpty {
                statusLine
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(bt.remembered.isEmpty
                     ? "Star (☆) a device to enable Grab/Release & hotkeys"
                     : "⌃⌥⌘G grab · ⌃⌥⌘R release → \(bt.primaryRememberedName ?? "first ★ device")")
                    .font(.caption2).foregroundStyle(.tertiary)
                    .lineLimit(1)

                if !hotKeys.failedShortcuts.isEmpty {
                    Text("Shortcut unavailable: \(hotKeys.failedShortcuts.joined(separator: ", ")) (used by another app)")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Auto-connect on wake", isOn: Binding(
                    get: { bt.autoConnectOnWake },
                    set: { bt.setAutoConnectOnWake($0) }
                ))
                .toggleStyle(.checkbox)
                .help("Only auto-connects when this Mac is unlocked with the display on")

                if bt.autoConnectOnWake && bt.activeAutoConnectAddresses.isEmpty {
                    Text("Click the bolt icon next to a headset or device above to auto-connect it when this Mac opens.")
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Toggle("Launch at login", isOn: Binding(
                        get: { loginItem.isEnabled },
                        set: { setLaunchAtLogin($0) }
                    ))
                    .toggleStyle(.checkbox)
                    Spacer()
                    Button("Refresh") { bt.refresh() }
                    Button("Quit") { NSApp.terminate(nil) }
                }

                if loginItem.needsApproval {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("Approve BlueFlip in System Settings → General → Login Items")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open…") {
                            if let url = Self.loginItemsSettingsURL {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .font(.caption2)
                        .buttonStyle(.link)
                    }
                }

                if let errorMessage = loginItem.errorMessage {
                    Text(errorMessage)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                HStack(spacing: 8) {
                    if updater.isConfigured {
                        Toggle("Auto-check updates", isOn: Binding(
                            get: { updater.automaticallyChecksForUpdates },
                            set: { updater.setAutomaticallyChecksForUpdates($0) }
                        ))
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    } else {
                        Text("Updates not configured")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text(updater.displayVersion)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Button("Check for Updates…") {
                        updater.checkForUpdates()
                    }
                    .controlSize(.small)
                    .disabled(!updater.isConfigured || !updater.canCheckForUpdates)
                    .help(updater.isConfigured
                          ? "Check GitHub Releases for a newer version of BlueFlip"
                          : "Run scripts/setup-sparkle-keys.sh to configure Sparkle EdDSA signing")
                }
            }
        }
        .padding(12)
        .frame(width: 416)
        .onAppear {
            bt.refresh()
            loginItem.refresh(status: SMAppService.mainApp.status)
        }
    }

    private func undoForgetBanner(_ forgotten: ForgottenUnpairedDevice) -> some View {
        HStack(spacing: 8) {
            Text("Removed unpaired \(Text(forgotten.device.name).bold())")
                .font(.caption)
                .lineLimit(1)
                .help("Removed unpaired \(forgotten.device.name)")
            Spacer(minLength: 4)
            Button("Undo") {
                bt.undoForgetUnpaired()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("Restore \(forgotten.device.name)")
            Button {
                bt.dismissUndoForget()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss undo banner")
            .accessibilityLabel("Dismiss undo banner")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.orange.opacity(0.38), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var statusLine: some View {
        if bt.statusIsError {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                Text(bt.status)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Dismiss") {
                    bt.clearStatus()
                }
                .font(.caption)
                .buttonStyle(.link)
                .help("Dismiss error")
                .accessibilityLabel("Dismiss error")
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(bt.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if bt.busy.isEmpty {
                    Button {
                        bt.clearStatus()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss status")
                    .accessibilityLabel("Dismiss status")
                }
            }
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        var caughtError: Error?
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            caughtError = error
        }
        loginItem.applyUpdate(
            targetEnabled: enabled,
            resultingStatus: SMAppService.mainApp.status,
            error: caughtError
        )
    }

    private func bluetoothAccessBanner(_ banner: BluetoothAccessBannerPresentation) -> some View {
        let tint: Color = banner.tone == .warning ? .orange : .red
        let fillOpacity: Double = banner.tone == .warning ? 0.14 : 0.15
        let borderOpacity: Double = banner.tone == .warning ? 0.35 : 0.38

        return HStack(alignment: .center, spacing: 8) {
            Image(systemName: banner.symbolName)
                .font(.subheadline)
                .foregroundStyle(tint)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(banner.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button(banner.actionTitle) {
                if let url = banner.settingsURL {
                    NSWorkspace.shared.open(url)
                }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(tint.opacity(fillOpacity), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(tint.opacity(borderOpacity), lineWidth: 1)
        )
    }

    private var scrollableDeviceList: some View {
        let collapsedCategories = MenuLayoutPolicy.resolvedCollapsedCategories(
            for: bt.groupedDevices,
            userOverrides: categoryCollapseOverrides
        )

        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 10) {
                if bt.groupedDevices.isEmpty {
                    Text(BluetoothAccessBannerPresentation.emptyDeviceListMessage(
                        accessState: bt.bluetoothAccessState,
                        hasHiddenPaired: !bt.hiddenPaired.isEmpty
                    ))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(bt.groupedDevices) { group in
                            categoryGroupSection(
                                group,
                                isCollapsed: collapsedCategories.contains(group.category)
                            )
                        }
                    }
                }

                if !bt.hiddenPaired.isEmpty {
                    hiddenDevicesSection
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: DeviceListContentHeightKey.self,
                        value: proxy.size.height
                    )
                }
            )
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: MenuLayoutPolicy.clampedDeviceListHeight(for: deviceListContentHeight))
        .frame(maxHeight: MenuLayoutPolicy.maxDeviceListHeight)
        .opacity(bt.bluetoothAccessState == .poweredOff ? 0.55 : 1.0)
        .onPreferenceChange(DeviceListContentHeightKey.self) { height in
            let measured = ceil(height)
            if deviceListContentHeight != measured {
                deviceListContentHeight = measured
            }
        }
    }

    @ViewBuilder
    private var hiddenDevicesSection: some View {
        HStack {
            Button {
                showHidden.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: showHidden ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                    Text("Hidden (\(bt.hiddenPaired.count))")
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            Spacer()
            if showHidden && bt.hiddenPaired.count > 1 {
                Button("Show all") {
                    bt.unhideAllDevices()
                    showHidden = false
                }
                .font(.caption)
                .buttonStyle(.link)
            }
        }
        .padding(.top, 2)

        if showHidden {
            ForEach(bt.hiddenPaired) { d in hiddenRow(d) }
        }
    }

    private func categoryGroupSection(_ group: DeviceCategoryGroup, isCollapsed collapsed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                categoryCollapseOverrides = MenuLayoutPolicy.toggling(
                    group.category,
                    for: bt.groupedDevices,
                    userOverrides: categoryCollapseOverrides
                )
                CategoryCollapseStore.save(categoryCollapseOverrides)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .frame(width: 10)
                    Image(systemName: group.category.symbolName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                    Text(group.category.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if group.connectedCount > 0 {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 6, height: 6)
                            Text("\(group.connectedCount)/\(group.devices.count)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("\(group.devices.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !collapsed {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(group.devices) { d in deviceRow(d) }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private func deviceRow(_ d: ManagedDevice) -> some View {
        let busy = bt.busy.contains(d.address)
        let probing = bt.wakeProbing.contains(d.address)
        let accessUnavailable = bt.bluetoothAccessState != .ready
        return HStack {
            statusDot(isPaired: d.isPaired, isConnected: d.isConnected)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Image(systemName: d.symbolName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                    Text(d.name)
                        .lineLimit(1)
                        .help(d.name)
                    if d.isSwitchable {
                        hotkeyTargetControl(for: d)
                    }
                }
                if let subtitle = rowSubtitle(d, probing: probing) {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if busy {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.small)
                    Button {
                        bt.cancelOperation(d.address)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .background(Color.secondary.opacity(0.14), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Cancel operation")
                    .accessibilityLabel("Cancel operation for \(d.name)")
                }
            } else if probing {
                ProgressView().controlSize(.small)
            }
            if d.isSwitchable {
                Button("Grab") { bt.grab(d.address) }
                    .disabled(accessUnavailable || busy || d.isConnected)
                Button("Release") { bt.release(d.address) }
                    .disabled(accessUnavailable || busy || !d.isPaired)
            } else if d.isConnected {
                Button("Disconnect") { bt.disconnect(d.address) }
                    .disabled(accessUnavailable || busy)
            } else {
                Button("Connect") { bt.connect(d.address) }
                    .disabled(accessUnavailable || busy)
            }
            autoConnectButton(for: d)
            Button {
                d.isSwitchable ? bt.forget(d.address) : bt.remember(address: d.address, name: d.name)
            } label: {
                Image(systemName: d.isSwitchable ? "star.fill" : "star")
                    .foregroundStyle(d.isSwitchable ? Color.accentColor : Color.secondary.opacity(0.7))
            }
            .buttonStyle(.borderless)
            .help(d.isSwitchable
                  ? (d.isPaired ? "Disable Grab/Release switching" : "Forget unpaired device")
                  : "Enable Grab/Release switching")
            .accessibilityLabel(d.isSwitchable
                                ? (d.isPaired ? "Disable switching for \(d.name)" : "Forget unpaired device \(d.name)")
                                : "Enable switching for \(d.name)")
            if !d.isSwitchable {
                Button {
                    bt.hideDevice(d.address)
                } label: {
                    Image(systemName: "eye.slash")
                        .foregroundStyle(.secondary.opacity(0.6))
                }
                .buttonStyle(.borderless)
                .help("Hide device")
                .accessibilityLabel("Hide \(d.name)")
            }
        }
    }

    @ViewBuilder
    private func hotkeyTargetControl(for d: ManagedDevice) -> some View {
        if d.isPrimarySwitchable {
            Image(systemName: "command")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 0.75)
                )
                .fixedSize()
                .layoutPriority(1)
                .help("Primary hotkey target (⌃⌥⌘G grab · ⌃⌥⌘R release)")
                .accessibilityLabel("Primary hotkey target")
        } else if bt.remembered.count > 1 {
            Button {
                bt.setPrimaryRemembered(d.address)
            } label: {
                Image(systemName: "command")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(Color.secondary.opacity(0.3), lineWidth: 0.75)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .layoutPriority(1)
            .help("Set as hotkey target (⌃⌥⌘G / ⌃⌥⌘R)")
            .accessibilityLabel("Set \(d.name) as hotkey target")
        }
    }

    private func hiddenRow(_ d: DeviceInfo) -> some View {
        HStack {
            statusDot(isPaired: true, isConnected: d.isConnected)
                .opacity(0.75)
            Image(systemName: d.symbolName)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .frame(width: 14)
            Text(d.name)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(d.name)
            Spacer()
            Button {
                bt.unhideDevice(d.address)
                if bt.hiddenPaired.isEmpty { showHidden = false }
            } label: {
                Image(systemName: "eye")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Show device")
            .accessibilityLabel("Show \(d.name)")
        }
        .padding(.leading, 12)
    }

    private func autoConnectButton(for device: ManagedDevice) -> some View {
        let enabled = bt.isAutoConnectEnabled(for: device.address)
        let presentation = AutoConnectButtonPresentation(
            isPaired: device.isPaired,
            isEnabled: enabled,
            autoConnectOnWake: bt.autoConnectOnWake
        )
        return Button {
            bt.toggleAutoConnect(for: device.address)
        } label: {
            Image(systemName: presentation.symbolName)
                .foregroundStyle(foregroundStyle(for: presentation.tone))
        }
        .buttonStyle(.borderless)
        .help(presentation.helpText)
        .accessibilityLabel(enabled
                            ? "Disable auto-connect on wake for \(device.name)"
                            : "Enable auto-connect on wake for \(device.name)")
    }

    private func foregroundStyle(for tone: AutoConnectButtonPresentation.Tone) -> Color {
        switch tone {
        case .accent:
            return Color.accentColor
        case .secondary:
            return Color.secondary
        case .muted:
            return Color.secondary.opacity(0.6)
        }
    }

    private func statusDot(isPaired: Bool, isConnected: Bool) -> some View {
        let statusText = isConnected ? "Connected" : isPaired ? "Paired, not connected" : "Not paired on this Mac"
        return Circle()
            .fill(isConnected ? Color.green : isPaired ? Color.orange : Color.gray.opacity(0.4))
            .frame(width: 8, height: 8)
            .help(statusText)
            .accessibilityLabel(statusText)
    }

    private func rowSubtitle(_ d: ManagedDevice, probing: Bool) -> String? {
        if probing { return "Checking on wake…" }
        if !d.isPaired { return "Not paired here" }
        return nil
    }
}

private struct DeviceListContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Pure presentation model for the top Bluetooth access alert strip.
struct BluetoothAccessBannerPresentation: Equatable {
    enum Tone: Equatable {
        case warning
        case error
    }

    static let bluetoothSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.BluetoothSettings"
    )
    static let privacyBluetoothSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
    )

    let tone: Tone
    let symbolName: String
    let title: String
    let subtitle: String
    let actionTitle: String
    let settingsURL: URL?

    init?(state: BluetoothAccessState) {
        switch state {
        case .ready:
            return nil
        case .poweredOff:
            self.tone = .warning
            self.symbolName = "exclamationmark.triangle.fill"
            self.title = "Bluetooth is turned off"
            self.subtitle = "Turn on Bluetooth to connect or switch devices."
            self.actionTitle = "Settings…"
            self.settingsURL = Self.bluetoothSettingsURL
        case .permissionDenied:
            self.tone = .error
            self.symbolName = "lock.fill"
            self.title = "Bluetooth access denied"
            self.subtitle = "Allow BlueFlip in Privacy & Security → Bluetooth."
            self.actionTitle = "Open Settings"
            self.settingsURL = Self.privacyBluetoothSettingsURL
        }
    }

    static func emptyDeviceListMessage(
        accessState: BluetoothAccessState,
        hasHiddenPaired: Bool
    ) -> String {
        if accessState == .permissionDenied {
            return "Paired devices cannot be listed without Bluetooth permission."
        }
        return hasHiddenPaired ? "All paired devices are hidden" : "No paired devices"
    }
}

/// Pure presentation model for the per-device wake auto-connect bolt button.
struct AutoConnectButtonPresentation: Equatable {
    enum Tone: Equatable {
        case accent
        case secondary
        case muted
    }

    let symbolName: String
    let tone: Tone
    let helpText: String

    init(isPaired: Bool, isEnabled: Bool, autoConnectOnWake: Bool) {
        self.symbolName = isEnabled ? "bolt.fill" : "bolt"
        if isEnabled && autoConnectOnWake && isPaired {
            self.tone = .accent
        } else if isEnabled {
            self.tone = .secondary
        } else {
            self.tone = .muted
        }

        if !isPaired {
            self.helpText = isEnabled
                ? "Will auto-connect on wake once paired on this Mac (click to disable)"
                : "Auto-connect on wake once paired"
        } else if isEnabled && autoConnectOnWake {
            self.helpText = "Auto-connects when Mac wakes (click to disable)"
        } else if isEnabled {
            self.helpText = "Selected for wake auto-connect (turn on 'Auto-connect on wake' below)"
        } else {
            self.helpText = "Auto-connect when Mac opens"
        }
    }
}

/// Pure state model for the "Launch at login" toggle and its inline status/error messaging.
struct LoginItemState: Equatable {
    var isEnabled: Bool
    var needsApproval: Bool
    var errorMessage: String?
    private var failedTarget: Bool?

    init(status: SMAppService.Status) {
        self.isEnabled = (status == .enabled)
        self.needsApproval = (status == .requiresApproval)
        self.errorMessage = nil
        self.failedTarget = nil
    }

    mutating func refresh(status: SMAppService.Status) {
        isEnabled = (status == .enabled)
        needsApproval = (status == .requiresApproval)
        if let failedTarget, failedTarget == isEnabled {
            errorMessage = nil
            self.failedTarget = nil
        } else if status == .requiresApproval {
            errorMessage = nil
            failedTarget = nil
        }
    }

    mutating func applyUpdate(
        targetEnabled: Bool,
        resultingStatus: SMAppService.Status,
        error: Error?
    ) {
        isEnabled = (resultingStatus == .enabled)
        needsApproval = (resultingStatus == .requiresApproval)

        if let error {
            if targetEnabled && resultingStatus == .requiresApproval {
                errorMessage = nil
                failedTarget = nil
            } else {
                errorMessage = "Couldn't update Login Item: \(error.localizedDescription)"
                failedTarget = targetEnabled
            }
        } else {
            errorMessage = nil
            failedTarget = nil
        }
    }
}
