# OpenGTPlus — Project Guide & Architecture

## Overview

OpenGTPlus is a standalone native **iOS 27.0+** (SwiftUI, Swift 6, Liquid Glass) companion app for GTPlus / MapMX USB-C GPS dongles (`Accessory-xxxx` / `MapTx`). It replaces delisted App Store companion apps with a clean, self-signed app that communicates directly with the dongle over local `CoreBluetooth` while using Apple's native `MapKit` and `MKLocalSearch` for map browsing and place search.

## Source of Truth

- Protocol specification (GATT UUIDs, `FF 55` framing, checksums, handshake sequence, opcodes, error codes, verified hardware captures): [`docs/PROTOCOL.md`](docs/PROTOCOL.md)
- Verified Swift wire codec & GCJ-02 <-> WGS-84 converter: [`reference/GTPlusProtocol.swift`](reference/GTPlusProtocol.swift)

Do not re-derive protocol constants or checksum rules from scratch; reuse `GTPlusProtocol` and `CoordinateTransform` directly and keep unit tests anchored to the live hardware vectors captured from `Accessory-EE0B`.

## Architecture

### Directory Layout

```text
OpenGTPlus/
├── docs/
│   └── PROTOCOL.md                         # Authoritative BLE wire specification
├── reference/
│   └── GTPlusProtocol.swift                # Verified codec (migrated into Packages/GTPlusCore)
├── project.yml                             # XcodeGen manifest (iOS 27.0+, SwiftUI, Swift 6)
├── Packages/
│   └── GTPlusCore/                         # Pure Swift Package (macOS-testable via `swift test`)
│       ├── Package.swift
│       ├── Sources/GTPlusCore/
│       │   ├── GTPlusProtocol.swift        # Framing, BCD, CRC, 0xA0/0xAA/0xE1/0xBC/0xBE, Sendable parser
│       │   ├── CoordinateTransform.swift   # GCJ-02 <-> WGS-84 + China bounds check
│       │   └── CoordinateParser.swift      # Offline lat/lon text parser (decimal & DMS)
│       └── Tests/GTPlusCoreTests/
│           ├── GTPlusProtocolTests.swift   # Hardware byte-vector tests (Beijing, Apple Park, errors, rounding)
│           └── CoordinateParserTests.swift # Decimal/DMS parsing and boundary tests
└── Sources/
    ├── App/
    │   ├── OpenGTPlusApp.swift             # SwiftUI App entry + @Observable dependency injection
    │   └── AppCoordinator.swift            # @Observable @MainActor coordinator (BLE, Location, target)
    ├── BLE/
    │   ├── DongleBLEManager.swift          # @Observable @MainActor CBCentralManager state machine
    │   └── BLEPacketLogEntry.swift         # Bounded ring buffer for raw TX/RX hex frames
    ├── Location/
    │   └── LiveLocationMonitor.swift       # @Observable @MainActor CLLocationManager + accessory check
    ├── Search/
    │   └── PlaceSearchService.swift        # Native Apple Maps MKLocalSearch with offline-only toggle
    ├── Storage/
    │   └── FavoritesStore.swift            # Local JSON persistence (iCloud-excluded) + built-in presets
    └── Features/
        ├── Map/
        │   ├── MapWorkspaceView.swift      # Full-bleed native SwiftUI Map + mapControls + zoom modals
        │   ├── CenterReticleView.swift     # Lightweight center crosshair over map canvas
        │   └── DongleStatusPill.swift      # GlassEffectContainer morphing status capsule
        ├── Controls/
        │   ├── FloatingMapDock.swift       # Pure floating Liquid Glass target island, morphing altitude & search bar
        │   └── CoordinateInputSheet.swift  # Offline coordinate entry & GCJ-02/WGS-84 datum toggle
        ├── Search/
        │   └── PlaceSearchSheet.swift      # Zoom-transitioned Apple Maps place search + offline coord/favorite fallback
        ├── Favorites/
        │   ├── FavoritesSheet.swift        # Zoom-transitioned saved spots & presets sheet
        │   └── FavoritesListView.swift     # Offline .searchable + iOS 27 .reorderable() saved spots
        └── Diagnostics/
            └── DiagnosticsSheet.swift      # Zoom-transitioned BLE handshake, pinned dongles, CoreLocation & hex log
```

### Liquid Glass UI & Native iOS 27 Architecture

OpenGTPlus adopts Apple's official iOS 27 Liquid Glass **`TabView` + detached `Tab(role: .search)` (`.tabViewSearchActivation(.searchTabSelection)`)** architecture with zero stacked bottom bars:

