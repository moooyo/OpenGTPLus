# OpenGTPlus — Project Guide & Architecture

## Overview

OpenGTPlus is a standalone, fully offline native iOS (SwiftUI) companion app for GTPlus / MapMX USB-C GPS dongles (`Accessory-xxxx` / `MapTx`). It replaces delisted App Store companion apps with a clean, self-signed app that communicates strictly over local `CoreBluetooth` with zero network calls.

## Source of Truth

- Protocol specification (GATT UUIDs, `FF 55` framing, checksums, handshake sequence, opcodes, error codes, verified hardware captures): [`docs/PROTOCOL.md`](docs/PROTOCOL.md)
- Verified Swift wire codec & GCJ-02 <-> WGS-84 converter: [`reference/GTPlusProtocol.swift`](reference/GTPlusProtocol.swift)

Do not re-derive protocol constants or checksum rules from scratch; reuse `GTPlusProtocol` and `CoordinateTransform` directly and keep unit tests anchored to the live hardware vectors captured from `Accessory-EE0B`.

## Proposed Architecture

```text
OpenGTPlus/
├── docs/
│   └── PROTOCOL.md                 # Authoritative BLE wire specification
├── reference/
│   └── GTPlusProtocol.swift        # Verified codec (move into Sources/GTPlusCore when scaffolding)
├── project.yml                     # XcodeGen manifest (iOS 16.0+, SwiftUI)
├── Sources/
│   ├── GTPlusCore/                 # Pure Swift package / module (macOS-testable)
│   │   ├── GTPlusProtocol.swift    # Framing, BCD, CRC, 0xA0/0xAA/0xE1/0xBC/0xBE, parser
│   │   └── CoordinateTransform.swift # GCJ-02 <-> WGS-84 + China bounds check
│   ├── BLE/
│   │   └── DongleBLEManager.swift  # CBCentralManager + handshake state machine
│   ├── Location/
│   │   └── LiveLocationMonitor.swift # CLLocationManager + isProducedByAccessory verification
│   ├── Storage/
│   │   └── FavoritesStore.swift    # Local UserDefaults / JSON persistence for saved spots
│   └── App/
│       ├── OpenGTPlusApp.swift
│       ├── MapWorkspaceView.swift  # MKMapView / SwiftUI Map picker, lock & altitude controls
│       ├── FavoritesSheet.swift    # Saved locations & search
│       └── DiagnosticsView.swift   # Raw TX/RX hex log & CoreLocation source status
└── Tests/
    └── GTPlusCoreTests/
        └── GTPlusProtocolTests.swift # Byte-vector tests (Beijing, Apple Park, error codes, rounding)
```

## CoreBluetooth State Machine

1. **Scan:** `scanForPeripherals(withServices: [CBUUID(string: "FFF0")])`; filter names starting with `Accessory-` or `MapTx`.
2. **Connect & Discover:** Connect without pairing prompt; discover service `FFF0`, then characteristics `FFF1` (`notify`) and `FFF2` (`writeWithoutResponse`).
3. **Handshake (10s timeout):**
   - Enable notifications on `FFF1`.
   - Write `0xA0` (UTC BCD time sync + 7x `0xFF`).
   - On `0xA1` challenge, write `0xAA` (`0x00` + 10 random bytes) and cancel timeout timer.
   - On `0xD5` ready, cancel timeout timer and write `0xE1` (`FF 55 04 E1 01 3A`).
4. **Apply Location:**
   - Convert map-picked coordinate from GCJ-02 to WGS-84 when `CoordinateTransform.isInChina` is true.
   - Write `0xBC` (41-byte `$WGS:...*` frame); wait for `0xBD` (`bytes[5] == 0x00` indicates success).
   - Optionally write `0xBE` (ASCII `"%.1f"` meters altitude); do not block UI on `0xBF`, as `Accessory-EE0B` may not emit `0xBF`.
5. **Restore Real GPS:** There is no software reset opcode; prompt the user to unplug the dongle from the iPhone.

## Critical Constraints & Gotchas

- **Zero networking:** Never add analytics, cloud checks, or remote endpoints; the app must work 100% offline.
- **No MFi `ExternalAccessory` entitlement:** Only `NSBluetoothAlwaysUsageDescription` and `NSLocationWhenInUseUsageDescription` are needed in `Info.plist`.
- **Locale-safe formatting:** Never use `String(format: "%09.6f", locale: ...)` for degree-minute formatting — `NSString` localized formatting drops zero-padding on floats (`"122 0.546120"` instead of `"12200.546120"`). Keep integer-scaled formatting as implemented in `GTPlusProtocol.swift`.
- **Hardware testing:** Plugging the dongle directly into a Mac USB-C port does not power it (no CC handshake). Keep the dongle plugged into an iPhone when testing BLE from either macOS or iOS.
- **Language convention:** Keep all code, comments, commit messages, and repository documentation in English.
