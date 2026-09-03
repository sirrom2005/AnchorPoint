# AnchorPoint SRS Feature Test Report

**Source:** `AnchorPoint_System_Requirements_Specification.docx`  
**App:** Flutter `anchorpoint` 1.0.0+1 (`com.rohanmorris.anchorpoint`)  
**Dates:** 2026-08-27 (simulator) · 2026-08-27 evening (iPhone + iPad) · **2026-09-02** (re-audit)

**Environments**
- iOS Simulator — iPhone 15 Plus, iOS 17.5
- **NovaiPhone** — iPhone 16 Pro, iOS 27.0 (last over-the-air: 2026-08-27)
- **Rohan’s iPad** — iPad Air 11-inch (M3), iOS 26.6.1 (last over-the-air: 2026-08-27)

**How this was tested (2026-09-02)**
- Code review of every screen and service against SRS §2–§5
- `flutter test test/srs_feature_test.dart` — **23/23 passed** (crypto, packets, store-and-forward, screen presence)
- Simulator walkthrough started `MeshEngine`; native Bluetooth/location dialogs blocked full UI automation
- Over-the-air SOS/chat was **not retested** this session; F65–F66 keep the 27 Aug two-device result

A live filterable table is in the [SRS feature test](/Users/rohanmorris/.cursor/projects/Users-rohanmorris-Projects-AnchorPoint/canvases/srs-feature-test.canvas.tsx) canvas.

---

## Two-device BLE session (iPhone + iPad) — 27 Aug 2026

Both apps were launched with Flutter tooling (required for debug builds). Widget trees were dumped from each Dart VM.

| Check | iPhone 16 Pro | iPad Air M3 |
| --- | --- | --- |
| BLE status | **BLE: ACTIVE** | **BLE: ACTIVE** |
| Radar | **CONNECTED: 1 NODE NEARBY** | **CONNECTED: 1 NODE NEARBY** |
| Battery | **80%** | **45%** (later 50%) |
| Broadcast drawer | No recent broadcasts | No recent broadcasts |

Logs on both sides showed advertising, scan hits, and GATT centrals subscribing. The GATT **client** path often failed: `no mesh GATT` (Apple system services `180a` / Continuity), `device is disconnected`, `ignoring non-object payload`. The iPad drawer never showed an SOS or resource from the iPhone.

**Verdict:** neighbor discovery works on real hardware. Store-and-forward / SOS / chat **over the air was not observed**. iOS dual-role (advertiser + scanner) is flaky.

---

## Summary (2026-09-02)

Unimplemented SRS items are scored **Fail** (required by the spec, not present).

| Result | Count |
| --- | ---: |
| Pass | 24 |
| Fail | 42 |
| **Total SRS items reviewed** | **66** |
| Pass rate | **36%** |

---

## Unimplemented / failing features

These SRS requirements are missing, stubbed, or only stored locally with no behavior:

### Mesh radios (§2.1, §4)
1. Wi-Fi Direct high-bandwidth transport (settings row is disabled: “Not implemented yet”)
2. Android Wi-Fi Aware (NAN)
3. Dynamic BLE ↔ Wi-Fi Direct switching
4. True distance-vector routing (app uses BLE gossip/flood with a fixed TTL of 3)
5. Adaptive TTL / broadcast-storm controls beyond a fixed hop budget and a 12-packet sync cap
6. Encrypted local packet cache (store-and-forward is plaintext JSON, not SQLCipher)

### SOS (§2.2, Screen 2)
7. Blood type in emergency metadata
8. Geohash / micro-location (UI shows lat/lon only, when GPS works)
9. SOS countdown timer
10. Structured SOS fields on the wire (headcount, oxygen, infant formula, coordinates are saved locally then dropped; mesh payload is `"CATEGORY: notes"`)
11. Consensus-based rumor / authenticity scoring
12. Cryptographic peer verification of SOS alerts

### Resource & skill web (§2.3, Screen 3)
13. Zero-knowledge resource directory (no hidden address until accept)
14. Navigation tabs: Available Resources / Community Requests / My Shared Items
15. Distance radius filters (100 m / 500 m / 2 km)
16. Trust-score / “Verified Neighbor” badges
17. Anonymous “Request Connection”
18. Proximity match engine using spatial geohashes
19. Mutual aid ledger (balances, borrowing, volunteer turns)
20. First-class skill registry (profile role is local-only)
21. Volunteer “READY TO HELP / OFFLINE” switch does not start/stop advertising

### Maps (§2.4, Screen 4)
22. Vector tiles via Mapbox SDK or OpenMapTiles
23. Encrypted SQLite / Spatialite spatial database (tiles use ObjectBox cache + OSM raster PNGs)
24. Hazard overlay (fallen trees, floods, closed bridges, blackouts)
25. Layer toggles (power, road blockages, water stations, SOS beacons)
26. Report Hazard 2-tap pin dropper
27. Hazard pin callouts (time, peer verification score, photo)
28. Radio-ranging compass / bearing when GPS fails (radar angle is a hash of BLE id, not direction finding)

