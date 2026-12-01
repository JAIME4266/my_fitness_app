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
import 'package:my_fitness_app/features/run_tracking/domain/run_metrics_engine.dart';
import 'package:my_fitness_app/features/run_tracking/domain/run_tracker_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestGpsService implements GpsLocationService {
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

  group('Phase 1 — RunMetricsEngine', () {
    test(
      'Elapsed and active time track manual pauses and GPS outages accurately',
      () {
        const start = 1000000;
        const pauseStart = 1060000; // +60s
        const resume = 1090000; // +90s (30s paused)
        const now = 1150000; // +150s

        expect(
          RunMetricsEngine.computeElapsedSeconds(
            sessionStartWallMs: start,
            nowWallMs: now,
          ),
          150,
        );
        expect(
          RunMetricsEngine.computeActiveSeconds(
            sessionStartWallMs: start,
            nowWallMs: now,
            accumulatedManualPausedMs: resume - pauseStart,
          ),
          120,
        );
      },
    );

    test('Current pace uses rolling window and returns null on insufficient/unavailable data', () {
      // Insufficient distance (< 15m)
      expect(
        RunMetricsEngine.computeSmoothedCurrentPaceSecPerKm(
          allPoints: const [
            TrackedPoint(lat: 28.61390, lng: 77.20900, timestampEpochMs: 1000),
            TrackedPoint(lat: 28.61395, lng: 77.20900, timestampEpochMs: 7000),
          ],
          isSignalLost: false,
          isManuallyPaused: false,
        ),
        isNull,
      );

      // ~111.19m in 30s -> ~270s/km (~04:30)
      final pts = [
        const TrackedPoint(lat: 28.6139, lng: 77.2090, timestampEpochMs: 1000),
        const TrackedPoint(lat: 28.6142, lng: 77.2090, timestampEpochMs: 11000),
        const TrackedPoint(lat: 28.6145, lng: 77.2090, timestampEpochMs: 21000),
        const TrackedPoint(lat: 28.6149, lng: 77.2090, timestampEpochMs: 31000),
      ];
      final pace = RunMetricsEngine.computeSmoothedCurrentPaceSecPerKm(
        allPoints: pts,
        isSignalLost: false,
        isManuallyPaused: false,
        windowSeconds: 30,
      );
      expect(pace, isNotNull);
      expect(RunMetricsEngine.formatPace(pace), isNot('--:--'));

      // Signal lost or manually paused -> null (--:--)
      expect(
        RunMetricsEngine.computeSmoothedCurrentPaceSecPerKm(
          allPoints: pts,
          isSignalLost: true,
          isManuallyPaused: false,
          windowSeconds: 30,
        ),
        isNull,
      );
      expect(
        RunMetricsEngine.computeSmoothedCurrentPaceSecPerKm(
          allPoints: pts,
          isSignalLost: false,
          isManuallyPaused: true,
          windowSeconds: 30,
        ),
        isNull,
      );
    });
  });

  group('Phase 1 — RunTrackerNotifier State Machine', () {
    test('Supports all manual pause, GPS outage (Option A), and recovery states without auto-pause', () async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase(NativeDatabase.memory());
      final fakeGps = _TestGpsService();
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
      const t0 = 1000000;
      await notifier.startRun(nowOverrideMs: t0);
      expect(container.read(runTrackerProvider).phase, RunPhase.acquiringGps);

      // Initial GPS lock + movement
      notifier.onPositionUpdate(
        _pos(28.6139, 77.2090, tsMs: t0 + 1000),
        nowOverrideMs: t0 + 1000,
      );
      expect(container.read(runTrackerProvider).phase, RunPhase.active);

      // Stationary GPS noise for 10s must NEVER auto-pause!
      notifier.onPositionUpdate(
        _pos(28.613905, 77.209005, speed: 0.0, tsMs: t0 + 11000),
        nowOverrideMs: t0 + 11000,
      );
      expect(container.read(runTrackerProvider).phase, RunPhase.active);

      // GPS outage after 16s without valid fix -> Option A: elapsed & active time CONTINUE
      notifier.tickAt(t0 + 28000);
      var state = container.read(runTrackerProvider);
      expect(state.phase, RunPhase.signalLost);
      expect(state.isSignalLost, isTrue);
      expect(state.elapsedSeconds, 28);
      expect(state.movingSeconds, 28);
      expect(state.currentPaceSecPerKm, isNull);

      // Manually pause while GPS is unavailable
      notifier.pauseManual(nowOverrideMs: t0 + 30000);
      state = container.read(runTrackerProvider);
      expect(state.phase, RunPhase.manuallyPaused);
      expect(state.isSignalLost, isTrue);
      expect(state.movingSeconds, 30);

      // Advance 20s while manually paused -> elapsed = 50, active = 30
      notifier.tickAt(t0 + 50000);
      state = container.read(runTrackerProvider);
      expect(state.elapsedSeconds, 50);
      expect(state.movingSeconds, 30);

      // Resume while GPS remains unavailable -> enters signalLost, active resumes
      await notifier.resumeManual(nowOverrideMs: t0 + 50000);
      expect(container.read(runTrackerProvider).phase, RunPhase.signalLost);

      // GPS recovery requires 2 consecutive valid fixes
      notifier.onPositionUpdate(
        _pos(28.6150, 77.2090, tsMs: t0 + 52000),
        nowOverrideMs: t0 + 52000,
      );
      expect(container.read(runTrackerProvider).phase, RunPhase.signalLost);

      notifier.onPositionUpdate(
        _pos(28.6153, 77.2090, tsMs: t0 + 57000),
        nowOverrideMs: t0 + 57000,
      );
      state = container.read(runTrackerProvider);
      expect(state.phase, RunPhase.active);
      expect(state.isSignalLost, isFalse);
      expect(state.currentSegmentIndex, 1);
    });

    test('Kilometre splits handle >1km + partial final split, <1km runs, and segment breaks', () {
      // ~0.009 deg latitude is ~1000.7m
      const pts = [
        TrackedPoint(lat: 28.6000, lng: 77.2090, timestampEpochMs: 0),
        TrackedPoint(lat: 28.6090, lng: 77.2090, timestampEpochMs: 300000),
        // Segment break across manual pause: must NOT add gap distance or time
        TrackedPoint(
          lat: 28.6200,
          lng: 77.2090,
          timestampEpochMs: 600000,
          isSegmentBreak: true,
        ),
        TrackedPoint(lat: 28.6245, lng: 77.2090, timestampEpochMs: 750000),
      ];
      final splits = RunMetricsEngine.computeKilometreSplits(pts);
      expect(splits.length, 2);
      expect(splits[0].splitNumber, 1);
      expect(splits[0].isPartial, isFalse);
      expect(splits[0].distanceMeters, closeTo(1000.0, 0.1));
      expect(splits[0].durationSeconds, 300);
      expect(splits[1].splitNumber, 2);
      expect(splits[1].isPartial, isTrue);
      expect(splits[1].distanceMeters, closeTo(500.0, 10.0));
      expect(
        RunMetricsEngine.computeFastestSplitPaceSecPerKm(splits),
        splits[0].paceSecPerKm,
      );

      // Run shorter than 1 km -> 1 partial split, fastest full split is null
      const shortRun = [
        TrackedPoint(lat: 28.6000, lng: 77.2090, timestampEpochMs: 0),
        TrackedPoint(lat: 28.6030, lng: 77.2090, timestampEpochMs: 100000),
      ];
      final shortSplits = RunMetricsEngine.computeKilometreSplits(shortRun);
      expect(shortSplits.length, 1);
      expect(shortSplits.first.isPartial, isTrue);
      expect(
        RunMetricsEngine.computeFastestSplitPaceSecPerKm(shortSplits),
        isNull,
      );
    });

    test('onAppResumed resyncs wall-clock timers without creating duplicate GPS streams', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final fakeGps = _TestGpsService();
      var streamCalls = 0;
      final countingGps = _CountingGpsService(
        fakeGps,
        onStream: () => streamCalls++,
      );
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          gpsLocationServiceProvider.overrideWithValue(countingGps),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(runTrackerProvider.notifier);
      final t0 = 1700000000000;
      await notifier.startRun(nowOverrideMs: t0);
      expect(streamCalls, 1);

      await notifier.onAppResumed(nowOverrideMs: t0 + 45000);
      final state = container.read(runTrackerProvider);
      expect(state.elapsedSeconds, 45);
      expect(state.movingSeconds, 45);
      expect(streamCalls, 1);
    });

    test('Ignores stale cached GPS fixes from before session start', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          gpsLocationServiceProvider.overrideWithValue(_TestGpsService()),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(runTrackerProvider.notifier);
      final t0 = 1700000000000;
      await notifier.startRun(nowOverrideMs: t0);

      // 30s older than session start -> must be rejected
      notifier.onPositionUpdate(
        _pos(28.6139, 77.2090, tsMs: t0 - 30000),
        nowOverrideMs: t0 + 1000,
      );
      final state = container.read(runTrackerProvider);
      expect(state.points, isEmpty);
      expect(state.rejectedPointsCount, 1);
    });
  });
}

class _CountingGpsService implements GpsLocationService {
  final _TestGpsService inner;
  final void Function() onStream;
  _CountingGpsService(this.inner, {required this.onStream});

  @override
  Future<LocationReadiness> ensurePermissions() => inner.ensurePermissions();

  @override
  Future<bool> isNotificationPermissionGranted() async => true;

  @override
  Future<void> openAppSettings() => inner.openAppSettings();

  @override
  Future<void> openLocationSettings() => inner.openLocationSettings();

  @override
  Stream<Position> getPositionStream() {
    onStream();
    return inner.getPositionStream();
  }
}
