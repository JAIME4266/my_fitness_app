import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:my_fitness_app/database/database.dart';
import 'package:my_fitness_app/database/fitness_repository.dart';
import 'package:my_fitness_app/features/run_tracking/data/location_permission_service.dart';
import 'package:my_fitness_app/features/run_tracking/data/run_repository.dart';
import 'package:my_fitness_app/features/run_tracking/domain/gps_filter.dart';
import 'package:my_fitness_app/features/run_tracking/domain/run_tracker_notifier.dart';
import 'package:my_fitness_app/features/run_tracking/presentation/route_map_widget.dart';
import 'package:my_fitness_app/features/run_tracking/presentation/run_history_and_analytics_screen.dart';
import 'package:my_fitness_app/features/run_tracking/presentation/run_tracker_screen.dart';
import 'package:my_fitness_app/features/workouts/data/workout_routines_repository.dart';
import 'package:my_fitness_app/features/workouts/domain/workout_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeGpsLocationService implements GpsLocationService {
  final LocationReadiness readiness;
  final StreamController<Position> controller = StreamController.broadcast();
  bool openedAppSettings = false;
  bool openedLocationSettings = false;

  FakeGpsLocationService({this.readiness = LocationReadiness.ready});

  @override
  Future<LocationReadiness> ensurePermissions() async => readiness;

  @override
  Future<bool> isNotificationPermissionGranted() async => true;

  @override
  Stream<Position> getPositionStream() => controller.stream;

  @override
  Future<void> openAppSettings() async => openedAppSettings = true;

  @override
  Future<void> openLocationSettings() async => openedLocationSettings = true;
}

