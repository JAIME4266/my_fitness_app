import '../../nutrition/domain/nutrition_calculator.dart';
import 'gps_filter.dart';

class RunSplit {
  final int splitNumber;
  final double distanceMeters;
  final int durationSeconds;
  final int? paceSecPerKm;
  final bool isPartial;

  const RunSplit({
    required this.splitNumber,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.paceSecPerKm,
    required this.isPartial,
  });
}

/// Pure, deterministic metrics engine for Running sessions.
/// Uses wall-clock timestamps as the single source of truth.
class RunMetricsEngine {
  static const int defaultPaceWindowSeconds = 10;
  static const int minPaceWindowSeconds = 5;
  static const double minPaceWindowDistanceMeters = 15.0;
  static const double minAveragePaceDistanceMeters = 20.0;

  /// Total wall-clock seconds since the run started (includes manual pauses & GPS outages).
  static int computeElapsedSeconds({
    required int sessionStartWallMs,
    required int nowWallMs,
  }) {
    if (sessionStartWallMs <= 0 || nowWallMs <= sessionStartWallMs) return 0;
    return ((nowWallMs - sessionStartWallMs) / 1000).floor();
  }

  /// Active running seconds: elapsed time excluding manual pause durations.
  /// GPS outages remain included per Option A.
  static int computeActiveSeconds({
    required int sessionStartWallMs,
    required int nowWallMs,
    required int accumulatedManualPausedMs,
    int? currentPauseStartWallMs,
  }) {
    if (sessionStartWallMs <= 0 || nowWallMs <= sessionStartWallMs) return 0;
    final currentPauseMs =
        (currentPauseStartWallMs != null && nowWallMs > currentPauseStartWallMs)
        ? (nowWallMs - currentPauseStartWallMs)
        : 0;
    final activeMs =
        (nowWallMs - sessionStartWallMs) -
        accumulatedManualPausedMs -
        currentPauseMs;
    if (activeMs <= 0) return 0;
    return (activeMs / 1000).floor();
  }

  /// Computes smoothed current pace (sec/km) over a rolling window of recent
  /// accepted points within the current contiguous route segment.
  /// Returns null (`--:--`) when GPS is unavailable, manually paused, or
  /// insufficient reliable distance/time exists.
  static int? computeSmoothedCurrentPaceSecPerKm({
    required List<TrackedPoint> allPoints,
    required bool isSignalLost,
    required bool isManuallyPaused,
    int windowSeconds = defaultPaceWindowSeconds,
    int minWindowSec = minPaceWindowSeconds,
    double minWindowDistM = minPaceWindowDistanceMeters,
  }) {
    if (isSignalLost || isManuallyPaused || allPoints.length < 2) {
      return null;
    }

    final segments = GpsFilter.splitSegments(allPoints);
    if (segments.isEmpty) return null;
    final currentSeg = segments.last;
    if (currentSeg.length < 2) return null;

    final latest = currentSeg.last;
    final cutoffMs = latest.timestampEpochMs - (windowSeconds * 1000);

    // Collect points within the rolling window (at least 2 points if span >= minWindowSec)
    int startIdx = currentSeg.length - 1;
    while (startIdx > 0 &&
        currentSeg[startIdx - 1].timestampEpochMs >= cutoffMs) {
      startIdx--;
    }

    // If the window has < 2 points or span < minWindowSec, extend back by 1 point if still reasonable
    if (startIdx == currentSeg.length - 1 && currentSeg.length >= 2) {
      startIdx = currentSeg.length - 2;
    }

    double segDistM = 0.0;
    for (int i = startIdx + 1; i < currentSeg.length; i++) {
      segDistM += GpsFilter.haversineDistanceMeters(
        currentSeg[i - 1].lat,
        currentSeg[i - 1].lng,
        currentSeg[i].lat,
        currentSeg[i].lng,
      );
    }

    final spanMs =
        latest.timestampEpochMs - currentSeg[startIdx].timestampEpochMs;
    final spanSec = spanMs / 1000.0;

    if (spanSec < minWindowSec || segDistM < minWindowDistM) {
      return null;
    }

    final secPerKm = (spanSec / (segDistM / 1000.0)).round();
    if (secPerKm <= 0 || secPerKm > 3599) return null;
    return secPerKm;
  }

