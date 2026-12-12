# OpenGTPlus

An open, standalone native **iOS 27.0+** (SwiftUI, Swift 6, Liquid Glass) companion app for controlling GTPlus / MapMX USB-C GPS dongles (`Accessory-xxxx` / `MapTx`) over local Bluetooth Low Energy (`CoreBluetooth`), without relying on delisted App Store companion apps or cloud servers.

## Repository Contents

- [`CLAUDE.md`](CLAUDE.md) — Architecture guide, Liquid Glass native control mapping, CoreBluetooth state machine, and hardware constraints.
- [`docs/PROTOCOL.md`](docs/PROTOCOL.md) — Complete hardware-verified BLE GATT profile (`FFF0`/`FFF1`/`FFF2`), `FF 55` binary framing, checksum formula, handshake sequence, opcode table, error codes, coordinate system rules, and live hardware capture transcripts (`Accessory-EE0B`).
- [`Packages/GTPlusCore`](Packages/GTPlusCore) — Pure Swift 6 package containing the wire codec, GCJ-02 ↔ WGS-84 converter, offline coordinate parser, and `DongleHandshakeEngine` state machine (`swift test` runnable on macOS).
- [`Sources`](Sources) & [`Resources`](Resources) — Native iOS 27 Liquid Glass SwiftUI app with full English and Simplified Chinese (`zh-Hans`) localization and Light/Dark Liquid Glass app icons.
- [`project.yml`](project.yml) & [`OpenGTPlus.xcodeproj`](OpenGTPlus.xcodeproj) — XcodeGen manifest and ready-to-open Xcode 27 project.

## Building & Testing

```bash
# Run pure Swift protocol & state-machine unit tests on macOS
swift test --package-path Packages/GTPlusCore

# Regenerate Xcode project after editing project.yml
xcodegen generate

# Run iOS app unit tests on Simulator (requires Xcode 27+)
xcodebuild -project OpenGTPlus.xcodeproj -scheme OpenGTPlus -sdk iphonesimulator test
```

To deploy to a physical iPhone, open `OpenGTPlus.xcodeproj` in Xcode, select your personal Development Team under **Signing & Capabilities** (Automatic Signing is enabled with no hardcoded Team ID), plug the GTPlus / MapMX dongle into your iPhone's USB-C port, and run.

## Privacy & Hardware Security Notes

- **Zero app-level networking:** OpenGTPlus makes no app-level network calls, embeds no analytics or cloud SDKs, excludes saved favorites from iCloud backup (`isExcludedFromBackup = true`, `.completeFileProtection`), and marks copied coordinates/logs as local-only expiring pasteboard items. When the iPhone is online, Apple's native `MapKit` framework loads map tiles from Apple Maps servers; for strict network isolation, enable Airplane Mode with Bluetooth on.
- **Unencrypted hardware BLE channel:** By GTPlus / MapMX dongle firmware design, the `FFF0` BLE service uses no Bluetooth pairing or link encryption. OpenGTPlus pins your trusted peripheral identifier and requires strong proximity RSSI for first-time auto-connect, and we recommend physically unplugging the USB-C dongle whenever you are not actively using it (which also immediately restores native iOS GPS).
