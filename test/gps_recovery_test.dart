import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:my_fitness_app/database/database.dart';
import 'package:my_fitness_app/database/fitness_repository.dart';
import 'package:my_fitness_app/features/run_tracking/data/location_permission_service.dart';
import 'package:my_fitness_app/features/run_tracking/domain/gps_filter.dart';
import 'package:my_fitness_app/features/run_tracking/domain/run_tracker_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeGps implements GpsLocationService {
  final StreamController<Position> controller = StreamController.broadcast();

  @override
  Future<LocationReadiness> ensurePermissions() async =>
      LocationReadiness.ready;

  @override
  Future<bool> isNotificationPermissionGranted() async => true;

  @override
  Stream<Position> getPositionStream() => controller.stream;

  @override
  Future<void> openAppSettings() async {}

  @override
  Future<void> openLocationSettings() async {}
}

Position _pos(
  double lat,
  double lng, {
  double acc = 6.0,
  double speed = 3.0,
  int tsMs = 10000,
}) {
  return Position(
    latitude: lat,
    longitude: lng,
    timestamp: DateTime.fromMillisecondsSinceEpoch(tsMs),
    accuracy: acc,
    altitude: 10.0,
    altitudeAccuracy: 2.0,
    heading: 0.0,
    headingAccuracy: 2.0,
    speed: speed,
    speedAccuracy: 0.5,
  );
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Phase 2 — GPS Filtering, 2-Fix Recovery & Route Segments', () {
    test('Requires 2 consecutive valid recovery fixes, rejects invalid sample in between, adds 0m across outage', () async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase(NativeDatabase.memory());
      final fakeGps = _FakeGps();
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          gpsLocationServiceProvider.overrideWithValue(fakeGps),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await fakeGps.controller.close();
        await db.close();
      });

      final notifier = container.read(runTrackerProvider.notifier);
      const t0 = 2000000;
      await notifier.startRun(nowOverrideMs: t0);

      // Point 1 (initial) & Point 2 (~111.19m north)
      notifier.onPositionUpdate(
        _pos(28.6139, 77.2090, tsMs: t0 + 1000),
        nowOverrideMs: t0 + 1000,
      );
      notifier.onPositionUpdate(
        _pos(28.6149, 77.2090, tsMs: t0 + 31000),
        nowOverrideMs: t0 + 31000,
      );
      final distBeforeOutage = container.read(runTrackerProvider).distanceM;
      expect(distBeforeOutage, closeTo(111.19, 1.5));

      // Outage occurs (>15s no valid fix)
      notifier.tickAt(t0 + 48000);
      expect(container.read(runTrackerProvider).phase, RunPhase.signalLost);
      expect(container.read(runTrackerProvider).outageCount, 1);

      // Recovery Fix 1 (far away across outage: 28.6200, ~567m jump -> must NOT add 567m!)
      notifier.onPositionUpdate(
        _pos(28.6200, 77.2090, acc: 8.0, tsMs: t0 + 60000),
        nowOverrideMs: t0 + 60000,
      );
      expect(container.read(runTrackerProvider).phase, RunPhase.signalLost);
      expect(container.read(runTrackerProvider).distanceM, distBeforeOutage);

      // Invalid bad-accuracy sample between Fix 1 & Fix 2 resets recovery!
      notifier.onPositionUpdate(
        _pos(28.6202, 77.2090, acc: 60.0, tsMs: t0 + 65000),
        nowOverrideMs: t0 + 65000,
      );
      expect(container.read(runTrackerProvider).phase, RunPhase.signalLost);

      // Now send a single valid fix -> still 1/2 because invalid sample reset progress
      notifier.onPositionUpdate(
        _pos(28.6205, 77.2090, acc: 8.0, tsMs: t0 + 70000),
        nowOverrideMs: t0 + 70000,
      );
      expect(container.read(runTrackerProvider).phase, RunPhase.signalLost);

      // Second consecutive valid fix (~33m north over 10s) -> recovers!
      notifier.onPositionUpdate(
        _pos(28.6208, 77.2090, acc: 8.0, tsMs: t0 + 80000),
        nowOverrideMs: t0 + 80000,
      );
      final state = container.read(runTrackerProvider);
      expect(state.phase, RunPhase.active);
      expect(state.isSignalLost, isFalse);
      expect(state.currentSegmentIndex, 1);
      // Distance must be ~111.19m + ~33.36m, NEVER including the 567m outage jump!
      expect(state.distanceM, closeTo(144.5, 3.0));
      expect(GpsFilter.splitSegments(state.points).length, 2);
    });
  });
}
