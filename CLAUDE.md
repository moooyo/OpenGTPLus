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
│   └── PROTOCOL.md                             # Authoritative BLE wire specification
├── reference/
│   └── GTPlusProtocol.swift                    # Original verified codec reference
├── project.yml                                 # XcodeGen manifest (iOS 27.0+, SwiftUI, Swift 6)
├── OpenGTPlus.xcodeproj/                       # Generated Xcode 27 project
├── Packages/
│   └── GTPlusCore/                             # Pure Swift Package (macOS-testable via `swift test`)
│       ├── Package.swift
│       ├── Sources/GTPlusCore/
│       │   ├── GTPlusProtocol.swift            # Framing, BCD, CRC, 0xA0/0xAA/0xE1/0xBC/0xBE, validated parser
│       │   ├── DongleHandshakeEngine.swift     # Hardware-independent BLE handshake & lock state machine
│       │   ├── CoordinateTransform.swift       # Mainland China polygon + sub-cm iterative GCJ-02 <-> WGS-84
│       │   └── CoordinateParser.swift          # Anchored linear-time lat/lon parser (decimal, DM, DMS)
│       └── Tests/GTPlusCoreTests/
│           ├── GTPlusProtocolTests.swift       # Hardware byte vectors, CRC/LEN checks, cross-border polygon tests
│           ├── DongleHandshakeEngineTests.swift # Out-of-order 0xD5/0xA1 replay, timeout & error tests
│           └── CoordinateParserTests.swift     # Decimal/DMS/prefix-hemisphere & rejection tests
├── Resources/
│   ├── Assets.xcassets/                        # AccentColor + Light & Dark Liquid Glass AppIcon (1024x1024)
│   ├── Localizable.xcstrings                   # Complete en + zh-Hans UI String Catalog
│   └── InfoPlist.xcstrings                     # Localized Bluetooth & CoreLocation permission prompts
├── Sources/
│   ├── App/
│   │   ├── OpenGTPlusApp.swift                 # SwiftUI App entry
│   │   ├── AppCoordinator.swift                # @Observable @MainActor coordinator + local ClipboardHelper
│   │   └── RootTabView.swift                   # Native iOS 27 TabView + detached Search orb + Altitude sheet
│   ├── BLE/
│   │   ├── DongleBLEManager.swift              # Synchronous main-queue CBCentralManager + trusted pinning
│   │   └── BLEPacketLogEntry.swift             # Bounded TX/RX hex log & DiscoveredDongle models
│   ├── Location/
│   │   └── LiveLocationMonitor.swift           # Throttled CLLocationManager + isProducedByAccessory check
│   ├── Search/
│   │   └── PlaceSearchService.swift            # Native Apple Maps MKLocalSearchCompleter + MKLocalSearch
│   ├── Storage/
│   │   └── FavoritesStore.swift                # iCloud-excluded JSON store, corrupt backup & dismissible presets
│   └── Features/
│       ├── Map/
│       │   ├── MapWorkspaceView.swift          # Full-bleed Map, unified mapScope 4-circle controls, auto-hide lock bubble
│       │   ├── CenterReticleView.swift         # Minimalist center circle reticle
│       │   └── DongleStatusPill.swift          # GlassEffectContainer morphing status capsule
│       ├── Controls/
│       │   └── CoordinateInputSheet.swift      # Plain-list coordinate entry, PasteButton & datum selector
│       ├── Favorites/
│       │   ├── FavoritesTabView.swift          # inlineLarge Favorites tab + Edit / # toolbar
│       │   └── FavoritesListView.swift         # Plain-list swipe-delete, onMove, opaque contextMenu preview & edit sheet
│       ├── Search/
│       │   └── PlaceSearchTabView.swift        # Detached Search tab (Apple Maps + favorites + coords)
│       ├── Settings/
│       │   └── SettingsTabView.swift           # Datum override, map style, continuous altitude slider & Diagnostics link
│       └── Diagnostics/
│           └── DiagnosticsView.swift           # Plain-list BLE status, pinned dongles, handshake, CoreLocation & hex log
└── Tests/
    └── OpenGTPlusTests/
        ├── AppCoordinatorTests.swift           # Cross-border datum, initial GPS center & sensor altitude sync tests
        └── FavoritesStoreTests.swift           # Persistence, reorder, corrupt backup, iCloud exclusion & preset delete tests
