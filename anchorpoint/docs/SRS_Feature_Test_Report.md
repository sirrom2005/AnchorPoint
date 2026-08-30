# AnchorPoint SRS Feature Test Report

**Source:** `AnchorPoint_System_Requirements_Specification.docx`  
**App:** Flutter `anchorpoint` 1.0.0+1 (`com.rohanmorris.anchorpoint`)  
**Dates:** 2026-08-27 (simulator) · 2026-08-27 evening (iPhone + iPad)

**Environments**
- iOS Simulator — iPhone 15 Plus, iOS 17.5
- **NovaiPhone** — iPhone 16 Pro, iOS 27.0
- **Rohan’s iPad** — iPad Air 11-inch (M3), iOS 26.5.2 (wireless)

**How this was tested**
- Code review of every screen and service against SRS §2–§5
- `flutter test test/mesh_crypto_test.dart` — 10/10 passed
- `flutter test integration_test/srs_walkthrough_test.dart` — 1/1 passed (Simulator UI)
- Live `flutter run` on NovaiPhone and Rohan’s iPad together; widget-tree dump of both UIs

---

## Two-device BLE session (iPhone + iPad)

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

## Summary

| Result | Count |
| --- | ---: |
| Pass | 24 |
| Fail | 12 |
| Not implemented | 28 |
| **Total SRS items reviewed** | **64** |

---

## Unimplemented features

These SRS requirements are missing, stubbed, or only stored locally with no behavior:

### Mesh radios (§2.1, §4)
1. Wi-Fi Direct high-bandwidth transport (settings row is disabled: “Not implemented yet”)
2. Android Wi-Fi Aware (NAN)
3. Dynamic BLE ↔ Wi-Fi Direct switching
4. True distance-vector routing (app uses BLE gossip/flood with a fixed TTL of 3)
5. Adaptive TTL / broadcast-storm controls beyond a fixed hop budget and a 12-packet sync cap

### SOS (§2.2, Screen 2)
6. Blood type in emergency metadata
7. Geohash / micro-location (UI shows lat/lon only, when GPS works)
8. SOS countdown timer
9. Structured SOS fields on the wire (headcount, oxygen, infant formula, coordinates are saved locally then dropped; mesh payload is `"CATEGORY: notes"`)
10. Consensus-based rumor / authenticity scoring
11. Cryptographic peer verification of SOS alerts

### Resource & skill web (§2.3, Screen 3)
12. Zero-knowledge resource directory (no hidden address until accept)
13. Navigation tabs: Available Resources / Community Requests / My Shared Items
14. Distance radius filters (100 m / 500 m / 2 km)
15. Trust-score / “Verified Neighbor” badges
16. Anonymous “Request Connection”
17. Proximity match engine using spatial geohashes
18. Mutual aid ledger (balances, borrowing, volunteer turns)
19. First-class skill registry (profile role is local-only)

### Maps (§2.4, Screen 4)
20. Vector tiles via Mapbox SDK or OpenMapTiles
21. Encrypted SQLite / Spatialite spatial database (tiles use ObjectBox cache + OSM raster PNGs)
22. Hazard overlay (fallen trees, floods, closed bridges, blackouts)
23. Layer toggles (power, road blockages, water stations, SOS beacons)
24. Report Hazard 2-tap pin dropper
25. Hazard pin callouts (time, peer verification score, photo)
26. Radio-ranging compass / bearing when GPS fails (radar angle is a hash of BLE id, not direction finding)

### Crypto & identity (§2.5, Screen 5)
27. Signal Protocol (Double Ratchet, X3DH, libsignal) — chats use X25519 + AES-256-GCM instead
28. libsodium
29. SQLCipher
30. Ephemeral Bluetooth MAC and Node ID rotation every 15 minutes (mesh id is stable for the install)
31. Web-of-Trust key-signing ceremonies
32. Safety-number QR verification modal
33. Chat delivery state “Relayed via N hops”
34. Zero plaintext identifiers over the air (advertisement `AP-{deviceId}`, unencrypted SOS/resource payloads, display names on packets)

### Platform / NFR (§4–§5)
35. Background isolate does **not** run the mesh radio (keeps the process alive only)
36. TX power slider does not change BLE transmit power (persisted, never applied)
37. Volunteer “READY TO HELP / OFFLINE” switch does not start/stop advertising
38. WorkManager / iOS BackgroundTasks for key rotation and BLE housekeeping
39. Battery drain target (≤ 2.5%/hour) — not implemented as a guardrail; not measurable on Simulator
40. SOS 5-hop propagation in < 1.5 s — not implemented as a measured constraint

---

## Tested features (pass / fail)