/// 1x1 transparent PNG tile provider so flutter_map renders with zero HTTP calls.
class MemoryTileProvider extends TileProvider {
  static final Uint8List _transparentPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MemoryImage(_transparentPng);
  }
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

  group('Phase 2 & 6 — RunRepository & GPS-only History', () {
    test(
      'Rejects 0m GPS run, saves valid run & excludes training routines',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(() async => db.close());

        final runRepo = RunRepository(db);
        final routineRepo = WorkoutRoutinesRepository(db);

        // 0-point / < 10m GPS session must NOT save
        final invalidId = await runRepo.saveCompletedGpsRun(
          sportType: 'Run',
          startEpochMs: 1000,
          durationSec: 600,
          distanceM: 0.0,
          caloriesKcal: 0.0,
          points: const [],
        );
        expect(invalidId, isNull);

        // Training routine saved into shared Workouts table
        await routineRepo.completeRoutineSession(
          routine: curatedRunnerRoutines.first,
          elapsedSeconds: 300,
        );

        // Valid GPS run saved with deterministic ID (no duplicates on repeat)
        const pts = [
          TrackedPoint(lat: 28.6139, lng: 77.2090, timestampEpochMs: 1000),
          TrackedPoint(lat: 28.6149, lng: 77.2090, timestampEpochMs: 31000),
        ];
        final id1 = await runRepo.saveCompletedGpsRun(
          deterministicWorkoutId: 'gps_2000',
          sportType: 'Run',
          startEpochMs: 2000,
          durationSec: 30,
          distanceM: 111.2,
          caloriesKcal: 12.0,
          points: pts,
        );
        final id2 = await runRepo.saveCompletedGpsRun(
          deterministicWorkoutId: 'gps_2000',
          sportType: 'Run',
          startEpochMs: 2000,
          durationSec: 30,
          distanceM: 111.2,
          caloriesKcal: 12.0,
          points: pts,
        );
        expect(id1, 'gps_2000');
        expect(id2, 'gps_2000');

        final all = await runRepo.watchRecentWorkouts().first;
        final gpsOnly = await runRepo.watchGpsWorkouts().first;
        expect(all.length, 2); // includes Routine + Run
        expect(gpsOnly.length, 1); // excludes Routine!
        expect(gpsOnly.first.id, 'gps_2000');

        final routeRows = await runRepo.getRoutePoints('gps_2000');
        expect(routeRows.length, 2);

        // Delete removes both parent Workout and child RoutePoints
        await runRepo.deleteGpsWorkout('gps_2000');
        final gpsAfterDelete = await runRepo.watchGpsWorkouts().first;
        final routeAfterDelete = await runRepo.getRoutePoints('gps_2000');
        expect(gpsAfterDelete, isEmpty);
        expect(routeAfterDelete, isEmpty);
      },
    );
  });

  group('Phase 6 — RouteMapWidget & RunTrackerScreen UI', () {
    testWidgets(
      'RouteMapWidget displays dark route, recenter & OSM attribution',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RouteMapWidget(
                points: const [
                  TrackedPoint(
                    lat: 28.6139,
                    lng: 77.2090,
                    timestampEpochMs: 1000,
                  ),
                  TrackedPoint(
                    lat: 28.6149,
                    lng: 77.2095,
                    timestampEpochMs: 5000,
                  ),
                ],
                darkMode: true,
                followUser: true,
                showRecenterButton: true,
                tileProvider: MemoryTileProvider(),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
        expect(find.byTooltip('Recenter Map'), findsOneWidget);
      },
    );

    testWidgets(
      'RunTrackerScreen handles Start -> GPS -> Pause -> Resume -> Finish & Save',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final db = AppDatabase(NativeDatabase.memory());
        final fakeGps = FakeGpsLocationService();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              gpsLocationServiceProvider.overrideWithValue(fakeGps),
            ],
            child: MaterialApp(
              home: RunTrackerScreen(tileProvider: MemoryTileProvider()),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('GPS RUN TRACKER'), findsOneWidget);
        await tester.tap(find.text('START RUN'));
        await tester.pump();
        expect(find.text('ACQUIRING GPS'), findsOneWidget);

        // Initial GPS lock + movement
        fakeGps.controller.add(_pos(28.6139, 77.2090, tsMs: 10000));
        await tester.pump();
        fakeGps.controller.add(_pos(28.6149, 77.2090, tsMs: 40000));
        await tester.pump();
        expect(find.text('RUN ACTIVE'), findsOneWidget);
        expect(find.text('0.11'), findsOneWidget);

        // Manual Pause & Resume across jump adds 0m across pause gap
        await tester.tap(find.text('PAUSE'));
        await tester.pump();
        expect(find.text('PAUSED'), findsOneWidget);

        await tester.tap(find.text('RESUME'));
        await tester.pump();
        fakeGps.controller.add(_pos(28.6200, 77.2150, tsMs: 90000));
        await tester.pump();
        expect(find.text('0.11'), findsOneWidget);

        // Hold/tap STOP -> Finish & Save
        await tester.tap(find.text('STOP'));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Finish & Save'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump();

        expect(find.textContaining('RUN SAVED'), findsOneWidget);

        final savedRuns = await tester.runAsync(() => db.getRecentWorkouts());
        expect(savedRuns!.where((w) => w.type == 'Run').length, 1);

        await fakeGps.controller.close();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 10));
        await db.close();
      },
    );

    testWidgets(
      'RunTrackerScreen rejects 0m empty GPS finish & handles denied permissions',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final db = AppDatabase(NativeDatabase.memory());
        final deniedGps = FakeGpsLocationService(
          readiness: LocationReadiness.permissionDeniedForever,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              gpsLocationServiceProvider.overrideWithValue(deniedGps),
            ],
            child: MaterialApp(
              home: RunTrackerScreen(tileProvider: MemoryTileProvider()),
            ),
          ),
        );
        await tester.pump();

        await tester.tap(find.text('START RUN'));
        await tester.pump();
        expect(find.text('App Settings'), findsOneWidget);

        // Also test History & Analytics empty state
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(home: RunHistoryAndAnalyticsScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('No GPS activities recorded yet'), findsOneWidget);

        await deniedGps.controller.close();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 10));
        await db.close();
      },
    );
  });
}
