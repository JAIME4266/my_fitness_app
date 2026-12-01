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
  final String? workoutId;
  final String sportType;
  final int startEpochMs;
  final int movingSeconds;
  final int elapsedSeconds;
  final int pausedSeconds;
  final double distanceM;
  final int currentSegmentIndex;
  final int rejectedPointsCount;
  final int outageCount;
  final List<TrackedPoint> points;

  const RunDraftCheckpoint({
    this.workoutId,
    required this.sportType,
    required this.startEpochMs,
    required this.movingSeconds,
    this.elapsedSeconds = 0,
    required this.pausedSeconds,
    required this.distanceM,
    this.currentSegmentIndex = 0,
    this.rejectedPointsCount = 0,
    this.outageCount = 0,
    required this.points,
  });

  Map<String, dynamic> toJson() => {
    if (workoutId != null) 'workoutId': workoutId,
    'sportType': sportType,
    'startEpochMs': startEpochMs,
    'movingSeconds': movingSeconds,
    'elapsedSeconds': elapsedSeconds,
    'pausedSeconds': pausedSeconds,
    'distanceM': distanceM,
    'currentSegmentIndex': currentSegmentIndex,
    'rejectedPointsCount': rejectedPointsCount,
    'outageCount': outageCount,
    'points': points.map((p) => p.toJson()).toList(),
  };

  factory RunDraftCheckpoint.fromJson(
    Map<String, dynamic> json,
  ) => RunDraftCheckpoint(
    workoutId: json['workoutId'] as String?,
    sportType: json['sportType'] as String? ?? 'Run',
    startEpochMs: (json['startEpochMs'] as num?)?.toInt() ?? 0,
    movingSeconds: (json['movingSeconds'] as num?)?.toInt() ?? 0,
    elapsedSeconds: (json['elapsedSeconds'] as num?)?.toInt() ?? 0,
    pausedSeconds: (json['pausedSeconds'] as num?)?.toInt() ?? 0,
    distanceM: (json['distanceM'] as num?)?.toDouble() ?? 0.0,
    currentSegmentIndex: (json['currentSegmentIndex'] as num?)?.toInt() ?? 0,
    rejectedPointsCount: (json['rejectedPointsCount'] as num?)?.toInt() ?? 0,
    outageCount: (json['outageCount'] as num?)?.toInt() ?? 0,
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

  /// Creates an in-progress `'recording'` workout row at session start so
  /// incremental route points and crash recovery are backed by Drift.
  Future<String> startRecordingSession({
    required String workoutId,
    required String sportType,
    required int startEpochMs,
  }) async {
    await db.insertWorkout(
      WorkoutsCompanion(
        id: Value(workoutId),
        type: Value(sportType),
        startEpochMs: Value(startEpochMs),
        durationSec: const Value(0),
        elapsedSec: const Value(0),
        distanceM: const Value(0.0),
        caloriesKcal: const Value(0.0),
        status: const Value('recording'),
      ),
    );
    return workoutId;
  }

  /// Appends a single accepted GPS point incrementally to Drift.
  Future<void> appendAcceptedRoutePoint({
    required String workoutId,
    required TrackedPoint point,
    required int segmentIndex,
  }) async {
    await db.insertSingleRoutePoint(
      RoutePointsCompanion(
        workoutId: Value(workoutId),
        lat: Value(point.lat),
        lng: Value(point.lng),
        altitudeM: Value(point.altitudeM),
        accuracyM: Value(point.accuracyM),
        speedMps: Value(point.speedMps),
        timestampEpochMs: Value(point.timestampEpochMs),
        segmentIndex: Value(segmentIndex),
      ),
    );
  }

  /// Periodically updates the in-progress `'recording'` workout summary in Drift.
  Future<void> syncRecordingSummary({
    required String workoutId,
    required int activeSec,
    required int elapsedSec,
    required double distanceM,
    required double caloriesKcal,
    double? avgAccuracyM,
    required int acceptedPointsCount,
    required int rejectedPointsCount,
    required int outageCount,
  }) async {
    await db.updateWorkoutFields(
      workoutId,
      WorkoutsCompanion(
        durationSec: Value(activeSec),
        elapsedSec: Value(elapsedSec),
        distanceM: Value(distanceM),
        caloriesKcal: Value(caloriesKcal),
        avgAccuracyM: Value(avgAccuracyM),
        acceptedPointsCount: Value(acceptedPointsCount),
        rejectedPointsCount: Value(rejectedPointsCount),
        outageCount: Value(outageCount),
      ),
    );
  }

  /// Checks Drift for an interrupted `'recording'` run first, then falls back
  /// to the legacy SharedPreferences checkpoint if present.
  Future<RunDraftCheckpoint?> loadInterruptedRun() async {
    final interrupted = await db.getInterruptedRecordingWorkouts();
    if (interrupted.isNotEmpty) {
      final row = interrupted.first;
      final dbPoints = await db.getRoutePointsForWorkout(row.id);
      if (dbPoints.isNotEmpty || row.durationSec > 0 || row.elapsedSec > 0) {
        final tracked = <TrackedPoint>[];
        var maxSeg = 0;
        for (var i = 0; i < dbPoints.length; i++) {
          final rp = dbPoints[i];
          if (rp.segmentIndex > maxSeg) maxSeg = rp.segmentIndex;
          final isBreak =
              i > 0 && rp.segmentIndex != dbPoints[i - 1].segmentIndex;
          tracked.add(
            TrackedPoint(
              lat: rp.lat,
              lng: rp.lng,
              altitudeM: rp.altitudeM,
              accuracyM: rp.accuracyM,
              speedMps: rp.speedMps,
              timestampEpochMs: rp.timestampEpochMs,
              isSegmentBreak: isBreak,
            ),
          );
        }
        return RunDraftCheckpoint(
          workoutId: row.id,
          sportType: row.type,
          startEpochMs: row.startEpochMs,
          movingSeconds: row.durationSec,
          elapsedSeconds: row.elapsedSec,
          pausedSeconds: (row.elapsedSec - row.durationSec).clamp(0, 86400),
          distanceM: row.distanceM,
          currentSegmentIndex: maxSeg,
          rejectedPointsCount: row.rejectedPointsCount,
          outageCount: row.outageCount,
          points: tracked,
        );
      }
    }
    return loadDraftCheckpoint();
  }

  /// Discards an interrupted recording row (and its route points) plus any draft.
  Future<void> discardInterruptedRun({String? workoutId}) async {
    if (workoutId != null) {
      final existing = await db.getWorkoutById(workoutId);
      if (existing != null && existing.status == 'recording') {
        await db.deleteWorkoutWithRoutes(workoutId);
      }
    }
    await clearDraftCheckpoint();
  }

  /// Validates and persists a completed GPS activity (Run / Walk / Cycle).
  /// Returns null if the session lacks meaningful GPS movement (< 2 points or < 10m),
  /// preventing misleading 0.00 km activities.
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
    if (points.length < 2 || distanceM < minValidGpsDistanceMeters) {
      await discardInterruptedRun(workoutId: deterministicWorkoutId);
      return null;
    }
    return saveCompletedRun(
      deterministicWorkoutId: deterministicWorkoutId,
      sportType: sportType,
      startEpochMs: startEpochMs,
      durationSec: durationSec,
      elapsedSec: elapsedSec,
      distanceM: distanceM,
      caloriesKcal: caloriesKcal,
      avgAccuracyM: avgAccuracyM,
      acceptedPointsCount: acceptedPointsCount,
      rejectedPointsCount: rejectedPointsCount,
      outageCount: outageCount,
      points: points,
    );
  }

  Future<String> saveCompletedRun({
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
    final workoutId =
        deterministicWorkoutId ??
        'run_${startEpochMs}_${DateTime.now().microsecondsSinceEpoch}';
    final polylineJson = GpsFilter.encodePolyline(points);

    await db.transaction(() async {
      final existingWorkout = await db.getWorkoutById(workoutId);
      final wasAlreadyCompleted = existingWorkout?.status == 'completed';

      await db.insertWorkout(
        WorkoutsCompanion(
          id: Value(workoutId),
          type: Value(sportType),
          startEpochMs: Value(startEpochMs),
          durationSec: Value(durationSec),
          elapsedSec: Value(elapsedSec ?? durationSec),
          distanceM: Value(distanceM),
          caloriesKcal: Value(caloriesKcal),
          polylineJson: Value(polylineJson),
          status: const Value('completed'),
          avgAccuracyM: Value(avgAccuracyM),
          acceptedPointsCount: Value(
            acceptedPointsCount > 0 ? acceptedPointsCount : points.length,
          ),
          rejectedPointsCount: Value(rejectedPointsCount),
          outageCount: Value(outageCount),
        ),
      );

      // Sync any missing RoutePoints by timestamp without duplicating incrementally saved points.
      final existingPts = await db.getRoutePointsForWorkout(workoutId);
      final existingTimestamps = existingPts
          .map((p) => p.timestampEpochMs)
          .toSet();
      if (points.isNotEmpty) {
        final companions = <RoutePointsCompanion>[];
        var seg = 0;
        for (var i = 0; i < points.length; i++) {
          final p = points[i];
          if (i > 0 && p.isSegmentBreak) seg++;
          if (existingTimestamps.contains(p.timestampEpochMs)) continue;
          companions.add(
            RoutePointsCompanion(
              workoutId: Value(workoutId),
              lat: Value(p.lat),
              lng: Value(p.lng),
              altitudeM: Value(p.altitudeM),
              accuracyM: Value(p.accuracyM),
              speedMps: Value(p.speedMps),
              timestampEpochMs: Value(p.timestampEpochMs),
              segmentIndex: Value(seg),
            ),
          );
        }
        if (companions.isNotEmpty) {
          await db.insertRoutePoints(companions);
        }
      }

      // Idempotency: only increment DailySummaries once when transitioning to completed.
      if (!wasAlreadyCompleted) {
        final todayKey = NutritionRepository.dateKeyFor(DateTime.now());
        final existing = await db.getSummaryForDate(todayKey);
        await db.insertOrUpdateSummary(
          DailySummariesCompanion(
            date: Value(todayKey),
            steps: Value(existing?.steps ?? 0),
            activeCalories: Value(
              (existing?.activeCalories ?? 0) + caloriesKcal.round(),
            ),
            consumedCalories: Value(existing?.consumedCalories ?? 0),
            targetCalories: Value(existing?.targetCalories ?? 2200),
            waterMl: Value(existing?.waterMl ?? 0),
            lastSync: Value(DateTime.now()),
          ),
        );
      }
    });

    await clearDraftCheckpoint();
    return workoutId;
  }
}
