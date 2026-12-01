import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:my_fitness_app/database/database.dart';
import 'package:my_fitness_app/database/fitness_repository.dart';
import 'package:my_fitness_app/features/nutrition/data/nutrition_repository.dart';
import 'package:my_fitness_app/features/run_tracking/data/location_permission_service.dart';
import 'package:my_fitness_app/features/run_tracking/data/run_repository.dart';
import 'package:my_fitness_app/features/run_tracking/domain/gps_filter.dart';
import 'package:my_fitness_app/features/run_tracking/domain/run_tracker_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeGpsService implements GpsLocationService {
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

class _FailingSaveRunRepository extends RunRepository {
  _FailingSaveRunRepository(super.db);

  @override
  Future<String?> saveCompletedGpsRun({
    String? deterministicWorkoutId,
    required String sportType,
    required int startEpochMs,
    required int durationSec,
    int? elapsedSec,
    required double distanceM,
    required double caloriesKcal,
    double? avgAccuracyM,
    int acceptedPointsCount = 0,
    int rejectedPointsCount = 0,
    int outageCount = 0,
    required List<TrackedPoint> points,
  }) async {
    throw StateError('Simulated SQLite write error');
  }
}

Position _pos(
  double lat,
  double lng, {
  double acc = 6.0,
  double speed = 3.2,
  required int tsMs,
}) {
  return Position(
    latitude: lat,
    longitude: lng,
    timestamp: DateTime.fromMillisecondsSinceEpoch(tsMs),
    accuracy: acc,
    altitude: 10.0,
    altitudeAccuracy: 3.0,
    heading: 0.0,
    headingAccuracy: 5.0,
    speed: speed,
    speedAccuracy: 0.5,
  );
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Phase 3 — Drift v6->v7 Migration & Safe Persistence', () {
    test('Migrates v6 SQLite database to v7 while preserving workouts, routines, and route points', () async {
      final db = AppDatabase(
        NativeDatabase.memory(
          setup: (rawDb) {
            rawDb.execute('''
          CREATE TABLE workouts (
            id TEXT NOT NULL PRIMARY KEY,
            type TEXT NOT NULL,
            start_epoch_ms INTEGER NOT NULL,
            duration_sec INTEGER NOT NULL DEFAULT 0,
            distance_m REAL NOT NULL DEFAULT 0.0,
            calories_kcal REAL NOT NULL DEFAULT 0.0,
            polyline_json TEXT
          );
          CREATE TABLE route_points (
            id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
            workout_id TEXT NOT NULL,
            lat REAL NOT NULL,
            lng REAL NOT NULL,
            altitude_m REAL NOT NULL DEFAULT 0.0,
            accuracy_m REAL NOT NULL DEFAULT 0.0,
            speed_mps REAL NOT NULL DEFAULT 0.0,
            timestamp_epoch_ms INTEGER NOT NULL
          );
          CREATE TABLE daily_summaries (
            date TEXT NOT NULL PRIMARY KEY,
            steps INTEGER NOT NULL DEFAULT 0,
            active_calories INTEGER NOT NULL DEFAULT 0,
            consumed_calories INTEGER NOT NULL DEFAULT 0,
            target_calories INTEGER NOT NULL DEFAULT 2200,
            water_ml INTEGER NOT NULL DEFAULT 0,
            last_sync INTEGER NOT NULL
          );
          CREATE TABLE sleep_records (
            date_key TEXT NOT NULL PRIMARY KEY,
            bed_time_ms INTEGER NOT NULL,
            wake_time_ms INTEGER NOT NULL,
            duration_minutes INTEGER NOT NULL,
            quality_rating INTEGER NOT NULL DEFAULT 3,
            note TEXT,
            logged_at_ms INTEGER NOT NULL
          );
          CREATE TABLE programme_enrolments (
            programme_id TEXT NOT NULL PRIMARY KEY,
            enrolled_at_ms INTEGER NOT NULL,
            current_week INTEGER NOT NULL DEFAULT 1,
            is_active INTEGER NOT NULL DEFAULT 1
          );
          CREATE TABLE programme_session_completions (
            id TEXT NOT NULL PRIMARY KEY,
            programme_id TEXT NOT NULL,
            session_id TEXT NOT NULL,
            routine_id TEXT NOT NULL,
            completed_at_ms INTEGER NOT NULL,
            duration_sec INTEGER NOT NULL DEFAULT 0
          );
          CREATE TABLE scheduled_workouts (
            id TEXT NOT NULL PRIMARY KEY,
            routine_id TEXT NOT NULL,
            routine_title TEXT NOT NULL,
            category TEXT NOT NULL,
            scheduled_date_key TEXT NOT NULL,
            programme_id TEXT,
            is_completed INTEGER NOT NULL DEFAULT 0
          );
          INSERT INTO workouts (id, type, start_epoch_ms, duration_sec, distance_m, calories_kcal)
          VALUES
            ('legacy_run_1', 'Run', 1700000000000, 1200, 2500.0, 180.0),
            ('legacy_routine_1', 'Routine: Upper Body', 1700001000000, 1800, 0.0, 210.0);
          INSERT INTO route_points (workout_id, lat, lng, timestamp_epoch_ms)
          VALUES
            ('legacy_run_1', 28.6139, 77.2090, 1700000001000),
            ('legacy_run_1', 28.6149, 77.2090, 1700000020000);
          INSERT INTO daily_summaries (date, steps, active_calories, consumed_calories, target_calories, water_ml, last_sync)
          VALUES
            ('2026-11-30', 8420, 465, 1950, 2300, 2400, 1700000500);
          PRAGMA user_version = 6;
        ''');
          },
        ),
      );
      addTearDown(db.close);

      expect(db.schemaVersion, 7);

      final allRecent = await db.getRecentWorkouts(limit: 10);
      expect(allRecent.length, 2);
      final allWorkouts = await db.watchAllWorkouts().first;
      expect(allWorkouts.map((w) => w.id).toSet(), {
        'legacy_run_1',
        'legacy_routine_1',
      });
      final legacyRun = allRecent.firstWhere((w) => w.id == 'legacy_run_1');
      expect(legacyRun.status, 'completed');
      expect(legacyRun.elapsedSec, 0);

      final gpsOnly = await db.watchGpsWorkouts().first;
      expect(gpsOnly.map((w) => w.id), ['legacy_run_1']);

      final pts = await db.getRoutePointsForWorkout('legacy_run_1');
      expect(pts.length, 2);
      expect(pts.every((p) => p.segmentIndex == 0), isTrue);

      final summary = await db.getSummaryForDate('2026-11-30');
      expect(summary, isNotNull);
      expect(summary!.steps, 8420);
      expect(summary.activeCalories, 465);
      expect(summary.consumedCalories, 1950);
      expect(summary.targetCalories, 2300);
      expect(summary.waterMl, 2400);
      expect(summary.lastSync?.millisecondsSinceEpoch, 1700000500 * 1000);
    });

    test('Persists points & segmentIndex incrementally, recovers interrupted run from Drift, and discards cleanly', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final gps1 = _FakeGpsService();
      final c1 = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          gpsLocationServiceProvider.overrideWithValue(gps1),
        ],
      );

      final n1 = c1.read(runTrackerProvider.notifier);
      final t0 = 1700000000000;
      await n1.startRun(nowOverrideMs: t0);

      // Segment 0: 2 points (~222m)
      n1.onPositionUpdate(
        _pos(28.6139, 77.2090, tsMs: t0 + 1000),
        nowOverrideMs: t0 + 1000,
      );
      n1.onPositionUpdate(
        _pos(28.6149, 77.2090, tsMs: t0 + 25000),
        nowOverrideMs: t0 + 25000,
      );

      // Manual pause + resume -> Segment 1
      n1.pauseManual(nowOverrideMs: t0 + 30000);
      await n1.resumeManual(nowOverrideMs: t0 + 60000);
      n1.onPositionUpdate(
        _pos(28.6155, 77.2095, tsMs: t0 + 62000),
        nowOverrideMs: t0 + 62000,
      );
      n1.onPositionUpdate(
        _pos(28.6165, 77.2095, tsMs: t0 + 85000),
        nowOverrideMs: t0 + 85000,
      );

      // Allow fire-and-forget incremental writes to flush
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Recording workout must NOT appear in completed GPS history or general Training History
      expect(await db.watchGpsWorkouts().first, isEmpty);
      expect(await db.watchAllWorkouts().first, isEmpty);
      final interrupted = await db.getInterruptedRecordingWorkouts();
      expect(interrupted.length, 1);
      final recId = interrupted.first.id;
      final savedPts = await db.getRoutePointsForWorkout(recId);
      expect(savedPts.length, 4);
      expect(savedPts.map((p) => p.segmentIndex).toList(), [0, 0, 1, 1]);

      // Simulate app kill by disposing c1 and wiping SharedPreferences
      c1.dispose();
      SharedPreferences.setMockInitialValues({});

      final gps2 = _FakeGpsService();
      final c2 = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          gpsLocationServiceProvider.overrideWithValue(gps2),
        ],
      );
      addTearDown(c2.dispose);

      // Trigger provider build & async _checkDraftOnStartup
      c2.read(runTrackerProvider);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(c2.read(runTrackerProvider).hasUnfinishedDraft, isTrue);

      final n2 = c2.read(runTrackerProvider.notifier);
      await n2.restoreDraftRun();
      final restored = c2.read(runTrackerProvider);
      expect(restored.phase, RunPhase.manuallyPaused);
      expect(restored.points.length, 4);
      expect(GpsFilter.splitSegments(restored.points).length, 2);
      expect(restored.hasUnfinishedDraft, isFalse);

      // Now verify discardDraftRun cleans up the recording workout & points
      await n2.discardDraftRun();
      expect(await db.getInterruptedRecordingWorkouts(), isEmpty);
      expect(await db.getRoutePointsForWorkout(recId), isEmpty);
    });

    test('Idempotent finish prevents duplicate DailySummaries calories and preserves elapsedSec vs durationSec', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = RunRepository(db);

      final t0 = 1700000000000;
      final gps = _FakeGpsService();
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          gpsLocationServiceProvider.overrideWithValue(gps),
        ],
      );
      addTearDown(c.dispose);

      final notifier = c.read(runTrackerProvider.notifier);
      await notifier.startRun(nowOverrideMs: t0);
      notifier.onPositionUpdate(
        _pos(28.6139, 77.2090, tsMs: t0 + 1000),
        nowOverrideMs: t0 + 1000,
      );
      notifier.onPositionUpdate(
        _pos(28.6149, 77.2090, tsMs: t0 + 25000),
        nowOverrideMs: t0 + 25000,
      );
      notifier.pauseManual(nowOverrideMs: t0 + 30000);
      await notifier.resumeManual(nowOverrideMs: t0 + 60000);
      notifier.onPositionUpdate(
        _pos(28.6159, 77.2090, tsMs: t0 + 85000),
        nowOverrideMs: t0 + 85000,
      );

      await Future<void>.delayed(const Duration(milliseconds: 30));
      await notifier.finishAndSave(nowOverrideMs: t0 + 90000);

      final state = c.read(runTrackerProvider);
      expect(state.phase, RunPhase.saved);
      expect(state.savedWorkoutId, isNotNull);
      final workoutId = state.savedWorkoutId!;

      final workout = await db.getWorkoutById(workoutId);
      expect(workout, isNotNull);
      expect(workout!.status, 'completed');
      expect(workout.durationSec, 60); // 90s elapsed - 30s manual pause
      expect(workout.elapsedSec, 90);

      final todayKey = NutritionRepository.dateKeyFor(DateTime.now());
      final summaryAfterFirst = await db.getSummaryForDate(todayKey);
      expect(summaryAfterFirst, isNotNull);
      final caloriesOnce = summaryAfterFirst!.activeCalories;
      expect(caloriesOnce, greaterThan(0));

      // Repeat save with the exact same deterministicWorkoutId -> must be idempotent
      await repo.saveCompletedGpsRun(
        deterministicWorkoutId: workoutId,
        sportType: 'Run',
        startEpochMs: t0,
        durationSec: 60,
        elapsedSec: 90,
        distanceM: state.distanceM,
        caloriesKcal: state.caloriesKcal,
        points: state.points,
      );

      final summaryAfterSecond = await db.getSummaryForDate(todayKey);
      expect(summaryAfterSecond!.activeCalories, caloriesOnce);
      final pts = await db.getRoutePointsForWorkout(workoutId);
      expect(pts.length, 3);
    });

    test('Database write failure on Finish keeps run paused and surfaces warning instead of marking saved', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final gps = _FakeGpsService();

      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          runRepositoryProvider.overrideWithValue(
            _FailingSaveRunRepository(db),
          ),
          gpsLocationServiceProvider.overrideWithValue(gps),
        ],
      );
      addTearDown(c.dispose);

      final notifier = c.read(runTrackerProvider.notifier);
      final t0 = 1700000000000;
      await notifier.startRun(nowOverrideMs: t0);
      notifier.onPositionUpdate(
        _pos(28.6139, 77.2090, tsMs: t0 + 1000),
        nowOverrideMs: t0 + 1000,
      );
      notifier.onPositionUpdate(
        _pos(28.6149, 77.2090, tsMs: t0 + 25000),
        nowOverrideMs: t0 + 25000,
      );

      await notifier.finishAndSave(nowOverrideMs: t0 + 30000);
      final state = c.read(runTrackerProvider);
      expect(state.phase, RunPhase.manuallyPaused);
      expect(state.savedWorkoutId, isNull);
      expect(state.lastSaveWarning, contains('Could not save workout'));
    });

    test('End-to-end interrupted recovery -> resume -> additional points -> finish saves without duplicate points or calories', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final t0 = 1700000000000;
      final gps1 = _FakeGpsService();
      final c1 = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          gpsLocationServiceProvider.overrideWithValue(gps1),
        ],
      );

      final n1 = c1.read(runTrackerProvider.notifier);
      await n1.startRun(nowOverrideMs: t0);

      // Segment 0: 2 points
      n1.onPositionUpdate(
        _pos(28.6139, 77.2090, tsMs: t0 + 1000),
        nowOverrideMs: t0 + 1000,
      );
      n1.onPositionUpdate(
        _pos(28.6149, 77.2090, tsMs: t0 + 25000),
        nowOverrideMs: t0 + 25000,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Simulate app interruption
      c1.dispose();
      SharedPreferences.setMockInitialValues({});

      final gps2 = _FakeGpsService();
      final c2 = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          gpsLocationServiceProvider.overrideWithValue(gps2),
        ],
      );
      addTearDown(c2.dispose);

      c2.read(runTrackerProvider);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(c2.read(runTrackerProvider).hasUnfinishedDraft, isTrue);

      final n2 = c2.read(runTrackerProvider.notifier);
      await n2.restoreDraftRun();
      await n2.resumeManual(nowOverrideMs: t0 + 40000);

      // Segment 1: 2 additional points after resume
      n2.onPositionUpdate(
        _pos(28.6155, 77.2095, tsMs: t0 + 42000),
        nowOverrideMs: t0 + 42000,
      );
      n2.onPositionUpdate(
        _pos(28.6165, 77.2095, tsMs: t0 + 65000),
        nowOverrideMs: t0 + 65000,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      await n2.finishAndSave(nowOverrideMs: t0 + 70000);
      final finalState = c2.read(runTrackerProvider);
      expect(finalState.phase, RunPhase.saved);
      expect(finalState.savedWorkoutId, isNotNull);

      final workoutId = finalState.savedWorkoutId!;
      final allWorkouts = await db.watchAllWorkouts().first;
      expect(allWorkouts.length, 1);
      expect(allWorkouts.first.id, workoutId);
      expect(allWorkouts.first.status, 'completed');

      final savedPts = await db.getRoutePointsForWorkout(workoutId);
      expect(savedPts.length, 4);
      expect(savedPts.map((p) => p.timestampEpochMs).toSet().length, 4);
      expect(savedPts.map((p) => p.segmentIndex).toList(), [0, 0, 1, 1]);

      final todayKey = NutritionRepository.dateKeyFor(DateTime.now());
      final summary = await db.getSummaryForDate(todayKey);
      expect(summary, isNotNull);
      expect(summary!.activeCalories, finalState.caloriesKcal.round());
    });

    test('Cleans up empty 0-point/0-duration recording rows without prompting recovery', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = RunRepository(db);

      await repo.startRecordingSession(
        workoutId: 'empty_aborted_run',
        sportType: 'Run',
        startEpochMs: 1700000000000,
      );
      expect((await db.getInterruptedRecordingWorkouts()).length, 1);

      final loaded = await repo.loadInterruptedRun();
      expect(loaded, isNull);
      expect(await db.getInterruptedRecordingWorkouts(), isEmpty);
    });
  });
}
