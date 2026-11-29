import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../database/database.dart';
import '../../../database/fitness_repository.dart';
import '../../nutrition/data/nutrition_repository.dart';
import '../domain/gps_filter.dart';

final runRepositoryProvider = Provider<RunRepository>((ref) {
  final db = ref.watch(databaseProvider);
  return RunRepository(db);
});

/// Existing shared provider (all workouts, used by Challenges).
final recentWorkoutsProvider = StreamProvider<List<Workout>>((ref) {
  return ref.watch(runRepositoryProvider).watchRecentWorkouts();
});

/// Dedicated GPS-only activity stream (Run, Walk, Cycle), excluding training routines.
final gpsActivitiesProvider = StreamProvider<List<Workout>>((ref) {
  return ref.watch(runRepositoryProvider).watchGpsWorkouts();
});

class RunDraftCheckpoint {
  final String sportType;
  final int startEpochMs;
  final int movingSeconds;
  final int pausedSeconds;
  final double distanceM;
  final List<TrackedPoint> points;

  const RunDraftCheckpoint({
    required this.sportType,
    required this.startEpochMs,
    required this.movingSeconds,
    required this.pausedSeconds,
    required this.distanceM,
    required this.points,
  });

  Map<String, dynamic> toJson() => {
        'sportType': sportType,
        'startEpochMs': startEpochMs,
        'movingSeconds': movingSeconds,
        'pausedSeconds': pausedSeconds,
        'distanceM': distanceM,
        'points': points.map((p) => p.toJson()).toList(),
      };

  factory RunDraftCheckpoint.fromJson(Map<String, dynamic> json) =>
      RunDraftCheckpoint(
        sportType: json['sportType'] as String? ?? 'Run',
        startEpochMs: (json['startEpochMs'] as num?)?.toInt() ?? 0,
        movingSeconds: (json['movingSeconds'] as num?)?.toInt() ?? 0,
        pausedSeconds: (json['pausedSeconds'] as num?)?.toInt() ?? 0,
        distanceM: (json['distanceM'] as num?)?.toDouble() ?? 0.0,
        points: ((json['points'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(TrackedPoint.fromJson)
            .toList(),
      );
}

class RunRepository {
  static const String _checkpointKey = 'active_gps_run_checkpoint_v1';
  static const double minValidGpsDistanceMeters = 10.0;

  final AppDatabase db;
  RunRepository(this.db);

  Stream<List<Workout>> watchRecentWorkouts({int limit = 20}) {
    return db.watchRecentWorkouts(limit: limit);
  }

  Stream<List<Workout>> watchGpsWorkouts({int limit = 50}) {
    return db.watchGpsWorkouts(limit: limit);
  }

  Future<List<RoutePoint>> getRoutePoints(String workoutId) {
    return db.getRoutePointsForWorkout(workoutId);
  }

  Future<void> deleteGpsWorkout(String workoutId) {
    return db.deleteWorkoutWithRoutes(workoutId);
  }

  Future<void> saveDraftCheckpoint(RunDraftCheckpoint draft) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_checkpointKey, jsonEncode(draft.toJson()));
    } catch (_) {}
  }

  Future<RunDraftCheckpoint?> loadDraftCheckpoint() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_checkpointKey);
      if (raw == null || raw.isEmpty) return null;
      return RunDraftCheckpoint.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> clearDraftCheckpoint() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_checkpointKey);
    } catch (_) {}
  }

  /// Validates and persists a completed GPS activity (Run / Walk / Cycle).
  /// Returns null if the session lacks meaningful GPS movement (< 2 points or < 10m),
  /// preventing misleading 0.00 km activities.
  Future<String?> saveCompletedGpsRun({
    String? deterministicWorkoutId,
    required String sportType,
    required int startEpochMs,
    required int durationSec,
    required double distanceM,
    required double caloriesKcal,
    required List<TrackedPoint> points,
  }) async {
    if (points.length < 2 || distanceM < minValidGpsDistanceMeters) {
      return null;
    }
    return saveCompletedRun(
      deterministicWorkoutId: deterministicWorkoutId,
      sportType: sportType,
      startEpochMs: startEpochMs,
      durationSec: durationSec,
      distanceM: distanceM,
      caloriesKcal: caloriesKcal,
      points: points,
    );
  }

  Future<String> saveCompletedRun({
    String? deterministicWorkoutId,
    required String sportType,
    required int startEpochMs,
    required int durationSec,
    required double distanceM,
    required double caloriesKcal,
    required List<TrackedPoint> points,
  }) async {
    final workoutId = deterministicWorkoutId ??
        'run_${startEpochMs}_${DateTime.now().microsecondsSinceEpoch}';
    final polylineJson = GpsFilter.encodePolyline(points);

    await db.transaction(() async {
      await db.insertWorkout(
        WorkoutsCompanion(
          id: Value(workoutId),
          type: Value(sportType),
          startEpochMs: Value(startEpochMs),
          durationSec: Value(durationSec),
          distanceM: Value(distanceM),
          caloriesKcal: Value(caloriesKcal),
          polylineJson: Value(polylineJson),
        ),
      );

      // Avoid duplicate RoutePoints if called with same deterministic ID
      final existingPts = await db.getRoutePointsForWorkout(workoutId);
      if (points.isNotEmpty && existingPts.isEmpty) {
        await db.insertRoutePoints(
          points
              .map(
                (p) => RoutePointsCompanion(
                  workoutId: Value(workoutId),
                  lat: Value(p.lat),
                  lng: Value(p.lng),
                  altitudeM: Value(p.altitudeM),
                  accuracyM: Value(p.accuracyM),
                  speedMps: Value(p.speedMps),
                  timestampEpochMs: Value(p.timestampEpochMs),
                ),
              )
              .toList(),
        );
      }

      final todayKey = NutritionRepository.dateKeyFor(DateTime.now());
      final existing = await db.getSummaryForDate(todayKey);
      await db.insertOrUpdateSummary(
        DailySummariesCompanion(
          date: Value(todayKey),
          steps: Value(existing?.steps ?? 0),
          activeCalories:
              Value((existing?.activeCalories ?? 0) + caloriesKcal.round()),
          consumedCalories: Value(existing?.consumedCalories ?? 0),
          targetCalories: Value(existing?.targetCalories ?? 2200),
          waterMl: Value(existing?.waterMl ?? 0),
          lastSync: Value(DateTime.now()),
        ),
      );
    });

    await clearDraftCheckpoint();
    return workoutId;
  }
}
