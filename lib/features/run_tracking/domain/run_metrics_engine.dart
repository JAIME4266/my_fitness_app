import '../../nutrition/domain/nutrition_calculator.dart';
import 'gps_filter.dart';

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
}
