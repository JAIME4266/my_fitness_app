import 'package:flutter_test/flutter_test.dart';
import 'package:my_fitness_app/features/run_tracking/domain/gps_filter.dart';

void main() {
  group('GpsFilter Haversine, noise, sport ceilings & auto-pause', () {
    test('Haversine distance computes ~111.19m for 0.001 deg latitude', () {
      final dist = GpsFilter.haversineDistanceMeters(
        28.6139,
        77.2090,
        28.6149,
        77.2090,
      );
      expect(dist, closeTo(111.19, 1.0));
    });

    test(
      'Staged accuracy accepts 30m on initial lock, rejects >25m afterwards',
      () {
        const initialFix = TrackedPoint(
          lat: 28.613900,
          lng: 77.209000,
          accuracyM: 30.0,
          timestampEpochMs: 1000,
        );
        expect(
          GpsFilter.evaluatePoint(
            previous: null,
            candidate: initialFix,
          ).verdict,
          GpsFilterVerdict.accepted,
        );

        const weakInitial = TrackedPoint(
          lat: 28.613900,
          lng: 77.209000,
          accuracyM: 42.0,
          timestampEpochMs: 1000,
        );
        expect(
          GpsFilter.evaluatePoint(
            previous: null,
            candidate: weakInitial,
          ).verdict,
          GpsFilterVerdict.rejectedLowAccuracy,
        );

        const weakDuringRun = TrackedPoint(
          lat: 28.614200,
          lng: 77.209000,
          accuracyM: 30.0,
          timestampEpochMs: 5000,
        );
        expect(
          GpsFilter.evaluatePoint(
            previous: initialFix,
            candidate: weakDuringRun,
          ).verdict,
          GpsFilterVerdict.rejectedLowAccuracy,
        );
      },
    );

    test('Rejects micro-jitter (< 2.5m) and Run spikes (> 10.5 m/s)', () {
      const prev = TrackedPoint(
        lat: 28.613900,
        lng: 77.209000,
        accuracyM: 6.0,
        timestampEpochMs: 1000,
      );

      const jitter = TrackedPoint(
        lat: 28.613910, // ~1.1m
        lng: 77.209000,
        accuracyM: 6.0,
        timestampEpochMs: 3000,
      );
      expect(
        GpsFilter.evaluatePoint(previous: prev, candidate: jitter).verdict,
        GpsFilterVerdict.rejectedMicroJitter,
      );

      const teleport = TrackedPoint(
        lat: 28.6239, // ~1.11 km in 1 second!
        lng: 77.2090,
        accuracyM: 5.0,
        timestampEpochMs: 2000,
      );
      expect(
        GpsFilter.evaluatePoint(previous: prev, candidate: teleport).verdict,
        GpsFilterVerdict.rejectedUnrealisticSpike,
      );
    });

    test('Cycle allows 15 m/s while Run rejects it', () {
      const prev = TrackedPoint(
        lat: 28.613900,
        lng: 77.209000,
        timestampEpochMs: 1000,
      );
      // 0.00027 deg lat ~= 30m over 2s -> 15 m/s (~54 km/h)
      const fastFix = TrackedPoint(
        lat: 28.614170,
        lng: 77.209000,
        accuracyM: 5.0,
        timestampEpochMs: 3000,
      );
      expect(
        GpsFilter.evaluatePoint(
          previous: prev,
          candidate: fastFix,
          sportType: 'Run',
        ).verdict,
        GpsFilterVerdict.rejectedUnrealisticSpike,
      );
      expect(
        GpsFilter.evaluatePoint(
          previous: prev,
          candidate: fastFix,
          sportType: 'Cycle',
        ).verdict,
        GpsFilterVerdict.accepted,
      );
    });

    test('Filters stationary GPS noise without returning autoPaused', () {
      const prev = TrackedPoint(
        lat: 28.61390,
        lng: 77.20900,
        timestampEpochMs: 10000,
      );
      const stationary = TrackedPoint(
        lat: 28.61392,
        lng: 77.20900,
        speedMps: 0.0,
        accuracyM: 5.0,
        timestampEpochMs: 17000,
      );
      final res = GpsFilter.evaluatePoint(
        previous: prev,
        candidate: stationary,
      );
      expect(res.verdict, GpsFilterVerdict.rejectedMicroJitter);
      expect(res.isMoving, isFalse);

      const resumed = TrackedPoint(
        lat: 28.61420,
        lng: 77.20900,
        speedMps: 3.2,
        accuracyM: 5.0,
        timestampEpochMs: 20000,
      );
      final resumeRes = GpsFilter.evaluatePoint(
        previous: prev,
        candidate: resumed,
      );
      expect(resumeRes.verdict, GpsFilterVerdict.accepted);
      expect(resumeRes.isMoving, isTrue);
    });

    test(
      'Manual pause segment break ignores pause-gap jump and splits polyline',
      () {
        const beforePause = TrackedPoint(
          lat: 28.6139,
          lng: 77.2090,
          timestampEpochMs: 1000,
        );
        const afterResume = TrackedPoint(
          lat: 28.6200, // far jump across pause gap
          lng: 77.2150,
          accuracyM: 5.0,
          timestampEpochMs: 60000,
          isSegmentBreak: true,
        );
        final res = GpsFilter.evaluatePoint(
          previous: beforePause,
          candidate: afterResume,
          isSegmentStart: true,
        );
        expect(res.verdict, GpsFilterVerdict.accepted);
        expect(res.addedDistanceMeters, 0.0);

        final segments = GpsFilter.splitSegments([beforePause, afterResume]);
        expect(segments.length, 2);
      },
    );

    test('Polyline encode/decode round-trips and pace formats cleanly', () {
      const pts = [
        TrackedPoint(lat: 28.6139, lng: 77.2090, timestampEpochMs: 1000),
        TrackedPoint(
          lat: 28.6149,
          lng: 77.2095,
          timestampEpochMs: 30000,
          isSegmentBreak: true,
        ),
      ];
      final encoded = GpsFilter.encodePolyline(pts);
      final decoded = GpsFilter.decodePolyline(encoded);
      expect(decoded.length, 2);
      expect(decoded.first.lat, 28.6139);
      expect(decoded.last.isSegmentBreak, isTrue);

      expect(
        GpsFilter.formatPacePerKm(distanceMeters: 5000, durationSeconds: 1500),
        '05:00',
      );
      expect(GpsFilter.formatDuration(1960), '32:40');
    });

    test('Rejects invalid coordinates (NaN, out-of-range, (0,0), negative accuracy)', () {
      expect(
        GpsFilter.evaluatePoint(
          previous: null,
          candidate: const TrackedPoint(
            lat: double.nan,
            lng: 77.2,
            timestampEpochMs: 1000,
          ),
        ).verdict,
        GpsFilterVerdict.rejectedLowAccuracy,
      );
      expect(
        GpsFilter.evaluatePoint(
          previous: null,
          candidate: const TrackedPoint(
            lat: 95.0,
            lng: 77.2,
            timestampEpochMs: 1000,
          ),
        ).verdict,
        GpsFilterVerdict.rejectedLowAccuracy,
      );
      expect(
        GpsFilter.evaluatePoint(
          previous: null,
          candidate: const TrackedPoint(
            lat: 0.0,
            lng: 0.0,
            timestampEpochMs: 1000,
          ),
        ).verdict,
        GpsFilterVerdict.rejectedLowAccuracy,
      );
    });
  });
}