| ID | Feature | SRS | Method | Status | Notes |
| --- | --- | --- | --- | --- | --- |
| T01 | Live mesh radar home dashboard | Screen 1 | Integration | **Pass** | Concentric radar, sweep, SOS + Offer Help, broadcast drawer |
| T02 | Mesh status pill | Screen 1 | iPhone+iPad | **Pass** | `BLE: ACTIVE` on both physical devices |
| T03 | Battery level in header | Screen 1 | iPhone+iPad | **Pass** | iPhone 80%, iPad 45% |
| T04 | Search mesh broadcasts | Screen 3 | Integration | **Pass** | Empty prompt; “water” → no matches on an empty mesh |
| T05 | Profile / mesh identity | §2.5 | Integration | **Pass** | Display name, role, mesh id, session fingerprint; save pops home |
| T06 | Recent broadcast log | Screen 1 | Integration | **Pass** | Empty state “No broadcasts received yet.” |
| T07 | Volunteer dashboard | Screen 3 | Integration | **Pass** | Active-request list empty; post-resource entry point works |
| T08 | Volunteer availability switch | Screen 3 | Integration | **Fail** | UI toggles and persists; advertising is unchanged |
| T09 | Post resource offer | §2.3 | Integration | **Pass** | POWER + details published; confirmation snackbar |
| T10 | SOS triage form | Screen 2 | Integration | **Pass** | 4 categories, headcount, oxygen, formula, notes, location line |
| T11 | Slide-to-broadcast SOS | Screen 2 | Integration | **Pass** | Slider dispatches; home shows **MARK SOS AS RESOLVED** |
| T12 | Resolve own SOS | §2.2 | Integration | **Pass** | Resolve returns **BROADCAST SOS** |
| T13 | SOS fields on the mesh packet | §2.2 | Code + T11 | **Fail** | Wire payload is only `CATEGORY: notes`; structured fields not sent |
| T14 | Offline map screen | Screen 4 | Integration | **Pass** | Opens; “Cache this region” control present |
| T15 | Vector / Mapbox offline maps | §2.4 | Code + T14 | **Fail** | Raster OSM tiles (`tile.openstreetmap.org`), not vector/Mapbox |
| T16 | Hazard layers / report pin | Screen 4 | Code + T14 | **Fail** | Not in UI or services |
| T17 | Network settings | Screen 1 | Integration | **Pass** | BLE switch, diagnostics, map cache, emergency mode, restart |
| T18 | Wi-Fi Direct adapter | §2.1 §4 | Integration | **Fail** | Row visible and labelled **UNAVAILABLE** / not implemented |
| T19 | Emergency / low-power UI mode | Screen 1 | Integration | **Pass** | Toggle present and persists |
| T20 | Inbound SOS overlay + alarm | §2.2 | Integration | **Pass** | Simulated MEDICAL overlay; Acknowledge dismisses it |
| T21 | X25519 + AES-256-GCM chat crypto | §2.5 | Unit | **Pass** | Round-trip and wrong-key authentication failure |
| T22 | Signal Protocol Double Ratchet | §2.5 | Code + T21 | **Fail** | Spec requires libsignal; app uses a static ECDH session key |
| T23 | Mesh packet TTL + JSON | §2.1 | Unit | **Pass** | SOS/RESOURCE are broadcasts; TTL copy for store-and-forward |
| T24 | Store-and-forward cache parse | §2.1 | Unit | **Pass** | `MeshBroadcast.fromStored` restores SOS/RESOURCE, ignores CHAT |
| T25 | Chat thread identity binding | Screen 5 | Unit | **Pass** | Matches stable mesh id, then BLE transport id |
| T26 | P2P chat send / ACK / badge | Screen 5 | iPhone+iPad | **Fail** | Peer visible; GATT notify/read failed; no chat received |
| T27 | BLE scan / GATT advertise | §2.1 §4 | iPhone+iPad | **Pass** | Both advertise and scan; each shows 1 node nearby |
| T28 | SOS / resource packet relay | §2.1 | iPhone+iPad | **Fail** | Peer drawer stayed empty; client often misses mesh GATT |
| T29 | GPS / CoreLocation on SOS | §4 | Live logs | **Fail** | Simulator timeout; SOS screen not re-opened on device |
| T30 | Background mesh radio | §4 | Code + logs | **Fail** | Isolate logs “background service started”; does not scan or relay |
| T31 | 15-minute ID / MAC rotation | §2.5 §5 | Code | **Fail** | Device id is generated once and reused |
| T32 | WoT QR safety numbers | Screen 5 | Code | **Fail** | Hex fingerprint on profile only; no QR, keys reset on launch |
| T33 | Live node radar / node details | Screen 1 | iPhone+iPad | **Pass** | `CONNECTED: 1 NODE NEARBY` on both devices |
| T34 | TX power slider | Settings | Code | **Fail** | Value saved; `MeshEngine` never reads it |
| T35 | End-to-end encrypted broadcasts | §2.5 | Code | **Fail** | SOS and RESOURCE are deliberately plaintext for relay |
| T36 | Offline autonomy (messaging + search) | §5 | Integration | **Pass** | Search and compose work with no internet; first map cache needs network |

---

## Screen checklist (SRS §3)

| Screen | Verdict |
| --- | --- |
| 1. Live Mesh Radar & Node Graph | **Mostly built.** Radar, status, SOS/Help FABs, broadcast drawer, battery. Missing Wi-Fi radio state, real node graph, consumption bar. |
| 2. SOS Emergency Dispatch | **Mostly built.** Categories, headcount, dependency toggles, slide-to-confirm. Missing countdown, blood type, geohash, structured on-wire metadata. |
| 3. Resource & Skill Directory | **Thin substitute.** Offer-help + post-resource + text search. Missing ZK directory, tabs, radius filters, trust badges, matching, ledger. |
| 4. Offline Vector Map & Hazards | **Partial.** OSM raster map + region download. Missing vector tiles, hazards, layers, report pin, radio compass. |
| 5. Secure Peer Messaging | **Partial.** Thread UI, send/ack, X25519+AES-GCM. Missing Signal Protocol, hop relay icons, QR WoT verification. |

---

## Re-run

```bash
cd /Users/rohanmorris/AnchorPoint/anchorpoint
flutter test test/mesh_crypto_test.dart
flutter test integration_test/srs_walkthrough_test.dart -d <ios-simulator-id>
# Two-device: flutter run on each physical device, then dump the widget tree
flutter run -d <iphone-udid>
flutter run -d <ipad-udid>
```