### Crypto & identity (§2.5, Screen 5)
29. Signal Protocol (Double Ratchet, X3DH, libsignal) — chats use X25519 + AES-256-GCM instead
30. libsodium
31. SQLCipher
32. Ephemeral Bluetooth MAC and Node ID rotation every 15 minutes (mesh id is stable for the install)
33. Web-of-Trust key-signing ceremonies
34. Safety-number QR verification modal
35. Chat delivery state “Relayed via N hops”
36. Zero plaintext identifiers over the air (advertisement `AP-{deviceId}`, unencrypted SOS/resource payloads, display names on packets)

### Platform / NFR (§4–§5)
37. Background isolate does **not** run the mesh radio (keeps the process alive only)
38. TX power slider does not change BLE transmit power (persisted, never applied)
39. WorkManager / iOS BackgroundTasks for key rotation and BLE housekeeping
40. Battery drain target (≤ 2.5%/hour) — not implemented as a guardrail; not measurable on Simulator
41. SOS 5-hop propagation in < 1.5 s — not implemented as a measured constraint (TTL is 3)
42. Header “dynamic battery usage bar” and Wi-Fi standby chip (consumptionRate is computed, never shown)

---

## Tested features (pass / fail)

| ID | Feature | SRS | Method | Status | Notes |
| --- | --- | --- | --- | --- | --- |
| F01 | BLE scan, advertise, GATT mesh service | §2.1 §4 | Code + unit | **Pass** | MeshEngine hosts mesh UUID, duty-cycled scan, identity characteristic |
| F02 | Wi-Fi Direct / hotspot | §2.1 §4 | Integration | **Fail** | Row labelled UNAVAILABLE |
| F03 | Android Wi-Fi Aware (NAN) | §4 | Code | **Fail** | Absent |
| F04 | Dynamic BLE ↔ Wi-Fi switching | §2.1 | Code | **Fail** | BLE only |
| F05 | Distance-vector multi-hop routing | §2.1 | Code + unit | **Fail** | Gossip/flood, TTL 3 |
| F06 | Adaptive TTL / storm control | §2.1 | Code | **Fail** | Fixed TTL + 12-packet cap |
| F07 | Offline store-and-forward (24 h) | §2.1 | Unit | **Pass** | `MeshBroadcast.fromStored` restores SOS/RESOURCE |
| F08 | Encrypted local packet cache | §2.1 §4 | Code | **Fail** | Plaintext JSON |
| F09 | Slide-to-confirm SOS dispatch | Screen 2 | Widget | **Pass** | T10 |
| F10 | Triage categories (4) | §2.2 | Widget | **Pass** | Medical, Rescue, Utility, Shelter |
| F11 | Headcount +/- and care toggles | Screen 2 | Widget | **Pass** | Oxygen + infant formula; headcount row overflowed at ~390 pt |
| F12 | Blood type | §2.2 | Widget | **Fail** | Not in UI or payload |
| F13 | GPS / coordinate reader on SOS | Screen 2 §4 | Code | **Pass** | Real fix or explicit unavailable |
| F14 | Geohash / micro-location | §2.2 | Code | **Fail** | Lat/lon only |
| F15 | SOS countdown timer | Screen 2 | Widget | **Fail** | Not present |
| F16 | Structured SOS fields on the wire | §2.2 | Source contract | **Fail** | Payload is `CATEGORY: notes` |
| F17 | Resolve own SOS | §2.2 | Code | **Pass** | MARK SOS AS RESOLVED persists |
| F18 | Inbound SOS overlay + siren | §2.2 | Code | **Pass** | Simulate button + AlertService |
| F19 | Consensus rumor scoring | §2.2 | Code | **Fail** | Absent |
| F20 | Cryptographic SOS verification | §2.2 | Code | **Fail** | SOS is plaintext for relay |
| F21 | Post resource offer | §2.3 | Widget | **Pass** | T09 |
| F22 | Volunteer dashboard + SOS inbox | Screen 3 | Widget | **Pass** | T07 |
| F23 | Volunteer switch controls advertising | Screen 3 | Code | **Fail** | Prefs only |
| F24 | Search mesh broadcasts | Screen 3 | Widget | **Pass** | T04 |
| F25–F32 | ZK directory, tabs, filters, trust, match, ledger, skills | §2.3 | Code | **Fail** | See unimplemented list |
| F33 | Offline map + cache-region | Screen 4 | Widget | **Pass** | T14 |
| F34 | Vector tiles Mapbox/OMT | §2.4 | Code | **Fail** | OSM raster; test harness saw HTTP 400 |
| F35–F40 | Spatialite, hazards, layers, pin, compass | Screen 4 | Code | **Fail** | See unimplemented list |
| F41 | P2P chat X25519 + AES-256-GCM | §2.5 | Unit | **Pass** | Round-trip + wrong-key fail |
| F42 | Signal Protocol Double Ratchet | §2.5 | Code | **Fail** | Static ECDH, keys reset on launch |
| F43 | Chat thread UI send/delivered/read | Screen 5 | Widget | **Pass** | |
| F44 | Relayed via N hops | Screen 5 | Widget | **Fail** | Direct CHAT uses TTL 0 |
| F45 | E2EE status badge | Screen 5 | Widget | **Pass** | |
| F46 | QR / Web-of-Trust | §2.5 | Code | **Fail** | Hex fingerprint only |
| F47 | 15-minute ID / MAC rotation | §2.5 §5 | Code | **Fail** | Stable install id |
| F48 | Zero plaintext identifiers | §5 | Code | **Fail** | `AP-{id}` advert |
| F49 | libsodium | §4 | Code | **Fail** | Dart `cryptography` package |
| F50 | Live mesh radar dashboard | Screen 1 | Widget | **Pass** | T01 |
| F51 | Mesh status pill | Screen 1 | Widget | **Pass** | |
| F52 | Battery level in header | Screen 1 | Widget | **Pass** | Simulator `--%` |
| F53 | Dynamic battery usage bar | Screen 1 | Code | **Fail** | Rate computed, not shown |
| F54 | BLE Active \| Wi-Fi Standby chip | Screen 1 | Widget | **Fail** | BLE chip only |
| F55 | Node details + open chat | Screen 1 | Widget | **Pass** | |
| F56 | Recent broadcast log | Screen 1 | Widget | **Pass** | T06 |
| F57 | Profile / mesh identity | §2.5 | Widget | **Pass** | T05 |
| F58 | Network settings | Screen 1 | Widget | **Pass** | T17 |
| F59 | TX power slider applied | Settings | Code | **Fail** | Persisted, unused |
| F60 | Emergency / low-power UI | Screen 1 | Code | **Pass** | |
| F61 | Background mesh radio | §4 | Code | **Fail** | Isolate does not scan |
| F62 | Battery ≤ 2.5%/hour | §5 | Code | **Fail** | No guardrail |
| F63 | SOS 5-hop < 1.5 s | §5 | Code | **Fail** | TTL 3, unmeasured |
| F64 | Offline compose + search | §5 | Widget | **Pass** | Map cache still needs network |
| F65 | P2P chat over the air | Screen 5 | iPhone+iPad 8/27 | **Fail** | GATT notify/read failed |
| F66 | SOS / resource relay over the air | §2.1 | iPhone+iPad 8/27 | **Fail** | Peer drawer stayed empty |

