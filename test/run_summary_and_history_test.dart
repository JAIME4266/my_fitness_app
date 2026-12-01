import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_fitness_app/database/database.dart';
import 'package:my_fitness_app/database/fitness_repository.dart';
import 'package:my_fitness_app/features/run_tracking/data/run_repository.dart';
import 'package:my_fitness_app/features/run_tracking/domain/gps_filter.dart';
import 'package:my_fitness_app/features/run_tracking/presentation/run_history_and_analytics_screen.dart';
import 'package:my_fitness_app/features/run_tracking/presentation/run_summary_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'run_tracker_test.dart' show MemoryTileProvider;

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Phase 9 & 10 — RunSummaryScreen, RunHistory & RunDetailScreen', () {
    testWidgets(
      'RunSummaryScreen renders splits, fastest split, GPS quality, and handles <1km partial runs cleanly',
      (tester) async {
        const pts = [
          TrackedPoint(lat: 28.6000, lng: 77.2090, timestampEpochMs: 0),
          TrackedPoint(lat: 28.6090, lng: 77.2090, timestampEpochMs: 300000),
          TrackedPoint(lat: 28.6135, lng: 77.2090, timestampEpochMs: 460000),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: RunSummaryScreen(
              tileProvider: MemoryTileProvider(),
              data: const RunSummaryData(
                sportType: 'Run',
                startEpochMs: 1700000000000,
                distanceM: 1500.0,
                activeSeconds: 460,
                elapsedSeconds: 490,
                caloriesKcal: 112.0,
                points: pts,
                acceptedPointsCount: 3,
                rejectedPointsCount: 1,
                outageCount: 0,
                avgAccuracyM: 8.4,
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('RUN SUMMARY'), findsOneWidget);
        expect(find.text('1.50 KM'), findsOneWidget);
        expect(find.text('KILOMETRE SPLITS'), findsOneWidget);
        expect(find.text('KM 1'), findsOneWidget);
        expect(find.text('0.50 km'), findsOneWidget);
        expect(find.text('ACCEPTED'), findsOneWidget);
        expect(find.text('±8m'), findsOneWidget);
      },
    );

    testWidgets(
      'RunSummaryContent handles missing GPS points without crashing or showing fake map',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: RunSummaryContent(
                  data: RunSummaryData(
                    sportType: 'Run',
                    startEpochMs: 1700000000000,
                    distanceM: 350.0,
                    activeSeconds: 120,
                    elapsedSeconds: 120,
                    caloriesKcal: 25.0,
                    points: [],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('No GPS route points available'), findsOneWidget);
        expect(
          find.text('Insufficient GPS distance for kilometre splits.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'RunHistoryAndAnalyticsScreen excludes routines, opens RunDetailScreen with splits, and confirms delete',
      (tester) async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = RunRepository(db);

        // Save a Routine (must be excluded) and a GPS Run (must appear)
        await db.insertWorkout(
          WorkoutsCompanion.insert(
            id: 'routine_1',
            type: 'Routine: Strength',
            startEpochMs: 1700000000000,
          ),
        );
        await repo.saveCompletedGpsRun(
          deterministicWorkoutId: 'run_detail_1',
          sportType: 'Run',
          startEpochMs: 1700001000000,
          durationSec: 300,
          elapsedSec: 330,
          distanceM: 1000.7,
          caloriesKcal: 85.0,
          avgAccuracyM: 7.2,
          acceptedPointsCount: 2,
          rejectedPointsCount: 1,
          outageCount: 0,
          points: const [
            TrackedPoint(lat: 28.6000, lng: 77.2090, timestampEpochMs: 0),
            TrackedPoint(lat: 28.6090, lng: 77.2090, timestampEpochMs: 300000),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: RunHistoryAndAnalyticsScreen(
                tileProvider: MemoryTileProvider(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('RUN • 1.00 KM'), findsOneWidget);
        expect(find.textContaining('Routine: Strength'), findsNothing);

        // Tap tile to open RunDetailScreen
        await tester.tap(find.textContaining('RUN • 1.00 KM'));
        await tester.pumpAndSettle();

        expect(find.text('RUN DETAILS'), findsOneWidget);
        expect(find.text('KILOMETRE SPLITS'), findsOneWidget);
        expect(find.text('KM 1'), findsOneWidget);

        // Tap delete -> confirmation dialog appears
        await tester.tap(find.byTooltip('Delete Activity'));
        await tester.pumpAndSettle();
        expect(find.text('Delete Activity?'), findsOneWidget);

        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();

        expect(find.text('No GPS activities recorded yet'), findsOneWidget);

        // Flush Drift's StreamQueryStore.markAsClosed zero-duration timer.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 10));
      },
    );
  });
}