```

### Liquid Glass UI & Native iOS 27 Architecture

OpenGTPlus adopts Apple's official iOS 27 Liquid Glass **`TabView` + detached `Tab(role: .search)` (`.tabViewSearchActivation(.searchTabSelection)`)** architecture with zero stacked bottom bars:

- **Tab 1 — Map (`MapWorkspaceView`):** Full-bleed native SwiftUI `Map` (`.flat` elevation for smooth 120Hz transitions; 3D available on demand via `MapPitchToggle`) with top `DongleStatusPill` (zoom-transitioning into `DiagnosticsView`) + Map Style/Rescan toolbar, a single `.mapScope`-aligned right-hand Liquid Glass 4-circle column (`MapUserLocationButton`, `MapPitchToggle` 3D, `☆` Favorite, `⛰` Altitude), and a minimalist center circle reticle with a spatial Liquid Glass `🔒 Lock` bubble that hides while panning and automatically stays hidden over the currently locked spot (zoom-adaptive hit radius).
- **Tab 2 — Favorites (`FavoritesTabView`):** `.toolbarTitleDisplayMode(.inlineLarge)` + crisp `.listStyle(.plain)` list with color-coded circular badges, active-lock pill, left full-swipe delete & edit on all items, native Edit-mode `.onMove` reordering, and opaque rounded `.contextMenu` preview cards.
- **Tab 3 — Settings (`SettingsTabView`):** `.toolbarTitleDisplayMode(.inlineLarge)` + `.listStyle(.plain)` with automatic coordinate datum override (`Automatic` / `Force GCJ-02` / `Force WGS-84`), map style, isolated continuous altitude slider (live sensor default + direct numeric input + presets), and Hardware Diagnostics link.
- **Tab 4 — Detached Search Orb (`PlaceSearchTabView`, `role: .search`):** Official detached circular Liquid Glass `( 🔍 )` orb powered by Apple Maps `MKLocalSearchCompleter` / `MKLocalSearch` + saved spots + coordinate parsing.
- **Visual Consistency & Minimal Copy:** All 6 list/sheet screens (`Favorites`, `Settings`, `Search`, `Diagnostics`, `CoordinateInput`, `Edit Favorite`) share the same crisp `.listStyle(.plain)` system canvas (pure white in Light Mode, OLED black in Dark Mode) with non-sticky section headers; Liquid Glass is reserved strictly for floating map chrome and the native Tab Bar.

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
- **Liquid Glass discipline & iOS 27 performance gotchas:** Never place `.glassEffect()` or `.buttonStyle(.glass)` inside scrolling `List` rows or on top of other glass sheets (use `.buttonStyle(.bordered)` inside lists/sheets); reserve Liquid Glass strictly for floating chrome over the map and native bars. On iOS 26/27, never pass `step:` to a wide-range `Slider` (e.g., `-50...3000` with `step: 1` renders 3,051 tick layers and causes severe lag) — use a continuous `Slider` and round in the binding setter. Keep `CoreLocation` updates throttled (`distanceFilter = 5.0` + change thresholds) so background GPS jitter never triggers 1 Hz `@Observable` redraws.
- **Locale-safe formatting:** Never use `String(format: "%09.6f", locale: ...)` for degree-minute formatting — `NSString` localized formatting drops zero-padding on floats (`"122 0.546120"` instead of `"12200.546120"`). Keep integer-scaled formatting as implemented in `GTPlusProtocol.swift`.
- **Hardware testing:** Plugging the dongle directly into a Mac USB-C port does not power it (no CC handshake). Keep the dongle plugged into an iPhone when testing BLE from either macOS or iOS.
- **Language convention:** Keep all code, comments, commit messages, and repository documentation in English.
