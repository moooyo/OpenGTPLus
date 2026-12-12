# GTPlus / MapMX USB-C GPS Dongle BLE Protocol Specification

This document specifies the complete Bluetooth Low Energy (BLE) control protocol for the GTPlus USB-C iOS GPS dongle (hardware sample: `Accessory-EE0B`), derived from static analysis of the compatible companion app (`com.mai.mx` v1.0) and verified end-to-end against physical hardware.

## 1. Hardware Architecture & Constraints

The dongle uses a split dual-channel architecture:

1. **Wired USB-C Interface (to iPhone):** Draws power from the iPhone and injects system-wide GPS fixes into iOS over Apple's external accessory / iAP2 location path.
2. **BLE Control Plane (to Companion App):** Exposes a standard, unencrypted BLE GATT service (`FFF0`) for receiving target coordinates and altitude.

Verified platform properties:

- **No MFi `ExternalAccessory` entitlement required:** The companion app only needs `CoreBluetooth` (`NSBluetoothAlwaysUsageDescription`).
- **No Bluetooth pairing PIN or system pairing prompt:** Direct `CBCentralManager.connect(_:options:)` succeeds immediately.
- **No cloud authentication or encryption:** All handshakes and frames are purely local.
- **USB-C host behavior:** Direct connection to macOS USB-C ports does not trigger CC-pin handshake (`ConnectionActive = No`) and does not power the dongle. The dongle must be plugged into an iPhone (or standard 5V power) to advertise BLE.
- **Resetting system location:** The reference companion app (`com.mai.mx`) implements no dedicated "reset to real GPS" BLE opcode; unplugging the dongle from the iPhone restores native iOS location.

## 2. BLE Discovery & GATT Profile

| Item | Value | Notes |
| --- | --- | --- |
| Advertised Service UUID | `FFF0` | 16-bit UUID (`0000FFF0-0000-1000-8000-00805F9B34FB`) |
| Device Name Prefixes | `Accessory-`, `MapTx` | Observed hardware: `Accessory-EE0B` |
| Observed Manufacturer Data | `03 22 ab 25 5a 5b 01 ab` | Not validated by the companion app |
| Write Characteristic | `FFF2` | Property: `writeWithoutResponse` (`CBCharacteristicWriteType.withoutResponse`) |
| Notify Characteristic | `FFF1` | Property: `notify` |
| Observed Write MTU | `157` bytes (`withoutResponse`) | Single BLE write fits all protocol frames (max 41 bytes) |

## 3. Frame Format & Checksum

Every uplink (App → Dongle) and downlink (Dongle → App) message shares the same framing:

```text
+------+------+-----+-----+----------------+-----+
| 0xFF | 0x55 | LEN | CMD | PAYLOAD (N B)  | CRC |
+------+------+-----+-----+----------------+-----+
  [0]    [1]    [2]   [3]   [4 .. 4+N-1]    [4+N]
```

- **Header (`bytes[0..1]`):** Fixed `0xFF 0x55`.
- **Length (`bytes[2]`):** `LEN = 3 + N`, i.e. total packet length minus the 2-byte header (`LEN` + `CMD` + `PAYLOAD` + `CRC`).
- **Command (`bytes[3]`):** 1-byte opcode.
- **Checksum (`bytes[last]`):** Low 8 bits of the unsigned byte sum of all preceding bytes **including** `0xFF 0x55`:

```text
CRC = (sum(bytes[0 ..< totalLength - 1])) & 0xFF
```

Invalid checksums on any `FF 55 ...` frame trigger an immediate `0xCF` error frame with error code `0x04` (`FF 55 04 CF 04 2B`).

## 4. Connection & Handshake Flow

