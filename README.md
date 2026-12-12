# OpenGTPlus

An open, offline iOS companion app project for controlling GTPlus / MapMX USB-C GPS dongles (`Accessory-xxxx` / `MapTx`) over Bluetooth Low Energy (`CoreBluetooth`), without relying on delisted App Store companion apps or cloud servers.

## Repository Contents

- [`CLAUDE.md`](CLAUDE.md) — Project guide, proposed iOS SwiftUI architecture, CoreBluetooth state machine, and hardware constraints.
- [`docs/PROTOCOL.md`](docs/PROTOCOL.md) — Complete hardware-verified BLE GATT profile, `FF 55` binary framing, checksum formula, handshake sequence, opcode table, error codes, coordinate system rules, and live hardware capture transcripts.
- [`reference/GTPlusProtocol.swift`](reference/GTPlusProtocol.swift) — Standalone, zero-dependency Swift wire codec (`0xA0`, `0xAA`, `0xE1`, `0xBC`, `0xBE`), downlink frame parser (`0xA1`, `0xD5`, `0xE2`, `0xBD`, `0xBF`, `0xCF`), and GCJ-02 ↔ WGS-84 coordinate converter ready to embed in an iOS SwiftUI app.

## Planned Next Steps

1. Create an iOS 16+ SwiftUI app target (via XcodeGen or Xcode project) with `NSBluetoothAlwaysUsageDescription` and `NSLocationWhenInUseUsageDescription`.
2. Build a `CoreBluetooth` manager wrapping `GTPlusProtocol` (`FFF0` / `FFF1` / `FFF2`, auto-handshake, 10s auth timeout, reconnect).
3. Add a MapKit picker with automatic China GCJ-02 → WGS-84 conversion, altitude input, favorites list, and live `CoreLocation` verification (`CLLocationSourceInformation.isProducedByAccessory`).
