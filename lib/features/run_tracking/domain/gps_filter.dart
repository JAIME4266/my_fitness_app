import 'dart:convert';
import 'dart:math' as math;

class TrackedPoint {
  final double lat;
  final double lng;
  final double altitudeM;
  final double accuracyM;
  final double speedMps;
  final int timestampEpochMs;
  final bool isSegmentBreak;

  const TrackedPoint({
    required this.lat,
    required this.lng,
    this.altitudeM = 0.0,
    this.accuracyM = 5.0,
    this.speedMps = 0.0,
    required this.timestampEpochMs,
    this.isSegmentBreak = false,
  });

  TrackedPoint copyWith({bool? isSegmentBreak}) => TrackedPoint(
        lat: lat,
        lng: lng,
        altitudeM: altitudeM,
        accuracyM: accuracyM,
        speedMps: speedMps,
        timestampEpochMs: timestampEpochMs,
        isSegmentBreak: isSegmentBreak ?? this.isSegmentBreak,
      );

  Map<String, dynamic> toJson() => {
        'lat': lat,
        'lng': lng,
        'alt': altitudeM,
        't': timestampEpochMs,
        if (isSegmentBreak) 'brk': true,
      };

  factory TrackedPoint.fromJson(Map<String, dynamic> json) => TrackedPoint(
        lat: (json['lat'] as num).toDouble(),
        lng: (json['lng'] as num).toDouble(),
        altitudeM: (json['alt'] as num?)?.toDouble() ?? 0.0,
        timestampEpochMs: (json['t'] as num?)?.toInt() ?? 0,
        isSegmentBreak: json['brk'] as bool? ?? false,
      );
}

enum GpsFilterVerdict {
  accepted,
  rejectedLowAccuracy,
  rejectedMicroJitter,
  rejectedUnrealisticSpike,
  autoPaused,
}

class GpsFilterResult {
  final GpsFilterVerdict verdict;
  final double addedDistanceMeters;
  final bool isMoving;
  final double effectiveSpeedMps;
  final int? nextLowSpeedSinceEpochMs;

  const GpsFilterResult({
    required this.verdict,
    this.addedDistanceMeters = 0.0,
    this.isMoving = true,
    this.effectiveSpeedMps = 0.0,
    this.nextLowSpeedSinceEpochMs,
  });
}

/// 5-stage GPS noise, Haversine distance, sport-specific spike & auto-pause filter.
class GpsFilter {
  static const double initialAcquisitionMaxAccuracyMeters = 35.0;
  static const double maxAccuracyMeters = 25.0;
  static const double minDisplacementMeters = 2.5;
  static const double maxRunningSpeedMps = 10.5; // ~37.8 km/h
  static const double maxWalkingSpeedMps = 4.5; // ~16.2 km/h
  static const double maxCyclingSpeedMps = 22.0; // ~79.2 km/h
  static const double autoPauseSpeedThresholdMps = 0.8;
  static const int autoPauseWindowMs = 6000;

  static double maxSpeedMpsForSport(String sportType) {
    switch (sportType.toLowerCase()) {
      case 'cycle':
        return maxCyclingSpeedMps;
      case 'walk':
        return maxWalkingSpeedMps;
      default:
        return maxRunningSpeedMps;
    }
  }