```mermaid
sequenceDiagram
    participant App as iOS App (CoreBluetooth)
    participant HW as Dongle (Accessory-EE0B)

    App->>HW: Connect & discover service FFF0 (FFF1, FFF2)
    App->>HW: Enable notify on FFF1
    App->>HW: Start 10s auth timeout timer
    App->>HW: TX FFF2: 0xA0 (UTC BCD time sync, 19B)
    opt Hardware pushes initial ready state on subscribe
        HW-->>App: RX FFF1: 0xD5 (FF 55 04 D5 02 2F)
    end
    opt Hardware sends auth challenge
        HW-->>App: RX FFF1: 0xA1 (19B challenge)
        App->>HW: TX FFF2: 0xAA (0x00 + 10 random bytes, 16B)
    end
    HW-->>App: RX FFF1: 0xD5 (Auth success / ready)
    App->>App: Cancel 10s auth timeout timer
    App->>HW: TX FFF2: 0xE1 (Open memory mode: FF 55 04 E1 01 3A)
    HW-->>App: RX FFF1: 0xE2 (FF 55 04 E2 01 3B)
    App->>HW: TX FFF2: 0xBC (WGS-84 location, 41B)
    HW-->>App: RX FFF1: 0xBD (bytes[5] == 0x00 -> success)
    opt Optional altitude update
        App->>HW: TX FFF2: 0xBE (ASCII "%.1f" meters)
        HW-->>App: RX FFF1: 0xBF (bytes[4] == 0x00 -> success)
    end
```

## 5. Complete Opcode Reference

### 5.1 App → Dongle (Write to `FFF2`, `withoutResponse`)

#### `0xA0` — UTC Time Sync / Auth Init (19 bytes)

Sent immediately after discovering `FFF1`/`FFF2` and enabling notifications.

```text
FF 55 11 A0 [HH] [MM] [SS] [CS] [DD] [MO] [YY] FF FF FF FF FF FF FF [CRC]
```

- `LEN = 0x11` (17).
- All 7 time bytes use **UTC** and **packed BCD** encoding: `bcd(x) = ((x / 10) << 4) | (x % 10)`:
  - `HH`: UTC hour (`00..23`)
  - `MM`: UTC minute (`00..59`)
  - `SS`: UTC second (`00..59`)
  - `CS`: Centiseconds (`(nanosecond / 10_000_000) % 100`, `00..99`)
  - `DD`: UTC day (`01..31`)
  - `MO`: UTC month (`01..12`)
  - `YY`: UTC year modulo 100 (`00..99`)
- Bytes `11..17`: Fixed 7 bytes of `0xFF` padding.
- Byte `18`: `CRC`.

#### `0xAA` — Auth Challenge Response (16 bytes)

Sent upon receiving `0xA1` from the dongle (also cancels the 10-second auth timeout timer).

```text
FF 55 0E AA 00 [R0 R1 R2 R3 R4 R5 R6 R7 R8 R9] [CRC]
```

- `LEN = 0x0E` (14).
- `bytes[4] = 0x00`.
- `bytes[5..14]`: 10 random bytes (`arc4random()` in reference app; no cryptographic derivation from `0xA1` is performed).
- `bytes[15]`: `CRC`.

#### `0xE1` — Enable Memory Mode (6 bytes)

Sent upon receiving `0xD5` from the dongle.

```text
FF 55 04 E1 01 3A
```

- Fixed constant frame (`0xFF + 0x55 + 0x04 + 0xE1 + 0x01 = 0x23A`, `CRC = 0x3A`).

#### `0xBC` — Set Target WGS-84 Location (41 bytes)

```text
FF 55 27 BC 00 01 [34-byte ASCII payload] [CRC]
```

- `LEN = 0x27` (39 = `1 + 1 + 2 + 34 + 1`).
- `bytes[4..5]`: Fixed sub-header `0x00 0x01`.
- `bytes[6..39]`: ASCII string formatted as:

```text
$WGS:<latDM>,<N|S>,<lonDM>,<E|W>*
```

Padded on the right with ASCII spaces (`0x20`) to **exactly 34 bytes** (truncated if longer; standard coordinates produce exactly 34 bytes).

- **Hemisphere rules:**
  - Latitude: `lat > 0` → `"N"`, otherwise `"S"`.
  - Longitude: `lon > 0` → `"E"`, otherwise `"W"`.
- **Degrees-Minutes (`DM`) formatting (POSIX locale `.` decimal separator):**
  - `deg = Int(abs(value))`
  - `min = (abs(value) - Double(deg)) * 60.0`
  - Latitude: `String(format: "%02d%09.6f", deg, min)` (11 chars, e.g. `3720.076360`)
  - Longitude: `String(format: "%03d%09.6f", deg, min)` (12 chars, e.g. `12200.546120`)
