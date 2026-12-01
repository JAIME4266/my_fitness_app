# 00 — Executive Summary

**Audit Scope:** Audit-only technical investigation of the existing Running feature (`lib/features/run_tracking/`), Drift persistence, Android background lifecycle, `flutter_map` vs `maplibre`, and open-source GPS/mapping ecosystems. **Zero production code was modified during this phase.**

## Key Verdict
**RECOMMENDATION: APPROVE ARCHITECTURE REFACTOR (SELECTIVE COMPONENT & STATE-MACHINE UPGRADE)**

The existing codebase already has a solid foundation (`Drift` SQLite v6, `Riverpod`, `Geolocator`, `flutter_map`, `latlong2`, `GpsFilter`, `RouteMapWidget`, `RunTrackerNotifier`). However, **targeted bug fixes alone are not enough** because several **fixed product requirements** conflict directly with the current implementation:

1. **Auto-Pause vs. Manual-Only Pause (Critical)**: Current `GpsFilter` (`gps_filter.dart:141-155`) and `RunTrackerNotifier` (`run_tracker_notifier.dart:285-295`) still transition into `RunPhase.autoPaused` and freeze moving time. Fixed requirement Section 2D mandates **Manual Pause Only**.
2. **GPS Loss Handling — Option A (Critical)**: When `RunTrackerNotifier` enters `RunPhase.signalLost` (`run_tracker_notifier.dart:216-221`), active run time stops incrementing (`if (state.phase == RunPhase.active)` at line 209), and GPS recovery does **not** trigger `_needsSegmentBreak = true`, creating straight-line jumps across outages.
3. **Prohibited Map Controls & Design Alignment (High)**: `RunTrackerScreen` currently enables `showRecenterButton: true` (`run_tracker_screen.dart:152`) and interactive pan-to-unfollow, which violates Section 3 (*no recenter button, no compass, automatic camera follow*).
4. **Incremental Persistence & Run Summary Gaps (High)**: Mid-run recovery uses `SharedPreferences` JSON checkpoints rather than Drift `Workouts` status + incremental `RoutePoints`, and `RunDetailScreen` lacks kilometre splits, elapsed vs. active time, and GPS quality metrics.
5. **Map Technology**: **Keep `flutter_map` (`^7.0.2`) for Android v1** with a clean `RunMapAdapter` abstraction, OR optionally evaluate `maplibre` (`0.3.x`, BSD-3-Clause, FFI/JNI) in an isolated POC if CARTO/OpenFreeMap vector styling is desired — see [06_MAPLIBRE_VS_FLUTTER_MAP.md](06_MAPLIBRE_VS_FLUTTER_MAP.md).
6. **CI Workflow Bug (Medium)**: `.github/workflows/dart.yml` uses `setup-dart` + `dart test`, which cannot execute Flutter widget tests; must switch to `subosito/flutter-action` + `flutter test --no-pub`.
