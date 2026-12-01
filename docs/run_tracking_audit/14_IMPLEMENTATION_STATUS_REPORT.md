# 14 — Run Tracking Implementation Status Report (Phases 1–13)

**Date:** 2026-12-01  
**Branch:** `main`  
**Production Map Engine:** `flutter_map` (`^7.0.2`) + `latlong2` (`^0.9.1`)

---

## 1. Completed Phases

| Phase | Summary | Status |
|---|---|---|
| **Phase 1** (`9947f4f`) | State machine (Manual Pause Only + Option A GPS loss), `RunMetricsEngine` | Implemented & tested |
| **Phase 2** (`29271e9`) | GPS filtering, 2-consecutive-fix recovery, disconnected route segments | Implemented & tested |
| **Phase 3** (`8e6048e`, `294dbaf`) | Drift v6→v7 migration, incremental persistence, interrupted-run recovery, idempotent Finish | Implemented & tested |
| **Phase 4** (`357c61f`, `d3163f2`) | MapLibre vs `flutter_map` PoC; finalized `flutter_map` & removed MapLibre | Implemented & tested |
| **Phase 5** (`60895c3`) | `RouteMapWidget` non-blocking tile-failure indicator, dark charcoal background | Implemented & tested |
| **Phase 6** (`85f32fd`) | Invalid coordinate guard (`NaN`, out-of-range, `(0,0)`), `RunMetricsEngine.computeKilometreSplits` | Implemented & tested |
| **Phase 7** (`38cdd7a`) | Ongoing Android foreground notification config, `onAppResumed()` lifecycle resync, stream re-entrancy guards | Implemented; physical-device background runtime NOT VERIFIED |
| **Phase 8** (`1457664`) | Empty aborted `'recording'` row cleanup in `loadInterruptedRun()` | Implemented & tested |
| **Phase 9** (`f8a1c7d`) | `RunSummaryScreen` & `RunSummaryContent` (splits, fastest split, GPS quality, `<1km` handling) | Implemented & tested |
| **Phase 10** (`30fd837`) | `RunDetailScreen` splits/elapsed/GPS quality via Drift `RoutePoints`, delete confirmation dialog | Implemented & tested |
| **Phase 11** | Live status badge polish (`STANDBY`, `GPS LOST`, `WAIT GPS`, `LIVE`) & narrow-screen button fit | Implemented & tested |
| **Phase 12** | Stale pre-session cached GPS fix rejection in `onPositionUpdate` | Implemented & tested |
| **Phase 13** | Updated `.github/workflows/dart.yml` to Flutter CI, full format/analyze/test/APK verification | Implemented & verified locally (CI run on GitHub pending push) |

---

## 2. Known Limitations & Physical-Device Checks Still Required

1. **Android Background & Screen-Off GPS Field Test (NOT VERIFIED)**:
   - Foreground service notification (`Jaime GPS Run Active`), wake lock, `AppLifecycleState.resumed` resync, and `Geolocator` `AndroidSettings` are implemented in code, but continuous 15+ minute outdoor tracking with screen off and app switching must be verified on a physical Android phone.
2. **Offline Map Tiles**:
   - `RouteMapWidget` handles offline tile failures gracefully (`Map tiles offline — GPS route active`) while continuing GPS tracking; offline tile pre-downloading is intentionally not implemented.
3. **GitHub Actions Remote Run**:
   - `.github/workflows/dart.yml` was updated locally; a remote GitHub Actions run has not been triggered or observed in this session.
