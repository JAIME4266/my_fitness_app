# 13 — Map Engine Proof of Concept Results (`flutter_map` vs `maplibre`)

**Date:** 2026-12-01  
**Branch:** `main`  
**Scope:** Isolated Phase 4 Proof of Concept only. Production Running screen (`RunTrackerScreen`), `RouteMapWidget`, GPS tracking, metrics, persistence, and `CommunityScreen` remain on `flutter_map`.

---

## 1. Actual Packages & Versions Verified

| Package | Version | Role in This Repo | Licence |
|---|---|---|---|
| `flutter_map` | `^7.0.2` (resolved `7.0.2`) | **Production** map renderer (`RouteMapWidget`, `FlutterMapAdapter`) | BSD-3-Clause |
| `latlong2` | `^0.9.1` (resolved `0.9.1`) | Coordinate math | Apache-2.0 |
| `maplibre` | `^0.4.0` (resolved `0.4.0`) | **Experimental PoC only** (`MapLibrePocScreen`, `MapLibrePocAdapter`) | BSD-3-Clause |
| `maplibre_native` | `0.4.0` (transitive) | Android/iOS native plugin bridge | BSD-3-Clause |
| `maplibre_native_ffi` | `0.202611.0` (transitive) | MapLibre Native C/C++ FFI binaries (`v0.202611.0`) | BSD-2-Clause / BSD-3-Clause |
| `geobase` | `1.5.0` (transitive) | GeoJSON `Feature`, `LineString`, `Point`, `Geographic` | BSD-3-Clause |

---

## 2. Android Compatibility (Verified via Gradle Debug Build)

- **App `android/app/build.gradle.kts`**: `minSdk = 26`, `compileSdk = flutter.compileSdkVersion`, `targetSdk = flutter.targetSdkVersion`, `JavaVersion.VERSION_17`, `JvmTarget.JVM_17`, AGP `9.1.0`, Kotlin `2.4.0`.
- **`maplibre_native` `0.4.0` `build.gradle.kts`**: `compileSdk = 36`, `minSdk = 24`, `JavaVersion.VERSION_17`, `JvmTarget.JVM_17`.
- **Android Build Result (VERIFIED)**: `flutter build apk --debug --no-pub` (`assembleDebug`) **succeeded in 243.5s** (`√ Built build\app\outputs\flutter-apk\app-debug.apk`), automatically downloading `maplibre-native-c-android-arm-egl.tar.gz`, `maplibre-native-c-android-arm64-egl.tar.gz`, and `maplibre-native-c-android-x64-egl.tar.gz` (`v0.202611.0`).
- **Windows Host Note**: `flutter pub add maplibre` noted that Windows desktop plugin builds require Developer Mode symlinks; this did **not** block `flutter test --no-pub` or Android `assembleDebug`.

---

## 3. Implementation Details

- **Adapter Interface (`lib/features/run_tracking/presentation/run_map_adapter.dart`)**:
  - Minimal `RunMapAdapter` interface with `engineName` and `buildMap(...)`.
  - `FlutterMapAdapter` delegates directly to the unmodified production `RouteMapWidget`.
  - `MapLibrePocAdapter` delegates to the isolated `MapLibrePocMapWidget`.
- **Isolated PoC (`lib/features/run_tracking/presentation/experimental/maplibre_poc_screen.dart`)**:
  - `MapLibreRouteHelper.buildLineFeatures` / `buildGeoJsonFeatureCollection` converts `GpsFilter.splitSegments(points)` into separate GeoJSON `LineString` features (`segment_0`, `segment_1`, ...) so disconnected segments across manual pauses or GPS outages are never bridged.
  - `MapLibrePocMapWidget` configures `MapStyle.url('https://tiles.openfreemap.org/styles/dark')`, electric-lime (`#D4FF00`) dual-pass `PolylineLayer` (core `4.5px` + glow `9.0px` at `0.28` opacity), `CircleLayer` current-position marker, `SourceAttribution`, `CameraChangeReason.gesture` pause-follow handling, recenter FAB, and non-blocking `onError` tile-unavailable banner.
  - `MapLibrePocScreen` provides isolated route-stepping (`Step Route`), `Reset`, and `Simulate Offline` controls without touching `AppShell` or `RunTrackerScreen`.

---

## 4. Screenshots

