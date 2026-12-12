# OpenGTPlus — Project Guide & Architecture

## Overview

OpenGTPlus is a standalone, fully offline native **iOS 27.0+** (SwiftUI, Swift 6) companion app for GTPlus / MapMX USB-C GPS dongles (`Accessory-xxxx` / `MapTx`). It replaces delisted App Store companion apps with a clean, self-signed Liquid Glass app that communicates strictly over local `CoreBluetooth` with zero network calls.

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

OpenGTPlus follows Apple's iOS 26/27 Liquid Glass Human Interface Guidelines: **content-first full-bleed canvas, Liquid Glass strictly for floating chrome/navigation, zero glass-on-glass stacking, and native SwiftUI controls over custom wrappers.**

Instead of a bottom `TabView` competing with map controls, the app uses a single-workspace map layout modeled after Apple Maps:

```mermaid
flowchart LR
    Canvas["Full-Bleed Native SwiftUI Map<br/>MapReader · Center Reticle · Pins · Live Fix"]

    subgraph TopChrome["Top Floating Liquid Glass Chrome"]
        StatusPill["DongleStatusPill<br/>GlassEffectContainer + glassEffectID morphing"]
        Toolbar["NavigationStack .toolbar<br/>Map Style Menu · Reconnect<br/>.topBarPinnedTrailing + ToolbarSpacer"]
        MapControls["Native .mapControls<br/>Compass · UserLocation · Pitch · Scale"]
    end

    subgraph BottomDock["Floating Liquid Glass Dock (GlassEffectContainer — No Opaque Sheet)"]
        AltPanel["Morphing Altitude Panel (tapped from ⛰ 45m pill)<br/>Slider · 0/45/72/200/500m Presets · 0xBE Send"]
        TargetIsland["Floating Target Island<br/>Live WGS-84 · Datum Override Menu · ⛰ Altitude Pill · ☆ · Lock CTA (.glassProminent)"]
        SearchBar["Bottom Search Capsule + ★ Favorites Circle<br/>Zoom-transition sources"]
    end

    subgraph ZoomSheets["Zoom-Transitioned Native Sheets (.sheet item: + .navigationTransition .zoom)"]
        Diagnostics["DiagnosticsSheet<br/>Pinned Dongles · Handshake Steps · isProducedByAccessory · Hex Log"]
        SearchSheet["PlaceSearchSheet<br/>Apple Maps MKLocalSearch + Offline Favorites / Coord Parse + Offline Toggle"]
        FavSheet["FavoritesSheet<br/>Saved Spots (.reorderable) · Hardware Presets · Coordinate Entry"]
    end

    Canvas --> TopChrome
    Canvas --> BottomDock
    StatusPill -->|matchedTransitionSource| Diagnostics
    SearchBar -->|matchedTransitionSource| SearchSheet
    SearchBar -->|matchedTransitionSource| FavSheet
```

#### Native Control Mapping (iOS 27.0+)

- **Map Canvas:** Full-bleed native SwiftUI `Map` extending behind both the top bar and the bottom floating dock, with `.onMapCameraChange(frequency: .continuous)` and `.mapControls` (`MapUserLocationButton`, `MapCompass`, `MapPitchToggle`, `MapScaleView`).
- **Morphing Status Capsule:** `GlassEffectContainer` wrapping `.glassEffect(.regular.interactive(), in: .capsule)` with `.glassEffectID` transitions across scanning, handshake, connected (`Accessory-EE0B`), and accessory-verified (`isProducedByAccessory == true`) states.
- **Top Toolbar:** `NavigationStack` with `.toolbar` using `.topBarPinnedTrailing` (iOS 27) and `ToolbarSpacer(.fixed)` for map style switching (standard / imagery / hybrid) and reconnect triggers.
- **Floating Liquid Glass Bottom Dock:** Anchored via `.safeAreaInset(edge: .bottom)` inside a single `GlassEffectContainer` (no persistent opaque `.sheet` drawer). Includes an always-visible `⛰ 45m` altitude pill that morphs an inline floating altitude slider/preset panel directly over the map, a compact target island (with Auto / Force GCJ-02 / Force WGS-84 datum menu and the sole `.buttonStyle(.glassProminent)` Lock Location CTA), and a bottom Liquid Glass search capsule + circular Favorites button.
- **Place Search & Offline Fallback:** Native Apple Maps `MKLocalSearchCompleter` / `MKLocalSearch` (no third-party servers) with an explicit `Offline-Only Search` toggle; saved favorites, built-in hardware presets, and decimal/DMS coordinate parsing always work 100% offline.
- **No Fake Software Reset:** Because hardware has no reset opcode, no reset button appears in the main workspace; diagnostics clearly informs users to unplug the USB-C dongle.
- **Zoom Transitions & Empty/Error States:** Top status pill, bottom search capsule, and favorites circle act as `.matchedTransitionSource` opening their sheets via a single `.sheet(item:)` with `.navigationTransition(.zoom(sourceID:in:))`.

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
- **No third-party servers or analytics:** Never add analytics, cloud checks, or custom remote endpoints. Apple's native `MapKit` / `MKLocalSearch` is used for map tiles and place autocomplete when online, with an explicit offline-only toggle so favorites, presets, coordinate parsing, and BLE locking work 100% offline.
- **No MFi `ExternalAccessory` entitlement:** Only `NSBluetoothAlwaysUsageDescription` and `NSLocationWhenInUseUsageDescription` are needed in `Info.plist`.
- **Liquid Glass discipline:** Never stack `.glassEffect()` views on top of other glass surfaces or overuse `.glassProminent`; rely on system controls and `GlassEffectContainer` so accessibility settings (Reduce Transparency, Increase Contrast, Reduce Motion) adapt automatically.
- **Locale-safe formatting:** Never use `String(format: "%09.6f", locale: ...)` for degree-minute formatting — `NSString` localized formatting drops zero-padding on floats (`"122 0.546120"` instead of `"12200.546120"`). Keep integer-scaled formatting as implemented in `GTPlusProtocol.swift`.
- **Hardware testing:** Plugging the dongle directly into a Mac USB-C port does not power it (no CC handshake). Keep the dongle plugged into an iPhone when testing BLE from either macOS or iOS.
- **Language convention:** Keep all code, comments, commit messages, and repository documentation in English.