- **Example (Apple Park `37.334606° N, -122.009102° W`):**
  - Payload string (34 bytes): `$WGS:3720.076360,N,12200.546120,W*`
  - Wire frame (41 bytes):
    ```text
    ff 55 27 bc 00 01 24 57 47 53 3a 33 37 32 30 2e 30 37 36 33 36 30 2c 4e 2c 31 32 32 30 30 2e 35 34 36 31 32 30 2c 57 2a 5f
    ```

*(Probe note: Sending a short `0xBC` frame without the 36-byte location payload, e.g. `FF 55 03 BC 13`, causes the hardware to reply with a static 16-byte `0xAA` frame `FF 55 0E AA 01 06 07 08 09 0A 0B 0C 0D 0E 0F 76`.)*

#### `0xBE` — Set Altitude (Variable Length)

```text
FF 55 [3 + L] BE [L-byte ASCII string] [CRC]
```

- Payload is ASCII formatted with `"%.1f"` (POSIX locale, e.g. `"45.0"` or `"72.0"`).
- Example (`72.0` m, 9 bytes): `ff 55 07 be 37 32 2e 30 e0`.

---

### 5.2 Dongle → App (Notify on `FFF1`)

Frames shorter than 5 bytes are ignored. Dispatch is based on `bytes[3]`:

| Opcode | Min Length | Meaning | Payload Parsing |
| --- | --- | --- | --- |
| `0xA1` | 5 (obs. 19) | Auth challenge | Respond with `0xAA` and cancel auth timer |
| `0xD5` | 5 (obs. 6) | Auth success / ready | Observed `FF 55 04 D5 02 2F`; cancel auth timer and send `0xE1` |
| `0xE2` | 5 (obs. 6) | Memory mode ACK | Observed `FF 55 04 E2 01 3B` |
| `0xBD` | 7 | Set location ACK | `bytes[5] == 0x00` → success; otherwise → failure. Observed: `FF 55 05 BD 00 00 16` |
| `0xBF` | 6 | Set altitude ACK | `bytes[4] == 0x00` → success; `0x01` → failure *(note: `Accessory-EE0B` did not emit `0xBF` during testing)* |
| `0xCF` | 6 | Error response | `bytes[4]` error code (see table below) |

#### `0xCF` Error Codes (`bytes[4]`)

| Code | Original Reference Message | Meaning |
| --- | --- | --- |
| `0x01` | 手机不支持该配件 | Phone does not support this accessory |
| `0x02` | MFI读取失败 | MFi authentication chip read failure |
| `0x03` | IAP接口打开失败 | Failed to open iAP session |
| `0x04` | 数据验证失败 | Frame checksum / data verification failure |
| Other | 位置错误 | Location / unknown error |

## 6. Coordinate System Conversion (China MapKit)

The hardware strictly expects **WGS-84** coordinates (`$WGS:...`).

- In mainland China, Apple's `MKMapView` displays and returns **GCJ-02** coordinates when picking points on the map.
- Before sending a map-picked coordinate inside China to `0xBC`, convert **GCJ-02 → WGS-84**.
- When displaying a real WGS-84 coordinate on China `MKMapView`, convert **WGS-84 → GCJ-02** (or let `MKMapView` display user location directly, which iOS already offsets).
- Outside mainland China (e.g., Apple Park in Cupertino, Tokyo, Europe), pass WGS-84 coordinates unchanged.

See `reference/GTPlusProtocol.swift` for a complete, ready-to-use Swift implementation of both the wire codec and the GCJ-02 ↔ WGS-84 transform.

## 7. Verified Hardware Captures (`Accessory-EE0B`)

### Capture 1 — Beijing Tiananmen Square (`39.908722° N, 116.397499° E`, 45.0 m)

```text
[1.85s] Connected
[2.48s] <<< RX FFF1 (6B):  ff 55 04 d5 02 2f
[2.48s] TX [0xE1]   (6B):  ff 55 04 e1 01 3a
[2.52s] TX [0xA0]  (19B):  ff 55 11 a0 19 55 56 79 12 12 26 ff ff ff ff ff ff ff 85
[2.63s] <<< RX FFF1 (6B):  ff 55 04 e2 01 3b
[2.63s] <<< RX FFF1(19B):  ff 55 11 a1 4d 01 04 2d 30 30 1c c5 c5 c5 c5 c5 c5 c5 64
[2.63s] TX [0xAA]  (16B):  ff 55 0e aa 00 61 af 5f e7 48 1b 89 55 7b c9 e7
[2.90s] TX [0xBC]  (41B):  ff 55 27 bc 00 01 24 57 47 53 3a 33 39 35 34 2e 35 32 33 33 32 30 2c 4e 2c 31 31 36 32 33 2e 38 34 39 39 34 30 2c 45 2a 67
[3.02s] <<< RX FFF1 (7B):  ff 55 05 bd 00 00 16   // 0xBD success (0x00)
[3.53s] TX [0xBE]   (9B):  ff 55 07 be 34 35 2e 30 e0
```

