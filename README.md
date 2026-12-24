<div align="center">
  <img src="docs/logo.png" alt="BlueFlip app icon" width="120" height="120" />
  <h1>BlueFlip</h1>
  <p>
    <strong>Flip Bluetooth accessories between two Macs — and auto-connect your headset on wake — with zero LAN networking, zero Accessibility permissions, and built-in Sparkle 2 auto-updates.</strong>
  </p>
  <p>
    <a href="https://github.com/teruhisa/blueflip/actions/workflows/ci.yml"><img src="https://github.com/teruhisa/blueflip/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
    <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/Swift-5.10%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.10+" />
    <img src="https://img.shields.io/badge/updates-Sparkle%202-blueviolet" alt="Sparkle 2 Auto-Updates" />
    <img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT" />
  </p>
</div>

<p align="center">
  <img src="docs/screenshot.png" alt="BlueFlip macOS menu bar popover showing categorized Input and Audio devices, Grab/Release switching, and wake auto-connect" width="540" />
</p>

Built for **Work Mac + Personal Mac** desks where Apple Universal Control (different Apple IDs / MDM) and LAN switchers (corporate VPNs, client-isolation Wi-Fi, or firewall policies) don't work.

---

## Why BlueFlip?

- **Zero LAN network, zero daemon, minimal attack surface** — No TCP listeners, no Bonjour discovery, no Local Network permission, no pairing codes, no iCloud. Every Bluetooth action runs 100% locally via `IOBluetooth`, so it works offline, across different Apple IDs, and behind strict corporate VPNs or MDM firewalls.
- **Self-healing Release & Grab** — Starred devices stay remembered by Bluetooth MAC address even *after* being unpaired. When a bond goes stale because another Mac paired the accessory, **Grab** automatically unpairs the stale bond, runs an active `IOBluetoothDevicePair` retry loop (auto-accepting Secure Simple Pairing "Just Works"), and reconnects — no manual power-cycling.
- **No-mouse global hotkeys without Accessibility permission** — Press `⌃⌥⌘R` to release on Mac A and `⌃⌥⌘G` to grab on Mac B. Built on Carbon's `RegisterEventHotKey`, so you can grab a Magic Trackpad on a Mac whose *only* pointing device is that trackpad — without granting Accessibility or Input Monitoring access.
- **Dark-Wake-safe headset auto-connect** — Mark your Bluetooth headset with the bolt icon (`⚡︎`) to reconnect it automatically when your Mac wakes. BlueFlip checks **6 live session signals** (sleep, screen lock, `CGSSessionScreenIsLocked`, console session, and display power) so it **never hijacks your headphones** during Power Nap, closed-lid sleep, Fast User Switching, or at the lock screen.
- **Clean, auto-categorized menu** — Automatically groups paired and switchable devices into collapsible **Input**, **Audio**, **Computers & Phones**, and **Other** cards with connected counts, a dynamic vector menu bar status icon, and a **Hidden** drawer for noisy devices you don't want to unpair.
- **Tiny & auditable in 10 minutes** — ~1,700 lines of pure Swift across 13 focused files, compiling straight to a native `.app` bundle via `swift build` (no Xcode project required), with optional EdDSA-signed [Sparkle 2](https://sparkle-project.org/) auto-updates published automatically on every PR merged to `main`.

---

## Permissions & Privacy

BlueFlip is designed to ask for the bare minimum macOS permissions:

| Permission | Required? | Purpose |
|---|---|---|
| **Bluetooth** | Yes | List paired devices, connect/disconnect, unpair, and re-pair |
| **Notifications** | Optional | Status alerts after hotkey Grab/Release and wake auto-connect |
| **Local Network** | **No** | Macs never talk over the network |
| **Accessibility / Input Monitoring** | **No** | Global hotkeys use Carbon `RegisterEventHotKey` |

---

## How BlueFlip Compares

| Feature | **BlueFlip** | Peer LAN Switchers (`magic-switch` / `blue-switch`) | `akeyboardswitcher` | `Bluesnooze` | Apple Universal Control |
|---|---|---|---|---|---|
| Works across different Apple IDs & corporate VPNs | **Yes (100% local)** | LAN blocked *(BLE fallback in `magic-switch`)* | Yes | Yes | No |
| Zero network listeners / no Local Network prompt | **Yes** | No | Yes | Yes | No |
| Auto-repairs stale Apple Magic bonds | **Yes** | Yes | No | No | N/A |
| Dark-Wake-safe headset auto-connect | **Yes (6-signal guard)** | No | No | Kills whole BT radio on sleep | No |
| Auto-categorized menu + Hidden drawer | **Yes** | No | Input filter only | No | N/A |
| Single-click remote handoff from 1 Mac | No *(Release → Grab)* | **Yes** | No | N/A | **Yes** (cursor glide) |
| Pure SwiftPM (no Xcode project) | **Yes** *(Sparkle 2 only)* | Xcode / multi-module | Yes | Yes | Built-in |
| License | **MIT** | GPL-3.0 | OSS | MIT | Proprietary |

> **When to pick something else:** If both Macs share the same Apple ID, use Apple's built-in **Universal Control**. If both Macs share a trusted LAN and you specifically want 1-click remote handoff from a single Mac, check out [`MegaManSec/magic-switch`](https://github.com/MegaManSec/magic-switch). Pick **BlueFlip** if you want a tiny, zero-network, auditable utility that works reliably on locked-down work Macs *and* handles wake auto-connect for your headphones.

---

## Install

### Option 1: Build from source (recommended — no Xcode needed)

Requires macOS 14 (Sonoma) or newer and Xcode Command Line Tools (`xcode-select --install`). Install on each Mac:

```bash
git clone https://github.com/teruhisa/blueflip.git
cd blueflip
./scripts/make-app.sh
rm -rf /Applications/BlueFlip.app && ditto build/BlueFlip.app /Applications/BlueFlip.app
open /Applications/BlueFlip.app
```

Allow **Bluetooth** access when macOS prompts. Notifications are optional.

### Option 2: Prebuilt release (with Sparkle 2 auto-updates)

Download `BlueFlip-macOS-universal.zip` from [Releases](https://github.com/teruhisa/blueflip/releases), unzip it, and move `BlueFlip.app` into `/Applications/`.

> **Note on ad-hoc signing:** Prebuilt releases are ad-hoc signed rather than Apple-notarized. If macOS Gatekeeper blocks the first launch, run `xattr -cr /Applications/BlueFlip.app` or open **System Settings → Privacy & Security → Open Anyway**. Subsequent in-app Sparkle updates verify the EdDSA signature and replace the app without triggering browser quarantine (though macOS may ask to re-allow Bluetooth access unless signed with a persistent certificate).

### Enabling PR-Triggered Auto-Updates (Maintainer One-Time Setup)

Merging any PR to `main` that touches `Sources/`, `Resources/`, `Package.swift`, `Package.resolved`, or `scripts/make-app.sh` automatically runs [`.github/workflows/release.yml`](.github/workflows/release.yml), builds a universal `BlueFlip.app` with an incrementing build number, generates an EdDSA-signed `appcast.xml`, and publishes a GitHub Release that installed copies pick up via Sparkle 2.

To activate EdDSA signing once you push this repository to GitHub:

```bash
# 1. Generate an Ed25519 keypair in your login Keychain and write SUPublicEDKey into Resources/Info.plist
./scripts/setup-sparkle-keys.sh

# 2. Commit the public key in Resources/Info.plist and push to GitHub
git add Resources/Info.plist && git commit -m "Configure Sparkle EdDSA public key" && git push

# 3. Upload the private key to GitHub Actions secrets (SPARKLE_PRIVATE_KEY)
./scripts/setup-sparkle-keys.sh --upload-secret
```

---

## Usage

### 1. Setup

1. Pair your Magic Trackpad (or other accessory) with each Mac once so BlueFlip can learn its address.
2. Open the BlueFlip menu bar icon and click the star (`☆`) next to the device. Starred devices stay pinned in their category (**Input**, **Audio**, **Computers & Phones**, or **Other**) with **Grab** and **Release** buttons — even after being unpaired.
3. Click the eye-slash (`eye.slash`) icon on any paired device you don't care about to move it into the collapsible **Hidden** drawer (restore anytime).

### 2. Switching between Macs

| Mac | Action | What happens |
|---|---|---|
| Mac that currently has the device | **Release** (or `⌃⌥⌘R`) | Disconnects and unpairs the device so it's free to be claimed |
| Mac that should get the device | **Grab** (or `⌃⌥⌘G`) | Reconnects immediately if bonded, or automatically clears a stale bond and re-pairs |

The global hotkeys (`⌃⌥⌘G` / `⌃⌥⌘R`) act on your **first starred (`★`) device**, marked `⌨︎`. That lets you grab your Magic Trackpad on a Mac with no other mouse or trackpad attached.

### 3. Auto-connect headset on wake

1. Click the bolt icon (`⚡︎`) next to your paired Bluetooth headset (audio devices are grouped under **Audio** and probed first on wake).
2. Keep **Auto-connect on wake** checked at the bottom of the menu (uncheck anytime to pause without losing your selected devices).
3. Whenever your Mac becomes genuinely active (awake, display on, screen unlocked, on the active console session), BlueFlip waits briefly for Bluetooth to settle and silently probes your selected devices over a short retry window. If your headset is off or out of range, it stops quietly with zero error spam and never unpairs anything.

---

## Architecture

Every module has a single responsibility and uses Apple system frameworks (`SwiftUI`, `IOBluetooth`, `Carbon`, `CoreGraphics`, `ServiceManagement`, `UserNotifications`) plus [Sparkle 2](https://sparkle-project.org/) for signed auto-updates:

| File | Responsibility |
|---|---|
| `BlueFlipApp.swift` | Menu bar entry point (`MenuBarExtra`), Carbon hotkey registration, and updater bootstrap |
| `AppUpdater.swift` | Sparkle 2 updater wrapper, `Info.plist` EdDSA config validation, and foreground dialog activation |
| `BluetoothManager.swift` | Device state, Release/Grab state machine, and notification dispatch |
| `PairingSession.swift` | `async/await` wrappers around `IOBluetoothDevice` connections and `IOBluetoothDevicePair` |
| `WakeObserver.swift` | 6-signal macOS activity & session observer (blocks Dark Wake, lock screen, and background sessions) |
| `WakeAutoConnector.swift` | Non-destructive, silent post-wake connection retry loop with instant cancellation |
| `DeviceCategory.swift` | Pure Bluetooth Class-of-Device + name-heuristic classifier and unified category grouper |
| `HotKeys.swift` | Zero-Accessibility global hotkeys via Carbon `RegisterEventHotKey` |
| `MenuView.swift` | Native SwiftUI menu bar popover UI |
| `MenuBarIcon.swift` | Dynamic Light/Dark template vector menu bar icon reflecting active connection state |
| `RememberedDevices.swift` | MAC-normalized persistence for switchable devices across unpair cycles |
| `AutoConnectPreferences.swift` | Persistence for wake auto-connect toggle and selected devices |
| `HiddenDevicesStore.swift` | Persistence for hidden paired devices |

---

## Caveats & Troubleshooting

- **Private unpair selector:** Unpairing calls `-[IOBluetoothDevice remove]` (the same selector `blueutil --unpair` uses), guarded via `responds(to:)` so if a future macOS version removes it, BlueFlip reports it cleanly instead of crashing.
- **Stubborn pairing state:** If **Grab** times out repeatedly, toggle the accessory's power switch off and back on to force pairing mode, then **Grab** again.
- **Always run the bundled `.app`:** Running the raw `swift run` binary bypasses `Info.plist`, so macOS will not prompt for Bluetooth permission.

---

## License

[MIT](LICENSE) © 2026 Teruhisa Haruguchi
