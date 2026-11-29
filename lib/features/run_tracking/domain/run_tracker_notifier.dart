import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import '../../nutrition/data/nutrition_repository.dart';
import '../../nutrition/domain/nutrition_calculator.dart';
import '../data/location_permission_service.dart';
import '../data/run_repository.dart';
import 'gps_filter.dart';

enum RunPhase {
  preRun,
  acquiringGps,
  active,
  manuallyPaused,
  autoPaused,
  signalLost,
  finishing,
  saved,
  permissionIssue,
}

enum GpsSignalStrength {
  unavailable,
  weak,
  moderate,
  strong,
}

class RunTrackerState {
  final RunPhase phase;
  final String sportType;
  final String statusMessage;
  final LocationReadiness? permissionIssue;
  final GpsSignalStrength signalStrength;
  final double? lastAccuracyMeters;
  final int startEpochMs;
  final int movingSeconds;
  final int elapsedSeconds;
  final double distanceM;
  final double currentSpeedMps;
  final double caloriesKcal;
  final List<TrackedPoint> points;
  final bool hasUnfinishedDraft;
  final String? lastSaveWarning;
  final String? savedWorkoutId;

  const RunTrackerState({
    this.phase = RunPhase.preRun,
    this.sportType = 'Run',
    this.statusMessage = 'Ready to track outdoor GPS route',
    this.permissionIssue,
    this.signalStrength = GpsSignalStrength.unavailable,
    this.lastAccuracyMeters,
    this.startEpochMs = 0,
    this.movingSeconds = 0,
    this.elapsedSeconds = 0,
    this.distanceM = 0.0,
    this.currentSpeedMps = 0.0,
    this.caloriesKcal = 0.0,
    this.points = const [],
    this.hasUnfinishedDraft = false,
    this.lastSaveWarning,
    this.savedWorkoutId,
  });

  bool get isSessionOpen =>
      phase == RunPhase.acquiringGps ||
      phase == RunPhase.active ||
      phase == RunPhase.manuallyPaused ||
      phase == RunPhase.autoPaused ||
      phase == RunPhase.signalLost ||
      phase == RunPhase.finishing;

  RunTrackerState copyWith({
    RunPhase? phase,
    String? sportType,
    String? statusMessage,
    LocationReadiness? permissionIssue,
    bool clearPermissionIssue = false,
    GpsSignalStrength? signalStrength,
    double? lastAccuracyMeters,
    int? startEpochMs,
    int? movingSeconds,
    int? elapsedSeconds,
    double? distanceM,
    double? currentSpeedMps,
    double? caloriesKcal,
    List<TrackedPoint>? points,
    bool? hasUnfinishedDraft,
    String? lastSaveWarning,
    bool clearSaveWarning = false,
    String? savedWorkoutId,
    bool clearSavedWorkoutId = false,
  }) {
    return RunTrackerState(
      phase: phase ?? this.phase,
      sportType: sportType ?? this.sportType,
      statusMessage: statusMessage ?? this.statusMessage,
      permissionIssue: clearPermissionIssue
          ? null
          : (permissionIssue ?? this.permissionIssue),
      signalStrength: signalStrength ?? this.signalStrength,
      lastAccuracyMeters: lastAccuracyMeters ?? this.lastAccuracyMeters,
      startEpochMs: startEpochMs ?? this.startEpochMs,
      movingSeconds: movingSeconds ?? this.movingSeconds,
      elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
      distanceM: distanceM ?? this.distanceM,
      currentSpeedMps: currentSpeedMps ?? this.currentSpeedMps,
      caloriesKcal: caloriesKcal ?? this.caloriesKcal,
      points: points ?? this.points,
      hasUnfinishedDraft: hasUnfinishedDraft ?? this.hasUnfinishedDraft,
      lastSaveWarning: clearSaveWarning
          ? null
          : (lastSaveWarning ?? this.lastSaveWarning),
      savedWorkoutId: clearSavedWorkoutId
          ? null
          : (savedWorkoutId ?? this.savedWorkoutId),
    );
  }
}

final gpsLocationServiceProvider = Provider<GpsLocationService>((ref) {
  return GeolocatorGpsService();
});

final runTrackerProvider =
    NotifierProvider<RunTrackerNotifier, RunTrackerState>(
  RunTrackerNotifier.new,
);

class RunTrackerNotifier extends Notifier<RunTrackerState> {
  StreamSubscription<Position>? _posSub;
  Timer? _wallClockTicker;

  // Wall-clock tracking internals to avoid Timer drift and separate GPS lock vs movement
  int _sessionWallStartMs = 0;
  int _movingAnchorMs = 0;
  int _accumulatedMovingMs = 0;
  int? _lowSpeedSinceMs;
  bool _needsSegmentBreak = false;
  bool _isFinishingLock = false;
  int _lastValidFixWallMs = 0;

