# 04 — Android Background Tracking & Permissions Audit (Phase 2)

## 1. Current `AndroidManifest.xml` Inventory
Verified in `android/app/src/main/AndroidManifest.xml:4-16`:
- `INTERNET`, `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `ACCESS_BACKGROUND_LOCATION`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`, `POST_NOTIFICATIONS`, `WAKE_LOCK`.
- Merged from `geolocator_android-4.6.2`: `<service android:enabled="true" android:exported="false" android:foregroundServiceType="location" android:name=".GeolocatorLocationService"/>`.
- `minSdk = 26` (Android 8.0+), `compileSdk` / `targetSdk` from Flutter SDK (`android/app/build.gradle.kts:22-23`).

## 2. Permission Flow & Risks
1. **Foreground Location First (`ACCESS_FINE_LOCATION`)**: Requested when tapping `START RUN`.
   - Handles `gpsDisabled` (`Geolocator.openLocationSettings()`), `permissionDenied`, and `permissionDeniedForever` (`Geolocator.openAppSettings()`).
2. **`POST_NOTIFICATIONS` (Android 13+ / API 33+)**: Requested right after location grant so the foreground service notification (`Jaime GPS Run Active`) is visible to the user.
3. **`ACCESS_BACKGROUND_LOCATION` (Android 10+ / API 29+)**: Declared in manifest, **NOT** requested at runtime yet.
   - **Important**: On Android 11+ (API 30+), `ACCESS_BACKGROUND_LOCATION` cannot be requested in the same system dialog as foreground location; it requires an in-app rationale explaining why "Allow all the time" helps if the OS demotes background location, directing the user to App Settings. However, when a **Foreground Service (`foregroundServiceType="location"`)** is started *while the app is in the foreground* (`Geolocator.getPositionStream` with `ForegroundNotificationConfig`), Android permits continuous location updates even when the screen locks or the app is minimised!
4. **In-Run Permission Revocation / GPS Toggle Off**:
   - Currently `_subscribeToGpsStream` catches stream `onError` -> `RunPhase.signalLost`, but does not distinguish `LocationServiceDisabledException` or `PermissionDeniedException` to guide the user to re-enable GPS/permissions without losing the active run.
5. **OEM Battery Optimization**:
   - Xiaomi/MIUI, OnePlus/ColorOS, Samsung OneUI, and Vivo/OriginOS aggressively throttle background services unless the user sets battery mode to *Unrestricted* or keeps the foreground notification active.
   - **Honesty Note**: Screen-off & OEM battery-restriction behaviour **cannot** be verified by unit tests; physical-device outdoor & lock-screen testing is mandatory in Phase 9.

## 3. Geolocator FGS vs. Dedicated `flutter_foreground_task`
- **Verdict**: Keep `geolocator` (`^13.0.1`) `AndroidSettings(foregroundNotificationConfig: ..., enableWakeLock: true)` for v1 because it already bundles `GeolocatorLocationService` (`foregroundServiceType="location"`). Only introduce `flutter_foreground_task` (MIT) if physical-device testing reveals OEM process kills requiring a separate Dart isolate watchdog.