  /// Average pace = active running seconds divided by accepted distance (km).
  static int? computeAveragePaceSecPerKm({
    required double distanceMeters,
    required int activeSeconds,
    double minDistanceMeters = minAveragePaceDistanceMeters,
  }) {
    if (distanceMeters < minDistanceMeters || activeSeconds <= 0) {
      return null;
    }
    final secPerKm = (activeSeconds / (distanceMeters / 1000.0)).round();
    if (secPerKm <= 0 || secPerKm > 3599) return null;
    return secPerKm;
  }

  static String formatPace(int? secPerKm) {
    if (secPerKm == null || secPerKm <= 0 || secPerKm > 3599) return '--:--';
    final mins = secPerKm ~/ 60;
    final secs = secPerKm % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  static double computeRunningCalories({
    required double distanceMeters,
    required int activeSeconds,
    required double weightKg,
  }) {
    if (distanceMeters < 20.0 || activeSeconds <= 0) return 0.0;
    return NutritionCalculator.calculateNetMetBurn(
      met: 9.8,
      weightKg: weightKg,
      durationMinutes: activeSeconds / 60.0,
    );
  }

  /// Computes kilometre splits across contiguous route segments (never
  /// counting pause or outage gaps). Handles runs shorter than 1 km and
  /// partial final kilometre splits cleanly.
  static List<RunSplit> computeKilometreSplits(
    List<TrackedPoint> points, {
    double splitDistanceMeters = 1000.0,
  }) {
    if (points.length < 2 || splitDistanceMeters <= 0) return const [];

    final segments = GpsFilter.splitSegments(points);
    final splits = <RunSplit>[];
    var splitNumber = 1;
    var accDistM = 0.0;
    var accTimeMs = 0;

    for (final seg in segments) {
      if (seg.length < 2) continue;
      for (var i = 1; i < seg.length; i++) {
        final prev = seg[i - 1];
        final curr = seg[i];
        var stepDistM = GpsFilter.haversineDistanceMeters(
          prev.lat,
          prev.lng,
          curr.lat,
          curr.lng,
        );
        var stepTimeMs = curr.timestampEpochMs - prev.timestampEpochMs;
        if (stepTimeMs < 0) stepTimeMs = 0;
        if (stepDistM <= 0) {
          accTimeMs += stepTimeMs;
          continue;
        }

        while (accDistM + stepDistM >= splitDistanceMeters) {
          final neededDistM = splitDistanceMeters - accDistM;
          final fraction = (neededDistM / stepDistM).clamp(0.0, 1.0);
          final consumedTimeMs = (stepTimeMs * fraction).round();
          final splitTimeSec = ((accTimeMs + consumedTimeMs) / 1000.0).round();

          splits.add(
            RunSplit(
              splitNumber: splitNumber++,
              distanceMeters: splitDistanceMeters,
              durationSeconds: splitTimeSec,
              paceSecPerKm: computeAveragePaceSecPerKm(
                distanceMeters: splitDistanceMeters,
                activeSeconds: splitTimeSec,
              ),
              isPartial: false,
            ),
          );

          stepDistM -= neededDistM;
          stepTimeMs -= consumedTimeMs;
          accDistM = 0.0;
          accTimeMs = 0;
        }

        accDistM += stepDistM;
        accTimeMs += stepTimeMs;
      }
    }

    if (accDistM >= 10.0) {
      final partialSec = (accTimeMs / 1000.0).round();
      splits.add(
        RunSplit(
          splitNumber: splitNumber,
          distanceMeters: accDistM,
          durationSeconds: partialSec,
          paceSecPerKm: computeAveragePaceSecPerKm(
            distanceMeters: accDistM,
            activeSeconds: partialSec,
          ),
          isPartial: true,
        ),
      );
    }

    return splits;
  }

  /// Returns the fastest reliable pace (minimum sec/km) across full splits,
  /// or null if no full kilometre split exists (to avoid misleading short-burst paces).
  static int? computeFastestSplitPaceSecPerKm(List<RunSplit> splits) {
    int? best;
    for (final s in splits) {
      if (s.isPartial || s.paceSecPerKm == null) continue;
      if (best == null || s.paceSecPerKm! < best) {
        best = s.paceSecPerKm;
      }
    }
    return best;
  }
}
