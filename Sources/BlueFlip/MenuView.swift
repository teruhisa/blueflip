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
            scrollableDeviceList

            Divider()

            if !bt.status.isEmpty {
                Text(bt.status).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(bt.remembered.isEmpty
                     ? "Star (☆) a device to enable Grab/Release & hotkeys"
                     : "⌃⌥⌘G grab · ⌃⌥⌘R release (first ★ device)")
                    .font(.caption2).foregroundStyle(.tertiary)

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

    private var scrollableDeviceList: some View {
        let collapsedCategories = MenuLayoutPolicy.resolvedCollapsedCategories(
            for: bt.groupedDevices,
            userOverrides: categoryCollapseOverrides
        )

        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 10) {
                if bt.groupedDevices.isEmpty {
                    Text(bt.hiddenPaired.isEmpty ? "No paired devices" : "All paired devices are hidden")
                        .font(.caption).foregroundStyle(.secondary)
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
        return HStack {
            statusDot(isPaired: d.isPaired, isConnected: d.isConnected)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Image(systemName: d.symbolName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                    Text(d.name + (d.isPrimarySwitchable ? "  ⌨︎" : ""))
                        .lineLimit(1)
                        .help(d.name)
                }
                if let subtitle = rowSubtitle(d, probing: probing) {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if busy || probing { ProgressView().controlSize(.small) }
            if d.isSwitchable {
                Button("Grab") { bt.grab(d.address) }
                    .disabled(busy || d.isConnected)
                Button("Release") { bt.release(d.address) }
                    .disabled(busy || !d.isPaired)
            } else if d.isConnected {
                Button("Disconnect") { bt.disconnect(d.address) }.disabled(busy)
            } else {
                Button("Connect") { bt.connect(d.address) }.disabled(busy)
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