  static double haversineDistanceMeters(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    const earthRadiusM = 6371000.0;
    final dLat = _toRad(lat2 - lat1);
    final dLng = _toRad(lng2 - lng1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_toRad(lat1)) *
            math.cos(_toRad(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return earthRadiusM * c;
  }

  /// Evaluates a candidate GPS fix against [previous].
  ///
  /// - Uses a 35m staged threshold for initial lock (`previous == null`) and 25m afterwards.
  /// - When [isSegmentStart] is true (first point after manual resume), ignores straight-line
  ///   distance across the pause gap and starts a fresh route segment.
  static GpsFilterResult evaluatePoint({
    required TrackedPoint? previous,
    required TrackedPoint candidate,
    int? lowSpeedSinceEpochMs,
    String sportType = 'Run',
    bool isSegmentStart = false,
  }) {
    final accuracyLimit = previous == null
        ? initialAcquisitionMaxAccuracyMeters
        : maxAccuracyMeters;

    if (candidate.accuracyM > accuracyLimit) {
      return GpsFilterResult(
        verdict: GpsFilterVerdict.rejectedLowAccuracy,
        isMoving: false,
        nextLowSpeedSinceEpochMs: lowSpeedSinceEpochMs,
      );
    }

    if (previous == null || isSegmentStart) {
      return GpsFilterResult(
        verdict: GpsFilterVerdict.accepted,
        addedDistanceMeters: 0.0,
        isMoving: true,
        effectiveSpeedMps: candidate.speedMps > 0 ? candidate.speedMps : 0.0,
        nextLowSpeedSinceEpochMs: null,
      );
    }

    final dtMs = candidate.timestampEpochMs - previous.timestampEpochMs;
    if (dtMs <= 0) {
      return GpsFilterResult(
        verdict: GpsFilterVerdict.rejectedMicroJitter,
        isMoving: false,
        nextLowSpeedSinceEpochMs: lowSpeedSinceEpochMs,
      );
    }

    final distM = haversineDistanceMeters(
      previous.lat,
      previous.lng,
      candidate.lat,
      candidate.lng,
    );
    final derivedSpeedMps = distM / (dtMs / 1000.0);
    final maxAllowedSpeed = maxSpeedMpsForSport(sportType);

    if (derivedSpeedMps > maxAllowedSpeed) {
      return GpsFilterResult(
        verdict: GpsFilterVerdict.rejectedUnrealisticSpike,
        isMoving: true,
        nextLowSpeedSinceEpochMs: lowSpeedSinceEpochMs,
      );
    }

    final effectiveSpeed =
        candidate.speedMps > 0 ? candidate.speedMps : derivedSpeedMps;

    final int? nextLowSpeedMs = effectiveSpeed < autoPauseSpeedThresholdMps
        ? (lowSpeedSinceEpochMs ?? candidate.timestampEpochMs)
        : null;

    if (effectiveSpeed < autoPauseSpeedThresholdMps &&
        nextLowSpeedMs != null &&
        (candidate.timestampEpochMs - nextLowSpeedMs) >= autoPauseWindowMs) {
      return GpsFilterResult(
        verdict: GpsFilterVerdict.autoPaused,
        isMoving: false,
        effectiveSpeedMps: effectiveSpeed,
        nextLowSpeedSinceEpochMs: nextLowSpeedMs,
      );
    }

    if (distM < minDisplacementMeters) {
      return GpsFilterResult(
        verdict: GpsFilterVerdict.rejectedMicroJitter,
        isMoving: effectiveSpeed >= autoPauseSpeedThresholdMps,
        effectiveSpeedMps: effectiveSpeed,
        nextLowSpeedSinceEpochMs: nextLowSpeedMs,
      );
    }

    return GpsFilterResult(
      verdict: GpsFilterVerdict.accepted,
      addedDistanceMeters: distM,
      isMoving: true,
      effectiveSpeedMps: effectiveSpeed,
      nextLowSpeedSinceEpochMs: null,
    );
  }

  /// Splits flat points (marked with [TrackedPoint.isSegmentBreak]) into contiguous
  /// polyline segments so manual pauses do not draw straight lines across gaps.
  static List<List<TrackedPoint>> splitSegments(List<TrackedPoint> points) {
    if (points.isEmpty) return const [];
    final segments = <List<TrackedPoint>>[<TrackedPoint>[]];
    for (final p in points) {
      if (p.isSegmentBreak && segments.last.isNotEmpty) {
        segments.add(<TrackedPoint>[p]);
      } else {
        segments.last.add(p);
      }
    }
    return segments.where((s) => s.isNotEmpty).toList();
  }

  static String encodePolyline(List<TrackedPoint> points) {
    return jsonEncode(points.map((p) => p.toJson()).toList());
  }

  static List<TrackedPoint> decodePolyline(String? rawJson) {
    if (rawJson == null || rawJson.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(TrackedPoint.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static String formatPaceFromSpeedMps(double speedMps) {
    if (speedMps < 0.4) return '--:--';
    final secPerKm = (1000.0 / speedMps).round();
    if (secPerKm > 3599) return '--:--';
    final mins = secPerKm ~/ 60;
    final secs = secPerKm % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  static String formatPacePerKm({
    required double distanceMeters,
    required int durationSeconds,
  }) {
    if (distanceMeters < 10 || durationSeconds <= 0) return '--:--';
    final km = distanceMeters / 1000.0;
    final secPerKm = (durationSeconds / km).round();
    if (secPerKm > 3599) return '--:--';
    final mins = secPerKm ~/ 60;
    final secs = secPerKm % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  static String formatDuration(int totalSeconds) {
    final safe = totalSeconds < 0 ? 0 : totalSeconds;
    final hrs = safe ~/ 3600;
    final mins = (safe % 3600) ~/ 60;
    final secs = safe % 60;
    if (hrs > 0) {
      return '$hrs:${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
    }
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  static double _toRad(double deg) => deg * (math.pi / 180.0);
}
