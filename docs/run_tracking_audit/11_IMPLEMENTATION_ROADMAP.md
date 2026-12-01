# 11 — Implementation Roadmap

*Scope strictly targets **Running** on Android mobile phones first; Walking & Cycling remain outside v1 implementation scope.*

| Phase | Objective | Key Files | Prerequisites | Verification & Acceptance | Risk | Approval |
|---|---|---|---|---|---|---|
| **0 (Done)** | Complete audit & 13 deliverables | `docs/run_tracking_audit/*` | None | All 13 docs complete | None | Audit complete |
| **1** | Tracking state machine (Manual Pause Only + Option A GPS Loss) & `RunMetricsEngine` | `run_tracker_notifier.dart`, `run_metrics_engine.dart`, `gps_filter.dart` | Phase 0 approved | Unit tests for wall-clock elapsed/active time, rolling pace, km splits, no auto-pause | Medium | User approval to start |
| **2** | GPS filtering, 2-fix recovery validation & segment breaks | `gps_filter.dart`, `gps_filter_test.dart` | Phase 1 | All GPS unit tests pass | Low | Included in Phase 1–3 |
| **3** | Drift v6 -> v7 additive migration (`status`, `elapsedSec`, `segmentIndex`) & incremental persistence | `database.dart`, `database.g.dart`, `run_repository.dart` | Phase 1–2 | Migration test v6->v7 preserves records; crash recovery test passes | Medium | Additive only (safe) |
| **4** | Isolated `maplibre` POC vs `flutter_map` on Android device | Isolated POC screen (temporary/dev) | Device `0D65215126202594` | Side-by-side visual, memory & battery check | Low | Decide map engine |
| **5** | Production `RunMapAdapter` integration (auto-follow, zero prohibited controls) | `route_map_widget.dart`, `run_map_adapter.dart` | Phase 4 decision | Map widget tests pass; zero floating controls | Low | Follows Phase 4 |
| **6** | Android FGS hardening, in-run permission/GPS-off recovery & CI fix | `location_permission_service.dart`, `.github/workflows/dart.yml` | Phase 1 | CI passes `flutter test --no-pub`; FGS handles lock screen | Medium | None |
| **7** | Running UI integration matching reference (dark map, lime route, bottom HUD, hold STOP) | `run_tracker_screen.dart` | Phase 1, 5 | Widget tests for all states pass | Low | None |
| **8** | Detailed Completed-Run Summary (splits, elapsed vs active, GPS quality) | `run_history_and_analytics_screen.dart` | Phase 3, 7 | Summary & splits tests pass | Low | None |
| **9** | Physical Android outdoor & lock-screen validation + release build | Real phone `0D65215126202594` | Phases 1–8 | Outdoor 1+ km run + 15-min screen-off test verified | High (hardware) | Release sign-off |
