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
    ├── Storage/
    │   └── FavoritesStore.swift            # Offline JSON persistence + built-in test presets
    └── Features/
        ├── Map/
        │   ├── MapWorkspaceView.swift      # Full-bleed native SwiftUI Map + MapReader + mapControls
        │   ├── CenterReticleView.swift     # Lightweight center crosshair over map canvas
        │   └── DongleStatusPill.swift      # GlassEffectContainer morphing status capsule
        ├── Controls/
        │   ├── LocationControlSheet.swift  # Persistent 3-detent Liquid Glass control sheet
        │   ├── AltitudeControlView.swift   # Altitude slider, presets, and 0xBE trigger
        │   └── CoordinateInputSheet.swift  # Offline coordinate entry & GCJ-02/WGS-84 datum toggle
        ├── Favorites/
        │   └── FavoritesListView.swift     # Offline .searchable + iOS 27 .reorderable() saved spots
        └── Diagnostics/
            └── DiagnosticsSheet.swift      # Zoom-transitioned BLE handshake, CoreLocation & hex log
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

    subgraph BottomSheet["Persistent Liquid Glass Control Sheet (3 Detents)"]
        Compact["Compact (~132pt)<br/>Target Coords · Altitude · Primary Lock CTA (.glassProminent)"]
        Medium["Medium (~45%)<br/>Quick Jump Chips · Altitude Slider & Presets · Target Datum & Wire Preview"]
        Large["Large (100%)<br/>Full-Height Offline .searchable (Favorites / Presets / Coord Parse) + .reorderable()"]
    end

    subgraph ZoomSheets["Zoom-Transitioned Native Sheets (.navigationTransition .zoom)"]
        Diagnostics["DiagnosticsSheet<br/>Handshake Steps · isProducedByAccessory · TX/RX Hex Log"]
        Restore["Restore Real GPS Guide<br/>Prompt to Unplug USB-C Dongle + Auto-Reset on Disconnect"]
    end

    Canvas --> TopChrome
    Canvas --> BottomSheet
    StatusPill -->|matchedTransitionSource| Diagnostics
    Compact -->|Restore action when locked| Restore
```

#### Native Control Mapping (iOS 27.0+)

- **Map Canvas:** Native SwiftUI `Map` (never a `UIViewRepresentable` `MKMapView` wrapper) with `MapReader`, `.onMapCameraChange`, and `.mapControls` (`MapUserLocationButton`, `MapCompass`, `MapPitchToggle`, `MapScaleView`) so system map controls adopt Liquid Glass and safe-area margins automatically.
- **Morphing Status Capsule:** `GlassEffectContainer` wrapping `.glassEffect(.regular.interactive(), in: .capsule)` with `.glassEffectID` transitions across scanning, handshake, connected (`Accessory-EE0B`), and accessory-verified (`isProducedByAccessory == true`) states.
- **Top Toolbar:** `NavigationStack` with `.toolbar` using `.topBarPinnedTrailing` (iOS 27) and `ToolbarSpacer(.fixed)` for map style switching (standard / imagery / hybrid) and reconnect triggers.
- **Persistent Control Sheet:** `.sheet` with `.interactiveDismissDisabled()`, `.presentationDetents([.height(132), .medium, .large])`, and `.presentationBackgroundInteraction(.enabled(upThrough: .medium))`, letting iOS render a floating Liquid Glass sheet while keeping the map draggable at compact and medium heights.
- **Visual Hierarchy & Geometry:** Reserve `.buttonStyle(.glassProminent)` with semantic `.tint` solely for the primary **Lock Location** CTA; use `.buttonStyle(.glass)` for secondary controls. Align nested container geometry with `ConcentricRectangle` and preserve default `.scrollEdgeEffectStyle(.soft, for: .top)` on scrolling lists.
- **Offline Favorites & Search:** Native `.searchable` inside the sheet filters saved spots, built-in hardware verification presets (Tiananmen Square, Apple Park), and parses pasted decimal/DMS coordinates locally — never calling `MKLocalSearch`. Saved spots use iOS 27 `.reorderable()` and native `.swipeActions`.
- **Zoom Transitions & Empty/Error States:** `DongleStatusPill` acts as `.matchedTransitionSource` opening `DiagnosticsSheet` via `.navigationTransition(.zoom(sourceID:in:))`. Bluetooth off, permission denied, auth timeout, and empty lists use native `ContentUnavailableView` and `confirmationDialog`/`alert`.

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
- **Zero networking (including search):** Never add analytics, cloud checks, remote endpoints, or `MKLocalSearch`. Search must operate strictly offline over local favorites, built-in presets, and coordinate text parsing.
- **No MFi `ExternalAccessory` entitlement:** Only `NSBluetoothAlwaysUsageDescription` and `NSLocationWhenInUseUsageDescription` are needed in `Info.plist`.
- **Liquid Glass discipline:** Never stack `.glassEffect()` views on top of other glass surfaces or overuse `.glassProminent`; rely on system controls and `GlassEffectContainer` so accessibility settings (Reduce Transparency, Increase Contrast, Reduce Motion) adapt automatically.
- **Locale-safe formatting:** Never use `String(format: "%09.6f", locale: ...)` for degree-minute formatting — `NSString` localized formatting drops zero-padding on floats (`"122 0.546120"` instead of `"12200.546120"`). Keep integer-scaled formatting as implemented in `GTPlusProtocol.swift`.
- **Hardware testing:** Plugging the dongle directly into a Mac USB-C port does not power it (no CC handshake). Keep the dongle plugged into an iPhone when testing BLE from either macOS or iOS.
- **Language convention:** Keep all code, comments, commit messages, and repository documentation in English.
