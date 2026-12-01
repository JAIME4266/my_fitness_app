# 01 — Project Discovery (Phase 0)

## 1. Confirmed Toolchain & SDK Versions
- **Flutter**: `3.47.9` (channel `stable`, revision `c197ca5199`, verified via `flutter --version`)
- **Dart**: `3.13.7` (matches `pubspec.yaml` constraint `sdk: ^3.13.7`)
- **App Version**: `1.0.0+1` (`pubspec.yaml:19`)
- **JDK Build Toolchain**: Microsoft OpenJDK `17.0.21.1` (Gradle `sourceCompatibility = JavaVersion.VERSION_17`, `jvmTarget = JVM_17` in `android/app/build.gradle.kts:13-43`)

## 2. Dependency Inventory (Verified in `pubspec.yaml` & `pubspec.lock`)
| Package | Constraint (`pubspec.yaml`) | Purpose in Project |
|---|---|---|
| `flutter_riverpod` | `^2.5.1` | App-wide state management (`ProviderScope`, `NotifierProvider`, `StreamProvider`) |
| `geolocator` | `^13.0.1` | GPS `Position` stream, location service & permission checks, Android FGS |
| `flutter_map` | `^7.0.2` | Raster map rendering (`TileLayer`, `darkModeTileBuilder`, `PolylineLayer`, `MarkerLayer`) |
| `latlong2` | `^0.9.1` | `LatLng`, `LatLngBounds` coordinate math |
| `drift` / `drift_flutter` | `^2.20.0` / `^0.2.0` | Local SQLite ORM (`fitness_app`, `schemaVersion = 6`) |
| `permission_handler` | `^11.3.1` | Runtime Android 13+ `POST_NOTIFICATIONS` & camera permissions |
| `fl_chart` | `^0.68.0` | Charts in Run History/Analytics, Nutrition, and Training |
| `shared_preferences` | `^2.2.3` | Draft run checkpoints, workout favourites & custom routines |
| `supabase_flutter` | `^2.8.0` | Community backend (configured via `--dart-define=SUPABASE_URL` / `SUPABASE_ANON_KEY`) |

## 3. Relevant File Inventory (`lib/features/run_tracking/` & Shared)
- `lib/features/run_tracking/domain/gps_filter.dart` — 5-stage GPS noise, Haversine, polyline encode/decode, segment splitting, pace/duration formatting.
- `lib/features/run_tracking/domain/run_tracker_notifier.dart` — Riverpod `Notifier` managing `RunTrackerState`, GPS subscription, wall-clock ticker, pause/resume, calories, and save flow.
- `lib/features/run_tracking/data/location_permission_service.dart` — `GpsLocationService` interface + `GeolocatorGpsService` implementation.
- `lib/features/run_tracking/data/run_repository.dart` — `RunRepository`, `gpsActivitiesProvider`, `recentWorkoutsProvider`, Drift persistence & `SharedPreferences` draft checkpointing.
- `lib/features/run_tracking/presentation/route_map_widget.dart` — Reusable `flutter_map` widget (used by both Run Tracker and `CommunityScreen`).
- `lib/features/run_tracking/presentation/run_tracker_screen.dart` — Main Run Tracking screen (`MAP TRACK` / `DATA PANEL`, bottom metrics panel, controls).
- `lib/features/run_tracking/presentation/run_history_and_analytics_screen.dart` — `RunHistoryAndAnalyticsScreen` + `RunDetailScreen`.
- `lib/database/database.dart` — Drift tables (`Workouts`, `RoutePoints`, `DailySummaries`, etc.) and `schemaVersion = 6`.
- `lib/features/community/presentation/challenges_screen.dart` — Watches `recentWorkoutsProvider`.
- `lib/features/community/presentation/community_screen.dart` — Embeds `RouteMapWidget`.

## 4. Android & CI Configuration
- **Android**: `minSdk = 26`, `compileSdk = flutter.compileSdkVersion`, `targetSdk = flutter.targetSdkVersion` (`android/app/build.gradle.kts:22-23`), release signing currently uses `debug` config (line 36).
- **CI (`.github/workflows/dart.yml`)**: Uses `dart-lang/setup-dart` and `dart test` — **Discrepancy**: Flutter widget/plugin tests require `subosito/flutter-action` and `flutter test --no-pub`.