- **Tab 1 — Map (`MapWorkspaceView`):** Full-bleed native SwiftUI `Map` with top `DongleStatusPill` (zoom-transitioning into `DiagnosticsView`) + Map Style/Rescan toolbar, a unified right-hand Liquid Glass control column (native `MapUserLocationButton`, native `MapPitchToggle` 3D, `☆` Favorite circle, `⛰` Altitude circle opening a compact altitude sheet with numeric input & live sensor sync), and a minimalist center circle reticle with an auto-hiding spatial Liquid Glass `🔒 Lock` / `✓ Locked` bubble floating directly above it (fades out while panning, reappears on stop; leaves the entire bottom map completely unobstructed).
- **Tab 2 — Favorites (`FavoritesTabView`):** Polished saved spots & presets list with color-coded circular badges, active-lock indicator, swipe & context-menu edit/copy/lock/delete, iOS 27 `.reorderable()` drag sorting, and manual coordinate entry.
- **Tab 3 — Settings (`SettingsTabView`):** Automatic coordinate datum override (`Automatic` / `Force GCJ-02` / `Force WGS-84`), map style, full altitude (`0xBE`) configuration, and Hardware Diagnostics entry.
- **Tab 4 — Detached Search Orb (`PlaceSearchTabView`, `role: .search`):** Official detached circular Liquid Glass `( 🔍 )` button powered by Apple Maps `MKLocalSearchCompleter` / `MKLocalSearch` + saved spots + coordinate parsing.
- **No Fake Software Reset & Minimal Copy:** Concise native UI with automatic Mainland China polygon datum conversion (excluding HK/Macau/Taiwan/Korea/Japan/SE Asia) and sub-cm iterative GCJ-02 → WGS-84 inversion.

## CoreBluetooth State Machine

1. **Scan:** `scanForPeripherals(withServices: [CBUUID(string: "FFF0")])`; filter names starting with `Accessory-` or `MapTx`.
2. **Connect & Discover:** Connect without pairing prompt; discover service `FFF0`, then characteristics `FFF1` (`notify`) and `FFF2` (`writeWithoutResponse`).
3. **Handshake (10s timeout, resilient to out-of-order hardware pushes):**
   - Enable notifications on `FFF1` and start the 10s auth timeout timer.
   - Write `0xA0` (UTC BCD time sync + 7x `0xFF`).
   - Handle unsolicited early `0xD5` pushed immediately upon `FFF1` subscription (observed on `Accessory-EE0B` before `0xA0`/`0xA1`): send `0xE1` (`FF 55 04 E1 01 3A`) idempotently without prematurely terminating challenge handling.
   - On `0xA1` challenge, write `0xAA` (`0x00` + 10 random bytes) and cancel the timeout timer.
   - On `0xD5` ready, cancel the timeout timer and ensure `0xE1` has been sent (`0xE2` confirms memory mode).
4. **Apply Location:**
   - Convert map-picked coordinate from GCJ-02 to WGS-84 when `CoordinateTransform.isInChina` is true.
   - Write `0xBC` (41-byte `$WGS:...*` frame); wait for `0xBD` (`bytes[5] == 0x00` indicates success).
   - Optionally write `0xBE` (ASCII `"%.1f"` meters altitude); do not block UI on `0xBF`, as `Accessory-EE0B` may not emit `0xBF`.
5. **Restore Real GPS:** There is no software reset opcode; prompt the user to unplug the dongle from the iPhone and observe disconnect + `CoreLocation` recovery automatically.

## Critical Constraints & Gotchas

- **Deployment target & concurrency:** Target **iOS 27.0+** and **Swift 6** directly (no legacy iOS compatibility shims). Use `@Observable` + `@MainActor` for app/BLE/location/storage managers and keep all `GTPlusCore` types `Sendable`.
- **No third-party servers or analytics:** Never add analytics, cloud accounts, or custom remote endpoints; use Apple's native `MapKit` / `MKLocalSearch` for map tiles and place search, while keeping BLE dongle control strictly local.
- **No MFi `ExternalAccessory` entitlement:** Only `NSBluetoothAlwaysUsageDescription` and `NSLocationWhenInUseUsageDescription` are needed in `Info.plist`.
- **Liquid Glass discipline:** Never stack `.glassEffect()` views on top of other glass surfaces or overuse `.glassProminent`; rely on system controls and `GlassEffectContainer` so accessibility settings (Reduce Transparency, Increase Contrast, Reduce Motion) adapt automatically.
- **Locale-safe formatting:** Never use `String(format: "%09.6f", locale: ...)` for degree-minute formatting — `NSString` localized formatting drops zero-padding on floats (`"122 0.546120"` instead of `"12200.546120"`). Keep integer-scaled formatting as implemented in `GTPlusProtocol.swift`.
- **Hardware testing:** Plugging the dongle directly into a Mac USB-C port does not power it (no CC handshake). Keep the dongle plugged into an iPhone when testing BLE from either macOS or iOS.
- **Language convention:** Keep all code, comments, commit messages, and repository documentation in English.
