# GPS Run Tracker Redesign — Audit, Research & Progress

## Phase 0 — Technical Audit (Verified Against Source)
- **Confirmed Bugs Fixed**:
  1. Initial cold-start GPS lock (>20m) rejected -> Staged accuracy (`35m` initial acquisition, `25m` tracking).
  2. Cycling speeds rejected at 10.5 m/s -> Sport-specific ceilings (`Run`: 10.5 m/s, `Walk`: 4.5 m/s, `Cycle`: 22.0 m/s).
  3. Auto-pause speed mismatch (`candidate.speedMps` vs `effectiveSpeed`) -> Unified `effectiveSpeed` & `nextLowSpeedSinceEpochMs` inside `GpsFilter.evaluatePoint`.
  4. Manual pause gap straight-line jump -> Reset auto-pause timers + `TrackedPoint.isSegmentBreak` + `GpsFilter.splitSegments` so pause gaps add 0m and render separate route segments.
  5. Timer drift & GPS desync -> Wall-clock `movingSeconds` vs `elapsedSeconds` inside Riverpod `RunTrackerNotifier`, paused during GPS acquisition & pauses.
  6. Invalid/duplicate run saving -> `_isFinishingLock`, deterministic `gps_<startEpochMs>` ID, and `< 10m` / `< 2 pts` rejection via `RunRepository.saveCompletedGpsRun`.
  7. Live map camera -> `MapController`, live follow-user tracking, manual-pan pause, recenter button, electric-lime glowing route, dark mode via `darkModeTileBuilder`, OSM attribution.
  8. GPS history contaminated by routines -> Added `AppDatabase.watchGpsWorkouts()` & `gpsActivitiesProvider` filtering `Run`/`Walk`/`Cycle` while preserving `watchRecentWorkouts()`.
  9. Incremental route persistence -> Draft checkpoints saved/restored via `SharedPreferences` (`RunDraftCheckpoint`).

## Phase 1 — Open-Source Research Matrix

| Repository / Package | Purpose | Licence | Decision |
|---|---|---|---|
| `Baseflow/flutter-geolocator` (`geolocator: ^13.0.1`) | Android FusedLocationProvider stream, foreground service notification, accuracy/speed metadata | MIT | **Reuse** |
| `fleaflet/flutter_map` (`flutter_map: ^7.0.2`) | OSM tile rendering, `darkModeTileBuilder`, `MapController`, polylines/markers | BSD-3-Clause | **Reuse** |
| `OpenStreetMap Standard Tiles` (`tile.openstreetmap.org`) | Real streets, intersections, parks, labels without API key | ODbL | **Reuse** (optional CARTO Dark Matter with `--dart-define=CARTO_API_KEY`) |
| `OpenFreeMap` + `maplibre_gl` | Vector dark map style | MIT / ODbL | **Reject for now** (avoids heavy native MapLibre GL swap when `flutter_map` + `darkModeTileBuilder` already solves dark maps cleanly) |
| `ahmed-guedmioui/Running-Tracker` & `sDevPrem/run-track` | Reference architecture for foreground GPS tracking, moving duration, auto-pause & hold-to-stop UX | MIT | **Adapt UX & State Patterns** |
| `simolus3/drift` (`drift: ^2.20.0`) & `permission_handler` | Local SQLite persistence & Android 13+ notification permissions | MIT | **Reuse** |

## Phases
- [x] **Phase 0**: Complete Project Inspection & Technical Audit
- [x] **Phase 1**: Open-Source Research & Licensing Verification
- [x] **Phase 2**: Fix All Confirmed GPS, Auto-Pause, Manual Pause, Timer, Map & DB Bugs
- [x] **Phase 3**: Android Background Tracking & Runtime Permissions
- [x] **Phase 4 & 5**: Riverpod `RunTrackerNotifier` + Dark Athletic UI (`RunTrackerScreen`, `RouteMapWidget`, `RunHistoryAndAnalyticsScreen`)
- [x] **Phase 6**: Full Testing (43/43 passed), Static Analysis (0 issues) & Android Build Verification