---

## Screen checklist (SRS §3)

| Screen | Verdict |
| --- | --- |
| 1. Live Mesh Radar & Node Graph | **Mostly built.** Radar, status, SOS/Help FABs, broadcast drawer, battery, branded header mark. Missing Wi-Fi radio state, real node graph, consumption bar. |
| 2. SOS Emergency Dispatch | **Mostly built.** Categories, headcount, dependency toggles, slide-to-confirm. Missing countdown, blood type, geohash, structured on-wire metadata. |
| 3. Resource & Skill Directory | **Thin substitute.** Offer-help + post-resource + text search. Missing ZK directory, tabs, radius filters, trust badges, matching, ledger. |
| 4. Offline Vector Map & Hazards | **Partial.** OSM raster map + region download. Missing vector tiles, hazards, layers, report pin, radio compass. |
| 5. Secure Peer Messaging | **Partial.** Thread UI, send/ack, X25519+AES-GCM. Missing Signal Protocol, hop relay icons, QR WoT verification. Over-the-air delivery not observed. |

---

## Branding (restored 2026-09-02)

Last week’s neon anchor logo is applied again in this tree:

- iOS `AppIcon` at every required size, including 1024 marketing
- Android `ic_launcher` / round / adaptive (`mipmap-anydpi-v26`)
- Native launch images (iOS `LaunchImage`, Android `launch_image`)
- Flutter boot splash (`assets/branding/logo.png` + ANCHOR POINT / MESH NETWORK)
- Radar header 32px mark

Reinstall the app (do not just hot reload) so the home-screen icon updates.

---

## Re-run

```bash
cd /Users/rohanmorris/Projects/AnchorPoint/anchorpoint
flutter test test/srs_feature_test.dart
# Two-device: flutter run on each physical device
flutter run -d <iphone-udid>
flutter run -d <ipad-udid>
```