### Capture 2 — Apple Park, Cupertino (`37.334606° N, -122.009102° W`, 72.0 m)

```text
[2.86s] Connected to Accessory-EE0B
[3.52s] <<< RX FFF1 (6B):  ff 55 04 d5 02 2f
[3.52s] TX [0xE1]   (6B):  ff 55 04 e1 01 3a
[3.52s] TX [0xA0]  (19B):  ff 55 11 a0 19 56 58 82 12 12 26 ff ff ff ff ff ff ff 91
[3.64s] <<< RX FFF1 (6B):  ff 55 04 e2 01 3b
[3.64s] <<< RX FFF1(19B):  ff 55 11 a1 4d 04 0e d8 30 30 1c c5 c5 c5 c5 c5 c5 c5 1c
[3.64s] TX [0xAA]  (16B):  ff 55 0e aa 00 3c e0 12 60 d9 41 f4 87 a2 79 4a
[3.88s] TX [0xBC]  (41B):  ff 55 27 bc 00 01 24 57 47 53 3a 33 37 32 30 2e 30 37 36 33 36 30 2c 4e 2c 31 32 32 30 30 2e 35 34 36 31 32 30 2c 57 2a 5f
[4.00s] <<< RX FFF1 (7B):  ff 55 05 bd 00 00 16   // 0xBD success (0x00)
[4.41s] TX [0xBE]   (9B):  ff 55 07 be 37 32 2e 30 e0
```

## 8. Hardware Debugging & Log Analysis Checklist

When troubleshooting physical dongle sessions using the TX/RX hex log from **Settings → Dongle & Diagnostics**:

1. **Verify healthy handshake & lock order:**
   - Confirm `FFF1` notifications become active, followed by `0xD5` ready (may arrive immediately on subscribe) → `TX 0xE1` (`ff 55 04 e1 01 3a`) → `RX 0xE2` (`ff 55 04 e2 01 3b`).
   - Confirm `TX 0xA0` (19B) → `RX 0xA1` (19B challenge) → `TX 0xAA` (16B response).
   - Confirm `TX 0xBC` (41B `$WGS:...*`) receives `RX 0xBD` with `bytes[5] == 0x00` (`ff 55 05 bd 00 00 16`). Absence of `RX 0xBF` after `TX 0xBE` is expected on `Accessory-EE0B`.
2. **Stuck on `Scanning for FFF0…`:**
   - Verify the dongle is plugged directly into an iPhone USB-C port (macOS USB-C ports do not power the dongle).
   - If switching dongles, tap **Forget** on the pinned dongle in Diagnostics; if RSSI is weaker than `-65 dBm`, select the dongle manually under **Discovered Dongles**.
3. **Auth timeout or `0xCF` error frame (`bytes[4]`):**
   - `0x01`: Phone does not support this accessory.
   - `0x02`: MFi chip read failed — unplug and re-seat the USB-C connector firmly.
   - `0x03`: iAP interface open failed — unlock the iPhone and re-plug the dongle.
   - `0x04`: Checksum verification failed — inspect frame `LEN` and low-8-bit CRC sum.
4. **`0xBD` reports `0x00` but system GPS does not move or shows a 300–600 m offset:**
   - Check `CoreLocation → isProducedByAccessory` in Diagnostics; if `false`, re-plug the USB-C dongle to re-establish the wired iAP2 location channel and verify `0xE1`/`0xE2` succeeded.
   - For a 300–600 m offset near Mainland China / SAR / neighboring borders, check **Settings → Coordinate Datum** (`Automatic` applies the Mainland China polygon excluding Hong Kong, Macau, Taiwan, Korea, Japan, and Southeast Asia; temporarily override with `Force GCJ-02` or `Force WGS-84` if needed).

