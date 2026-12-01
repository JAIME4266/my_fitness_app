import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

enum LocationReadiness {
  ready,
  gpsDisabled,
  permissionDenied,
  permissionDeniedForever,
}

/// Abstracts Geolocator + Android notification permission so tests can mock hardware cleanly.
abstract class GpsLocationService {
  Future<LocationReadiness> ensurePermissions();
  Future<bool> isNotificationPermissionGranted() async => true;
  Future<void> openAppSettings();
  Future<void> openLocationSettings();
  Stream<Position> getPositionStream();
}

class GeolocatorGpsService implements GpsLocationService {
  @override
  Future<LocationReadiness> ensurePermissions() async {
    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) return LocationReadiness.gpsDisabled;

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      return LocationReadiness.permissionDenied;
    }
    if (permission == LocationPermission.deniedForever) {
      return LocationReadiness.permissionDeniedForever;
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      final notifStatus = await Permission.notification.status;
      if (notifStatus.isDenied) {
        await Permission.notification.request();
      }
    }

    return LocationReadiness.ready;
  }

  @override
  Future<bool> isNotificationPermissionGranted() async {
    if (defaultTargetPlatform != TargetPlatform.android) return true;
    return (await Permission.notification.status).isGranted;
  }

  @override
  Future<void> openAppSettings() => Geolocator.openAppSettings();

  @override
  Future<void> openLocationSettings() => Geolocator.openLocationSettings();

  @override
  Stream<Position> getPositionStream() {
    final LocationSettings settings =
        defaultTargetPlatform == TargetPlatform.android
        ? AndroidSettings(
            accuracy: LocationAccuracy.bestForNavigation,
            distanceFilter: 2,
            intervalDuration: const Duration(seconds: 2),
            foregroundNotificationConfig: const ForegroundNotificationConfig(
              notificationTitle: 'Jaime GPS Run Active',
              notificationText: 'Recording GPS route & pace in background',
              notificationChannelName: 'GPS Run Tracking',
              enableWakeLock: true,
              setOngoing: true,
            ),
          )
        : const LocationSettings(
            accuracy: LocationAccuracy.best,
            distanceFilter: 2,
          );
    return Geolocator.getPositionStream(locationSettings: settings);
  }
}
