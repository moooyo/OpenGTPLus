# OpenGTPlus

An open, offline iOS companion app project for controlling GTPlus / MapMX USB-C GPS dongles (`Accessory-xxxx` / `MapTx`) over Bluetooth Low Energy (`CoreBluetooth`), without relying on delisted App Store companion apps or cloud servers.

## Repository Contents

- [`CLAUDE.md`](CLAUDE.md) — Project guide, proposed iOS SwiftUI architecture, CoreBluetooth state machine, and hardware constraints.
- [`docs/PROTOCOL.md`](docs/PROTOCOL.md) — Complete hardware-verified BLE GATT profile, `FF 55` binary framing, checksum formula, handshake sequence, opcode table, error codes, coordinate system rules, and live hardware capture transcripts.
- [`reference/GTPlusProtocol.swift`](reference/GTPlusProtocol.swift) — Standalone, zero-dependency Swift wire codec (`0xA0`, `0xAA`, `0xE1`, `0xBC`, `0xBE`), downlink frame parser (`0xA1`, `0xD5`, `0xE2`, `0xBD`, `0xBF`, `0xCF`), and GCJ-02 ↔ WGS-84 coordinate converter ready to embed in an iOS SwiftUI app.

## Planned Next Steps

1. Scaffold `Packages/GTPlusCore` (`Sendable` wire codec, GCJ-02 ↔ WGS-84 converter, and offline coordinate parser) with `swift test` byte-vector coverage anchored to `Accessory-EE0B`.
2. Create an **iOS 27.0+** (Swift 6) SwiftUI app target via XcodeGen with `NSBluetoothAlwaysUsageDescription` and `NSLocationWhenInUseUsageDescription`.
3. Build `@Observable` `CoreBluetooth` and `CoreLocation` managers (`FFF0`/`FFF1`/`FFF2`, out-of-order `0xD5`/`0xA1` handshake resilience, 10s auth timeout, reconnect, `isProducedByAccessory` verification).
4. Implement the native **Liquid Glass** SwiftUI interface: full-bleed `Map` with `.mapControls`, top `GlassEffectContainer` morphing status pill, persistent 3-detent bottom control sheet, offline `.searchable` + `.reorderable()` favorites, and zoom-transitioned diagnostics.
