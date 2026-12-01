# 12 — Requirements Traceability Matrix

| Requirement | Existing Implementation | Gap | Proposed Solution | Test | Priority |
|---|---|---|---|---|---|
| **2A. Running-first scope** | `RunTrackerScreen` has `Run/Walk/Cycle` dropdown | Walk & Cycle exposed prematurely | Lock v1 UI to `Run`; keep sport enum internal for future | `run_tracker_test.dart` | Medium |
| **2B. Full running journey (1–11)** | Steps 1–7, 10–11 partially implemented | Missing recovery validation, splits, detailed GPS quality | Complete state machine + `RunDetailScreen` upgrades | `run_tracker_test.dart` | High |
| **2C. GPS loss (Option A)** | Enters `signalLost` after 15s, freezes `movingSeconds`, no segment break | Active time stops & recovery draws straight line | Keep `activeSeconds` ticking; require 2 valid fixes + `segmentIndex++` | `gps_filter_test.dart`, `run_tracker_test.dart` | **Critical** |
| **2D. Manual pause only** | `GpsFilter` + `RunTrackerNotifier` trigger `autoPaused` | Auto-pause still active | Remove `autoPaused` transition; keep stationary noise filter only | `gps_filter_test.dart`, `run_tracker_test.dart` | **Critical** |
| **2E. Exact time & pace definitions** | Single-point speed pace; `movingSeconds` stops on `signalLost` | Jittery current pace; `activeSeconds` wrong during outage | Wall-clock `elapsed`/`active` separation + 5–15s rolling pace window | `run_metrics_engine_test.dart` | **Critical** |
| **2F. Screen-off & background** | Geolocator `AndroidSettings` FGS + `WAKE_LOCK` + `POST_NOTIFICATIONS` | Not verified on physical hardware; `ACCESS_BACKGROUND_LOCATION` unrequested | Harden in-run error recovery + test physically on Android device | Physical device test | High |
| **2G. Offline recording** | `GpsFilter`, `RunRepository`, Drift work offline | Map tiles fail silently (good), needs explicit offline banner | Show subtle non-blocking offline map banner while GPS continues | `run_tracker_test.dart` | Medium |
| **2H. Detailed run summary** | `RunDetailScreen` shows distance, moving time, avg pace, kcal | Missing km splits, elapsed time, start time, GPS quality | Add `RunMetricsEngine.computeSplits()` + GPS quality card | `run_metrics_engine_test.dart` | High |
| **3. Design & no prohibited controls** | Dark UI + lime route exists, but `showRecenterButton: true` & pan unlock | Recenter button & pan-unlock violate Section 3 | Remove recenter button; auto-follow runner continuously | `run_tracker_test.dart` | High |
