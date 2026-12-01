# 09 — Test Strategy (Phase 7)

## 1. Automated Tests (Executable in CI / GitHub Actions)
Fix `.github/workflows/dart.yml` to use `subosito/flutter-action` and run `flutter analyze` + `flutter test --no-pub`.

- **GPS Filter Unit Tests** (`test/gps_filter_test.dart`):
  - Stationary GPS noise (`< 2.5m` jitter) returns `rejectedMicroJitter` without pausing.
  - Poor accuracy (`> 35m` initial, `> 25m` active) rejected; `<= 35m` initial accepted.
  - Invalid/duplicate timestamps (`dtMs <= 0`) rejected; impossible jumps (`> 10.5 m/s` for Run) rejected.
  - GPS outage (`signalLost`) + recovery validation (2 consecutive valid fixes, `segmentIndex` increments, 0m added across outage).
- **Metrics & Splits Unit Tests** (`test/run_metrics_engine_test.dart`):
  - `elapsedSeconds` vs `activeSeconds` across manual pause/resume and GPS outage.
  - Rolling-window `currentPace` (`--:--` when `< 15m` or `signalLost`), `averagePace`, and exact 1 km splits (no fabricated splits across gaps).
- **Repository & Migration Tests** (`test/run_repository_and_map_test.dart`):
  - Drift v6 -> v7 additive migration preserving existing `Workouts` & `RoutePoints`.
  - Incremental `RoutePoints` insert during `recording`, crash recovery on restart, duplicate finish guard, `< 10m` empty route rejection, `DailySummaries` consistency, and `watchGpsWorkouts()` exclusion of `Routine: ...`.
- **Map & UI Widget Tests** (`test/run_tracker_test.dart`):
  - Initial camera, live route updates, multi-segment polylines (`segmentIndex`), live marker, missing/failed tiles fallback (`MemoryTileProvider` / error handling).
  - Start -> Acquiring -> Active -> Signal Lost (timer continues!) -> Recovery -> Manual Pause -> Resume -> Hold STOP -> Saved -> Detailed Summary.
  - Denied / disabled permissions UX.

## 2. Physical Android Device Tests (Cannot Be Verified in CI)
1. Cold-start outdoor GPS lock latency & real `pos.speed` accuracy.
2. Screen locked for 15+ minutes (`WAKE_LOCK` + FGS notification visibility on Android 13+).
3. App minimised + switching to camera/browser and returning.
4. Location toggled off mid-run & permission revoked in OS Settings.
5. OEM battery saver / Doze mode impact on a real phone (`0D65215126202594`).