- **NOT VERIFIED / Not captured**: No physical Android device or Android emulator was connected in this environment (`flutter devices` listed Windows, Chrome, and Edge only). Visual rendering on Android OpenGL/Vulkan hardware has not been photographed or visually inspected on-device.

---

## 5. Visual Comparison

| Category | `flutter_map` (Production — Verified in Code) | `maplibre` + OpenFreeMap Dark (PoC — Code + Style Spec) |
|---|---|---|
| **Basemap approach** | Raster PNG tiles (`tile.openstreetmap.org` inverted via `darkModeTileBuilder`, or CARTO Dark Matter when `CARTO_API_KEY` is provided) | Native vector tiles (`tiles.openfreemap.org/styles/dark`) rendered via MapLibre Native C++ |
| **Dark palette & labels** | Color-matrix inversion tints OSM greens/blues/labels unless CARTO Dark Matter key is configured | Designed dark vector palette (charcoal background, grey roads, muted green parks, teal water, un-inverted crisp labels) — **visual output on Android NOT VERIFIED on device** |
| **Fake imagery** | None | None |

---

## 6. Route Rendering Comparison

- **`flutter_map` (`RouteMapWidget`)**: Verified in `test/run_tracker_test.dart` & `test/run_repository_and_map_test.dart`. Uses `GpsFilter.splitSegments(points)` to emit separate `Polyline` instances (glow + `#D4FF00` core) and `MarkerLayer` for start/live markers.
- **`maplibre` (`MapLibrePocMapWidget`)**: Verified in `test/maplibre_poc_test.dart` via `MapLibreRouteHelper`. Emits one GeoJSON `Feature<LineString>` per segment (`segment_0`, `segment_1`, ...) into `PolylineLayer` and `Feature<Point>` into `CircleLayer`. Disconnected segments are never bridged. Hardware GL line smoothness on Android is **NOT VERIFIED** on device.

---

## 7. Camera Behaviour

- **`flutter_map`**: Moves via `MapController.move(target, _zoom)` in `didUpdateWidget` when `followUser && _isFollowing`; pauses follow on `onPositionChanged(..., hasGesture: true)` and restores via recenter.
- **`maplibre`**: Uses `MapOptions(initCamera: CameraUpdate.position(... zoom: 16.0))`, updates via `_controller?.moveCamera(...)` on route/location updates, pauses follow on `onCameraMoveStart` when `event.reason == CameraChangeReason.gesture`, and restores via recenter. Tested via `testMapOverride` in `test/maplibre_poc_test.dart`; physical touch-drag and `moveCamera` smoothness on Android is **NOT VERIFIED**.

---

## 8. Lifecycle Results

- **Headless widget lifecycle (VERIFIED)**: `test/maplibre_poc_test.dart` verified pushing `MapLibrePocScreen`, stepping route updates, simulating offline errors, and navigating back (`pageBack()`) with clean disposal and zero exceptions.
- **Native Android `SurfaceView`/`TextureView` lifecycle inside `IndexedStack` (NOT VERIFIED)**: Tab switching, screen lock/unlock, and background/foreground resume with a real Android GL surface require physical-device verification.

---

## 9. Performance & Memory Observations

- **NOT VERIFIED**: Frame time, GPU/CPU usage, and RSS memory delta between `flutter_map` and `maplibre` on Android were **not** benchmarked because no physical Android device or emulator was attached.
- **Architectural note**: `flutter_map` runs entirely in Dart/Flutter Skia/Impeller; `maplibre` allocates a native C++ OpenGL/Vulkan map surface and native tile cache outside the Dart heap.

---

## 10. APK Size Footprint (Measured on Debug APK)

Measured on `build\app\outputs\flutter-apk\app-debug.apk` (**238.70 MB** / 250,294,816 bytes):

| Native Library Entry in APK | Uncompressed Size |
|---|---|
| `lib/arm64-v8a/libmaplibre-native-c.so` | **11.44 MB** |
| `lib/armeabi-v7a/libmaplibre-native-c.so` | **7.79 MB** |
| `lib/x86_64/libmaplibre-native-c.so` | **11.79 MB** |
| **Total `libmaplibre-native-c.so` across 3 ABIs** | **31.02 MB** |

- `flutter_map` (`7.0.2`) adds **0 MB** of native `.so` libraries.
- With ABI splits (`--split-per-abi`), `maplibre` adds ~**11.44 MB** uncompressed to an `arm64-v8a` APK (compressed release size was not built/measured).

