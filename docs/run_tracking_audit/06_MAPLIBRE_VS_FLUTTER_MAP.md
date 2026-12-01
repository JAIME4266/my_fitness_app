# 06 — MapLibre vs. `flutter_map` Investigation (Phase 4)

## 1. Current `flutter_map` (`^7.0.2`, BSD-3-Clause) Assessment
- **Why the map looked sub-optimal previously**:
  1. No `CARTO_API_KEY` was configured, so CARTO tiles showed watermarks earlier; switching to `tile.openstreetmap.org` + `darkModeTileBuilder` works without an API key, **but** `darkModeTileBuilder` uses an inversion color matrix on raster PNGs, which can slightly tint labels/greens compared to native vector styling.
  2. `RunTrackerScreen` passed `showRecenterButton: true` and `interactive: true` with pan-to-unlock, violating the **no floating controls / auto-follow** requirement.
- **Strengths**: Pure Flutter/Dart (zero native OpenGL/Vulkan surface-view lifecycle issues in `IndexedStack`), already integrated in `CommunityScreen` & tests, `darkModeTileBuilder` works offline-gracefully (tiles simply fail cleanly without crashing GPS), zero API keys required with OSM.

## 2. Official `maplibre` (`pub.dev/packages/maplibre`, `0.3.x`, BSD-3-Clause) Evaluation
- **Architecture**: Official MapLibre organization Flutter package (successor to legacy `maplibre_gl`). Uses `dart:ffi` / JNI to drive **MapLibre Native (C++)** with OpenGL ES 3.0 / Vulkan.
- **Android Requirements**: API 24+ (compatible with our `minSdk = 26`), requires modern JDK (17/21) & Gradle.
- **Visual & Performance Potential**: True native vector tile rendering (`https://tiles.openfreemap.org/styles/dark` — free, no API key, ODbL/MIT) with crisp street hierarchy, dark-green parks, teal water, un-inverted readable labels, and hardware-accelerated GeoJSON polyline updates.
- **Risks & Trade-offs**:
  1. Embeds a native Android `PlatformView` (`SurfaceView`/`TextureView`) inside `AppShell`'s `IndexedStack`, which requires careful lifecycle testing across tab switches and screen lock/unlock.
  2. Increases APK native `.so` size significantly and cannot render inside `flutter test` headless widget tests without a platform-view mock/adapter.
  3. Requires a tile/style JSON host (`OpenFreeMap` public endpoint has fair-use limits; self-hosting or MapTiler free tier needed at high scale).

## 3. Isolated MapLibre Proof of Concept (POC) Design (Not Implemented Yet)
Create an isolated `MapLibrePocScreen` (disconnected from `RunTrackerNotifier` and `AppShell`) that tests:
- `MapLibreMap` with `styleString: 'https://tiles.openfreemap.org/styles/dark'`, `GeoJsonSource` + `LineLayer` (`#D4FF00`, `lineWidth: 5.0`), start/finish/live `CircleLayer`, `CameraPosition` follow on simulated coordinates, attribution overlay, and offline/error fallback banner.
- Compare on the same physical Android phone (`0D65215126202594`) along a 1 km test route at zoom 16 against `flutter_map` (`darkModeTileBuilder` / CARTO Dark Matter).

## 4. Recommendation
**Keep `flutter_map` behind a `RunMapAdapter` interface for Phases 1–3, and run the isolated `maplibre` POC in Phase 4** on the physical Android device before committing to replacing `flutter_map` in the Run Tracker (while keeping `flutter_map` in `CommunityScreen` feed thumbnails).