  @override
  RunTrackerState build() {
    ref.onDispose(() {
      _posSub?.cancel();
      _wallClockTicker?.cancel();
    });
    _checkDraftOnStartup();
    return const RunTrackerState();
  }

  Future<void> _checkDraftOnStartup() async {
    final draft = await ref.read(runRepositoryProvider).loadDraftCheckpoint();
    if (draft != null && draft.points.isNotEmpty && !state.isSessionOpen) {
      state = state.copyWith(hasUnfinishedDraft: true);
    }
  }

  void setSportType(String sportType) {
    if (state.isSessionOpen) return;
    state = state.copyWith(sportType: sportType);
  }

  Future<void> restoreDraftRun() async {
    final draft = await ref.read(runRepositoryProvider).loadDraftCheckpoint();
    if (draft == null) return;
    state = state.copyWith(
      sportType: draft.sportType,
      startEpochMs: draft.startEpochMs,
      movingSeconds: draft.movingSeconds,
      distanceM: draft.distanceM,
      points: draft.points,
      hasUnfinishedDraft: false,
      phase: RunPhase.manuallyPaused,
      statusMessage: 'Recovered paused route (${draft.points.length} pts)',
    );
    _accumulatedMovingMs = draft.movingSeconds * 1000;
    _sessionWallStartMs = draft.startEpochMs;
    _needsSegmentBreak = true;
  }

  Future<void> discardDraftRun() async {
    await ref.read(runRepositoryProvider).clearDraftCheckpoint();
    state = state.copyWith(hasUnfinishedDraft: false);
  }