---

## 11. Tile Provider Costs, Policies & Restrictions

### OpenFreeMap (`https://tiles.openfreemap.org/styles/dark`)
- **Cost / API Key**: Free public community-hosted service, no API key required. **Not** an unlimited SLA-backed hosting guarantee.
- **Commercial Use**: Permitted by OpenFreeMap terms.
- **Caching / Offline Downloads**: Automated scraping is prohibited. User-initiated offline downloads are strictly limited to **max 3,000 tiles**, **max 50 MB**, **max 4 parallel requests**, and a **unique User-Agent** identifying the app. Offline tile downloading is **not implemented** in this PoC.
- **Attribution**: Mandatory. MapLibre's `SourceAttribution` handles it automatically when style metadata loads; fallback explicit text `OpenFreeMap © OpenMapTiles Data from OpenStreetMap` is rendered in the PoC.
- **Environment reachability note**: In this local network environment, `Invoke-RestMethod https://tiles.openfreemap.org/styles/dark` failed DNS resolution (`remote name could not be resolved`), underscoring the need for graceful offline fallback and considering self-hosting or a commercial tile provider if traffic grows.

### OpenStreetMap Standard Tiles (`tile.openstreetmap.org`, current `flutter_map` default)
- **Cost / Policy**: Free ODbL data; public tile servers are volunteer-run under strict fair-use / `User-Agent` rules and are **not** intended for heavy commercial app scale.
- **Attribution**: `© OpenStreetMap contributors` (already displayed in `RouteMapWidget`).

### CARTO Dark Matter (`basemaps.cartocdn.com`, optional via `CARTO_API_KEY`)
- **Cost / Policy**: Free tier up to **5M tile requests/month** with API key; shows watermark without key. Requires `© OpenStreetMap contributors • © CARTO`.

---

## 12. Test & Verification Results

- `dart format lib/features/run_tracking test/maplibre_poc_test.dart` → **Formatted cleanly (0 issues)**.
- `dart analyze lib test` → **No issues found!**
- `flutter test --no-pub` → **56/56 tests passed!** (including all 4 tests in `test/maplibre_poc_test.dart` and all existing Phase 1–3 tests).
- `flutter build apk --debug --no-pub` → **Succeeded in 243.5s** (`build\app\outputs\flutter-apk\app-debug.apk`).

---

## 13. Known Limitations

1. **No physical Android runtime verification**: Visual quality, 60fps camera smoothness, `IndexedStack` SurfaceView behavior, and real OpenFreeMap tile loading on device remain **NOT VERIFIED**.
2. **Offline map downloads not implemented**: Only non-blocking offline/tile-error fallback UI is implemented and tested.
3. **Additional APK footprint**: `maplibre_native_ffi` adds 31.02 MB across 3 ABIs (11.44 MB on `arm64-v8a` uncompressed).

---

## 14. Recommendation

**Keep `flutter_map` (`FlutterMapAdapter` / `RouteMapWidget`) as the production map engine for now, and defer any MapLibre migration until physical-device Android testing validates visual quality, `IndexedStack` lifecycle stability, and tile-hosting strategy.**

Specifically:
- `flutter_map` is already proven in production/tests, adds 0 MB native footprint, and works cleanly inside `AppShell`'s `IndexedStack`.
- `maplibre` (`0.4.0`) compiled cleanly for Android (`minSdk = 26`), integrates nicely behind `RunMapAdapter`, and offers a superior path to true dark vector tiles — **if** on-device testing confirms no `IndexedStack`/SurfaceView glitches and an acceptable APK size & tile-hosting plan (e.g., OpenFreeMap within fair-use + fallback or self-hosted/commercial vector tiles).

---

## 15. Final Phase 4 Decision

- **Finalized Engine**: `flutter_map` (`^7.0.2`) via `RouteMapWidget` is retained as the sole production map engine.
- **Cleanup Completed**: The experimental `maplibre` dependency (`^0.4.0`), `MapLibrePocScreen`, `test/maplibre_poc_test.dart`, and the temporary `RunMapAdapter` abstraction were removed to keep the codebase lean and avoid unnecessary native APK footprint or unused abstraction.
- **Preserved**: All MapLibre PoC research, compatibility findings, APK size measurements, and tile-provider cost/policy notes remain documented in this report for future reference.