  Future<void> startRun() async {
    if (state.isSessionOpen) return;

    final locService = ref.read(gpsLocationServiceProvider);
    final readiness = await locService.ensurePermissions();
    if (readiness != LocationReadiness.ready) {
      state = state.copyWith(
        phase: RunPhase.permissionIssue,
        permissionIssue: readiness,
        statusMessage: _permissionMessage(readiness),
      );
      return;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _sessionWallStartMs = nowMs;
    _movingAnchorMs = 0;
    _accumulatedMovingMs = 0;
    _lowSpeedSinceMs = null;
    _needsSegmentBreak = false;
    _isFinishingLock = false;
    _lastValidFixWallMs = nowMs;

    state = RunTrackerState(
      phase: RunPhase.acquiringGps,
      sportType: state.sportType,
      statusMessage: 'Acquiring GPS lock...',
      startEpochMs: nowMs,
      signalStrength: GpsSignalStrength.unavailable,
    );

    _startTicker();
    await _subscribeToGpsStream(locService);
  }

  Future<void> _subscribeToGpsStream(GpsLocationService locService) async {
    await _posSub?.cancel();
    _posSub = locService.getPositionStream().listen(
      onPositionUpdate,
      onError: (e) {
        if (!state.isSessionOpen) return;
        state = state.copyWith(
          phase: RunPhase.signalLost,
          signalStrength: GpsSignalStrength.unavailable,
          statusMessage: 'GPS signal lost: $e',
        );
      },
    );
  }

  void _startTicker() {
    _wallClockTicker?.cancel();
    _wallClockTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!state.isSessionOpen || state.phase == RunPhase.finishing) return;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final elapsedSec = ((nowMs - _sessionWallStartMs) / 1000).floor();

      int movingMs = _accumulatedMovingMs;
      if (state.phase == RunPhase.active && _movingAnchorMs > 0) {
        movingMs += (nowMs - _movingAnchorMs);
      }
      final movingSec = (movingMs / 1000).floor();

      // Detect stale GPS signal (> 15s without any GPS position event while active)
      RunPhase nextPhase = state.phase;
      String nextMsg = state.statusMessage;
      if (state.phase == RunPhase.active &&
          (nowMs - _lastValidFixWallMs) > 15000 &&
          state.points.isNotEmpty) {
        nextPhase = RunPhase.signalLost;
        nextMsg = 'GPS signal interrupted — waiting for satellite lock';
      }

      final kcal = _computeCalories(
        sportType: state.sportType,
        distanceM: state.distanceM,
        movingSeconds: movingSec,
      );

      state = state.copyWith(
        phase: nextPhase,
        statusMessage: nextMsg,
        elapsedSeconds: elapsedSec,
        movingSeconds: movingSec,
        caloriesKcal: kcal,
      );
    });
  }

  /// Processes incoming GPS fixes (also exposed for deterministic widget testing).
  void onPositionUpdate(Position pos) {
    if (!state.isSessionOpen ||
        state.phase == RunPhase.manuallyPaused ||
        state.phase == RunPhase.finishing) {
      return;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _lastValidFixWallMs = nowMs;

    final signal = _classifySignal(pos.accuracy);
    final candidate = TrackedPoint(
      lat: pos.latitude,
      lng: pos.longitude,
      altitudeM: pos.altitude,
      accuracyM: pos.accuracy,
      speedMps: pos.speed,
      timestampEpochMs: pos.timestamp.millisecondsSinceEpoch,
      isSegmentBreak: _needsSegmentBreak,
    );

    final prev = state.points.isNotEmpty ? state.points.last : null;
    final result = GpsFilter.evaluatePoint(
      previous: prev,
      candidate: candidate,
      lowSpeedSinceEpochMs: _lowSpeedSinceMs,
      sportType: state.sportType,
      isSegmentStart: _needsSegmentBreak,
    );

    _lowSpeedSinceMs = result.nextLowSpeedSinceEpochMs;

    switch (result.verdict) {
      case GpsFilterVerdict.accepted:
        _needsSegmentBreak = false;
        final updatedPoints = [...state.points, candidate];
        final nextDist = state.distanceM + result.addedDistanceMeters;

        // Resume moving clock on first accepted point (initial lock or after auto-pause)
        if (state.phase != RunPhase.active || _movingAnchorMs == 0) {
          _movingAnchorMs = nowMs;
        }
        final movingSec = _currentMovingSeconds(nowMs);
        final kcal = _computeCalories(
          sportType: state.sportType,
          distanceM: nextDist,
          movingSeconds: movingSec,
        );

        state = state.copyWith(
          phase: RunPhase.active,
          points: updatedPoints,
          distanceM: nextDist,
          currentSpeedMps: result.effectiveSpeedMps,
          movingSeconds: movingSec,
          caloriesKcal: kcal,
          signalStrength: signal,
          lastAccuracyMeters: pos.accuracy,
          statusMessage:
              'GPS Signal ${_signalLabel(signal)} (±${pos.accuracy.round()}m)',
        );

        if (updatedPoints.length % 3 == 0) {
          _persistCheckpoint();
        }
        break;

      case GpsFilterVerdict.autoPaused:
        _freezeMovingClock(nowMs);
        state = state.copyWith(
          phase: RunPhase.autoPaused,
          currentSpeedMps: 0.0,
          signalStrength: signal,
          lastAccuracyMeters: pos.accuracy,
          statusMessage: 'Auto-paused (stationary)',
        );
        _persistCheckpoint();
        break;

      case GpsFilterVerdict.rejectedLowAccuracy:
        state = state.copyWith(
          signalStrength: GpsSignalStrength.weak,
          lastAccuracyMeters: pos.accuracy,
          statusMessage: state.points.isEmpty
              ? 'Acquiring GPS (±${pos.accuracy.round()}m)...'
              : 'Weak GPS (±${pos.accuracy.round()}m) filtered',
        );
        break;

      case GpsFilterVerdict.rejectedMicroJitter:
        state = state.copyWith(
          currentSpeedMps: result.effectiveSpeedMps,
          signalStrength: signal,
          lastAccuracyMeters: pos.accuracy,
        );
        break;

      case GpsFilterVerdict.rejectedUnrealisticSpike:
        break;
    }
  }

  void pauseManual() {
    if (!state.isSessionOpen ||
        state.phase == RunPhase.manuallyPaused ||
        state.phase == RunPhase.finishing) {
      return;
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _freezeMovingClock(nowMs);
    _lowSpeedSinceMs = null;
    _needsSegmentBreak = true;

    state = state.copyWith(
      phase: RunPhase.manuallyPaused,
      currentSpeedMps: 0.0,
      statusMessage: 'Paused manually',
    );
    _persistCheckpoint();
  }

  Future<void> resumeManual() async {
    if (state.phase != RunPhase.manuallyPaused) return;
    _lowSpeedSinceMs = null;
    _needsSegmentBreak = true;
    _movingAnchorMs = 0; // wait for fresh GPS fix before counting moving seconds

    state = state.copyWith(
      phase: state.points.isEmpty ? RunPhase.acquiringGps : RunPhase.active,
      statusMessage: 'Reacquiring GPS fix...',
    );

    if (_posSub == null) {
      await _subscribeToGpsStream(ref.read(gpsLocationServiceProvider));
      _startTicker();
    }
  }

  /// Finishes and saves the GPS session safely.
  /// Guarded against repeated taps (`_isFinishingLock`) and rejects invalid 0-distance sessions.
  Future<void> finishAndSave() async {
    if (!state.isSessionOpen || _isFinishingLock) return;
    _isFinishingLock = true;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _freezeMovingClock(nowMs);
    await _posSub?.cancel();
    _posSub = null;
    _wallClockTicker?.cancel();
    _wallClockTicker = null;

    final finalMovingSec = (_accumulatedMovingMs / 1000).floor();
    final finalKcal = _computeCalories(
      sportType: state.sportType,
      distanceM: state.distanceM,
      movingSeconds: finalMovingSec,
    );

    state = state.copyWith(
      phase: RunPhase.finishing,
      movingSeconds: finalMovingSec,
      caloriesKcal: finalKcal,
      clearSaveWarning: true,
      clearSavedWorkoutId: true,
    );

    try {
      final repo = ref.read(runRepositoryProvider);
      final savedId = await repo.saveCompletedGpsRun(
        deterministicWorkoutId: 'gps_${state.startEpochMs}',
        sportType: state.sportType,
        startEpochMs: state.startEpochMs,
        durationSec: finalMovingSec,
        distanceM: state.distanceM,
        caloriesKcal: finalKcal,
        points: List<TrackedPoint>.from(state.points),
      );

      if (savedId == null) {
        await repo.clearDraftCheckpoint();
        state = state.copyWith(
          phase: RunPhase.preRun,
          lastSaveWarning:
              'No valid outdoor movement recorded (< 10m). Activity was not saved.',
          statusMessage: 'Ready to track outdoor GPS route',
          points: const [],
          distanceM: 0.0,
          movingSeconds: 0,
          elapsedSeconds: 0,
          caloriesKcal: 0.0,
        );
      } else {
        state = state.copyWith(
          phase: RunPhase.saved,
          savedWorkoutId: savedId,
          statusMessage: 'Workout saved cleanly!',
        );
      }
    } catch (e) {
      state = state.copyWith(
        phase: RunPhase.manuallyPaused,
        lastSaveWarning: 'Could not save workout: $e',
        statusMessage: 'Save failed — retry when ready',
      );
    } finally {
      _isFinishingLock = false;
    }
  }

  void resetToPreRun() {
    state = RunTrackerState(sportType: state.sportType);
  }

  Future<void> openAppSettings() =>
      ref.read(gpsLocationServiceProvider).openAppSettings();

  Future<void> openLocationSettings() =>
      ref.read(gpsLocationServiceProvider).openLocationSettings();

  void _freezeMovingClock(int nowMs) {
    if (_movingAnchorMs > 0) {
      _accumulatedMovingMs += (nowMs - _movingAnchorMs).clamp(0, 86400000);
      _movingAnchorMs = 0;
    }
  }

  int _currentMovingSeconds(int nowMs) {
    final activeMs = _movingAnchorMs > 0 ? (nowMs - _movingAnchorMs) : 0;
    return ((_accumulatedMovingMs + activeMs) / 1000).floor();
  }

  double _computeCalories({
    required String sportType,
    required double distanceM,
    required int movingSeconds,
  }) {
    if (distanceM < 20.0 || movingSeconds <= 0) return 0.0;
    final profile = ref.read(metabolicProfileStreamProvider).valueOrNull;
    final weightKg = profile?.weightKg ?? 75.0;
    final met = sportType == 'Cycle'
        ? 7.5
        : (sportType == 'Walk' ? 3.8 : 9.8);
    return NutritionCalculator.calculateNetMetBurn(
      met: met,
      weightKg: weightKg,
      durationMinutes: movingSeconds / 60.0,
    );
  }

  void _persistCheckpoint() {
    ref.read(runRepositoryProvider).saveDraftCheckpoint(
          RunDraftCheckpoint(
            sportType: state.sportType,
            startEpochMs: state.startEpochMs,
            movingSeconds: state.movingSeconds,
            pausedSeconds:
                (state.elapsedSeconds - state.movingSeconds).clamp(0, 86400),
            distanceM: state.distanceM,
            points: state.points,
          ),
        );
  }

  static GpsSignalStrength _classifySignal(double accuracyM) {
    if (accuracyM <= 12.0) return GpsSignalStrength.strong;
    if (accuracyM <= 25.0) return GpsSignalStrength.moderate;
    return GpsSignalStrength.weak;
  }

  static String _signalLabel(GpsSignalStrength s) {
    switch (s) {
      case GpsSignalStrength.strong:
        return 'STRONG';
      case GpsSignalStrength.moderate:
        return 'MODERATE';
      case GpsSignalStrength.weak:
        return 'WEAK';
      case GpsSignalStrength.unavailable:
        return 'SEARCHING';
    }
  }

  static String _permissionMessage(LocationReadiness r) {
    switch (r) {
      case LocationReadiness.gpsDisabled:
        return 'GPS / Location services are turned off.';
      case LocationReadiness.permissionDenied:
        return 'Location permission denied. Allow location to track runs.';
      case LocationReadiness.permissionDeniedForever:
        return 'Location permanently denied. Open App Settings to enable.';
      case LocationReadiness.ready:
        return 'GPS Ready';
    }
  }
}
