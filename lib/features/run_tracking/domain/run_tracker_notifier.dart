import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../nutrition/data/nutrition_repository.dart';
import '../data/location_permission_service.dart';
import '../data/run_repository.dart';
import 'gps_filter.dart';
import 'run_metrics_engine.dart';

enum RunPhase {
  preRun,
  acquiringGps,
  active,
  signalLost,
  manuallyPaused,
  finishing,
  saved,
  permissionIssue,
}

enum GpsSignalStrength { unavailable, weak, moderate, strong }

class RunTrackerState {
  final RunPhase phase;
  final String sportType;
  final String statusMessage;
  final LocationReadiness? permissionIssue;
  final GpsSignalStrength signalStrength;
  final bool isSignalLost;
  final double? lastAccuracyMeters;
  final int startEpochMs;
  final int movingSeconds;
  final int elapsedSeconds;
  final double distanceM;
  final int? currentPaceSecPerKm;
  final int? averagePaceSecPerKm;
  final double caloriesKcal;
  final List<TrackedPoint> points;
  final int currentSegmentIndex;
  final int acceptedPointsCount;
  final int rejectedPointsCount;
  final int outageCount;
  final bool hasUnfinishedDraft;
  final String? lastSaveWarning;
  final String? savedWorkoutId;

  const RunTrackerState({
    this.phase = RunPhase.preRun,
    this.sportType = 'Run',
    this.statusMessage = 'Ready to track outdoor GPS route',
    this.permissionIssue,
    this.signalStrength = GpsSignalStrength.unavailable,
    this.isSignalLost = false,
    this.lastAccuracyMeters,
    this.startEpochMs = 0,
    this.movingSeconds = 0,
    this.elapsedSeconds = 0,
    this.distanceM = 0.0,
    this.currentPaceSecPerKm,
    this.averagePaceSecPerKm,
    this.caloriesKcal = 0.0,
    this.points = const [],
    this.currentSegmentIndex = 0,
    this.acceptedPointsCount = 0,
    this.rejectedPointsCount = 0,
    this.outageCount = 0,
    this.hasUnfinishedDraft = false,
    this.lastSaveWarning,
    this.savedWorkoutId,
  });

  bool get isSessionOpen =>
      phase == RunPhase.acquiringGps ||
      phase == RunPhase.active ||
      phase == RunPhase.signalLost ||
      phase == RunPhase.manuallyPaused ||
      phase == RunPhase.finishing;

  RunTrackerState copyWith({
    RunPhase? phase,
    String? sportType,
    String? statusMessage,
    LocationReadiness? permissionIssue,
    bool clearPermissionIssue = false,
    GpsSignalStrength? signalStrength,
    bool? isSignalLost,
    double? lastAccuracyMeters,
    int? startEpochMs,
    int? movingSeconds,
    int? elapsedSeconds,
    double? distanceM,
    int? currentPaceSecPerKm,
    bool clearCurrentPace = false,
    int? averagePaceSecPerKm,
    bool clearAveragePace = false,
    double? caloriesKcal,
    List<TrackedPoint>? points,
    int? currentSegmentIndex,
    int? acceptedPointsCount,
    int? rejectedPointsCount,
    int? outageCount,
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
      isSignalLost: isSignalLost ?? this.isSignalLost,
      lastAccuracyMeters: lastAccuracyMeters ?? this.lastAccuracyMeters,
      startEpochMs: startEpochMs ?? this.startEpochMs,
      movingSeconds: movingSeconds ?? this.movingSeconds,
      elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
      distanceM: distanceM ?? this.distanceM,
      currentPaceSecPerKm: clearCurrentPace
          ? null
          : (currentPaceSecPerKm ?? this.currentPaceSecPerKm),
      averagePaceSecPerKm: clearAveragePace
          ? null
          : (averagePaceSecPerKm ?? this.averagePaceSecPerKm),
      caloriesKcal: caloriesKcal ?? this.caloriesKcal,
      points: points ?? this.points,
      currentSegmentIndex: currentSegmentIndex ?? this.currentSegmentIndex,
      acceptedPointsCount: acceptedPointsCount ?? this.acceptedPointsCount,
      rejectedPointsCount: rejectedPointsCount ?? this.rejectedPointsCount,
      outageCount: outageCount ?? this.outageCount,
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
  static const int signalTimeoutMs = 15000;

  StreamSubscription<Position>? _posSub;
  Timer? _wallClockTicker;

  // Authoritative wall-clock anchors
  int _sessionStartWallMs = 0;
  int _accumulatedManualPausedMs = 0;
  int? _currentManualPauseStartWallMs;
  int _lastValidFixWallMs = 0;

  bool _needsSegmentBreak = false;
  TrackedPoint? _recoveryAnchor;
  String? _activeWorkoutId;
  bool _isStarting = false;
  bool _isSubscribing = false;
  bool _isFinishingLock = false;
  bool _disposed = false;

  @override
  RunTrackerState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _posSub?.cancel();
      _wallClockTicker?.cancel();
    });
    _checkDraftOnStartup();
    return const RunTrackerState();
  }

  Future<void> _checkDraftOnStartup() async {
    try {
      final draft = await ref.read(runRepositoryProvider).loadInterruptedRun();
      if (_disposed) return;
      if (draft != null &&
          (draft.points.isNotEmpty ||
              draft.movingSeconds > 0 ||
              draft.elapsedSeconds > 0) &&
          !state.isSessionOpen) {
        state = state.copyWith(hasUnfinishedDraft: true);
      }
    } catch (_) {}
  }

  void setSportType(String sportType) {
    if (state.isSessionOpen) return;
    state = state.copyWith(sportType: sportType);
  }

  Future<void> restoreDraftRun() async {
    final draft = await ref.read(runRepositoryProvider).loadInterruptedRun();
    if (draft == null || _disposed) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _activeWorkoutId = draft.workoutId ?? 'gps_${draft.startEpochMs}';
    _sessionStartWallMs = draft.startEpochMs;
    _accumulatedManualPausedMs =
        (nowMs - draft.startEpochMs) - (draft.movingSeconds * 1000);
    if (_accumulatedManualPausedMs < 0) _accumulatedManualPausedMs = 0;
    _currentManualPauseStartWallMs = nowMs;
    _needsSegmentBreak = true;

    final computedElapsed = RunMetricsEngine.computeElapsedSeconds(
      sessionStartWallMs: _sessionStartWallMs,
      nowWallMs: nowMs,
    );
    state = state.copyWith(
      sportType: draft.sportType,
      startEpochMs: draft.startEpochMs,
      movingSeconds: draft.movingSeconds,
      elapsedSeconds: computedElapsed > draft.elapsedSeconds
          ? computedElapsed
          : draft.elapsedSeconds,
      distanceM: draft.distanceM,
      points: draft.points,
      currentSegmentIndex: draft.currentSegmentIndex,
      acceptedPointsCount: draft.points.length,
      rejectedPointsCount: draft.rejectedPointsCount,
      outageCount: draft.outageCount,
      hasUnfinishedDraft: false,
      phase: RunPhase.manuallyPaused,
      statusMessage: 'Recovered paused route (${draft.points.length} pts)',
    );
  }

  Future<void> discardDraftRun() async {
    final repo = ref.read(runRepositoryProvider);
    final draft = await repo.loadInterruptedRun();
    await repo.discardInterruptedRun(workoutId: draft?.workoutId);
    if (_disposed) return;
    _activeWorkoutId = null;
    state = state.copyWith(hasUnfinishedDraft: false);
  }

  Future<void> startRun({int? nowOverrideMs}) async {
    if (state.isSessionOpen || _isStarting) return;
    _isStarting = true;

    try {
      final locService = ref.read(gpsLocationServiceProvider);
      final readiness = await locService.ensurePermissions();
      if (_disposed) return;
      if (readiness != LocationReadiness.ready) {
        state = state.copyWith(
          phase: RunPhase.permissionIssue,
          permissionIssue: readiness,
          statusMessage: _permissionMessage(readiness),
        );
        return;
      }

      final nowMs = nowOverrideMs ?? DateTime.now().millisecondsSinceEpoch;
      _activeWorkoutId = 'gps_$nowMs';
      _sessionStartWallMs = nowMs;
      _accumulatedManualPausedMs = 0;
      _currentManualPauseStartWallMs = null;
      _lastValidFixWallMs = nowMs;
      _needsSegmentBreak = false;
      _recoveryAnchor = null;
      _isFinishingLock = false;

      state = RunTrackerState(
        phase: RunPhase.acquiringGps,
        sportType: state.sportType,
        statusMessage: 'Acquiring GPS lock...',
        startEpochMs: nowMs,
        signalStrength: GpsSignalStrength.unavailable,
      );

      try {
        await ref
            .read(runRepositoryProvider)
            .startRecordingSession(
              workoutId: _activeWorkoutId!,
              sportType: state.sportType,
              startEpochMs: nowMs,
            );
      } catch (_) {}
      if (_disposed) return;

      _startTicker();
      await _subscribeToGpsStream(locService);
    } finally {
      _isStarting = false;
    }
  }

  /// Called when the app returns to foreground (e.g., screen unlock or app switch)
  /// to immediately resync wall-clock timers and ensure GPS/ticker listeners stay active.
  Future<void> onAppResumed({int? nowOverrideMs}) async {
    if (_disposed ||
        !state.isSessionOpen ||
        state.phase == RunPhase.finishing) {
      return;
    }
    tickAt(nowOverrideMs ?? DateTime.now().millisecondsSinceEpoch);
    if (_wallClockTicker == null) {
      _startTicker();
    }
    if (_posSub == null) {
      await _subscribeToGpsStream(ref.read(gpsLocationServiceProvider));
    }
  }

  Future<void> _subscribeToGpsStream(GpsLocationService locService) async {
    if (_isSubscribing || _disposed) return;
    _isSubscribing = true;
    try {
      await _posSub?.cancel();
      _posSub = null;
      if (_disposed) return;
      _posSub = locService.getPositionStream().listen(
        onPositionUpdate,
        onError: (e) {
          if (_disposed || !state.isSessionOpen) return;
          markSignalLost('GPS stream interrupted: $e');
        },
      );
    } finally {
      _isSubscribing = false;
    }
  }

  void _startTicker() {
    _wallClockTicker?.cancel();
    _wallClockTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      tickAt(DateTime.now().millisecondsSinceEpoch);
    });
  }

  /// Exposed for deterministic wall-clock testing without real-time delays.
  void tickAt(int nowMs) {
    if (!state.isSessionOpen || state.phase == RunPhase.finishing) return;

    final elapsedSec = RunMetricsEngine.computeElapsedSeconds(
      sessionStartWallMs: _sessionStartWallMs,
      nowWallMs: nowMs,
    );
    final activeSec = RunMetricsEngine.computeActiveSeconds(
      sessionStartWallMs: _sessionStartWallMs,
      nowWallMs: nowMs,
      accumulatedManualPausedMs: _accumulatedManualPausedMs,
      currentPauseStartWallMs: _currentManualPauseStartWallMs,
    );

    RunPhase nextPhase = state.phase;
    bool nextSignalLost = state.isSignalLost;
    int nextOutages = state.outageCount;
    String nextMsg = state.statusMessage;

    if (!state.isSignalLost &&
        (nowMs - _lastValidFixWallMs) > signalTimeoutMs &&
        (state.phase == RunPhase.active ||
            state.phase == RunPhase.manuallyPaused ||
            (state.phase == RunPhase.acquiringGps &&
                state.points.isNotEmpty))) {
      nextSignalLost = true;
      nextOutages += 1;
      _needsSegmentBreak = true;
      _recoveryAnchor = null;
      if (state.phase != RunPhase.manuallyPaused) {
        nextPhase = RunPhase.signalLost;
        nextMsg = 'GPS signal lost — active timer continues';
      }
    }

    final avgPace = RunMetricsEngine.computeAveragePaceSecPerKm(
      distanceMeters: state.distanceM,
      activeSeconds: activeSec,
    );
    final kcal = RunMetricsEngine.computeRunningCalories(
      distanceMeters: state.distanceM,
      activeSeconds: activeSec,
      weightKg: _currentWeightKg(),
    );

    state = state.copyWith(
      phase: nextPhase,
      isSignalLost: nextSignalLost,
      outageCount: nextOutages,
      statusMessage: nextMsg,
      elapsedSeconds: elapsedSec,
      movingSeconds: activeSec,
      averagePaceSecPerKm: avgPace,
      clearAveragePace: avgPace == null,
      clearCurrentPace: nextSignalLost || nextPhase == RunPhase.manuallyPaused,
      signalStrength: nextSignalLost
          ? GpsSignalStrength.unavailable
          : state.signalStrength,
      caloriesKcal: kcal,
    );
  }

  void markSignalLost([String? reason]) {
    if (!state.isSessionOpen || state.isSignalLost) return;
    _needsSegmentBreak = true;
    _recoveryAnchor = null;
    state = state.copyWith(
      phase: state.phase == RunPhase.manuallyPaused
          ? RunPhase.manuallyPaused
          : RunPhase.signalLost,
      isSignalLost: true,
      outageCount: state.outageCount + 1,
      signalStrength: GpsSignalStrength.unavailable,
      clearCurrentPace: true,
      statusMessage: reason ?? 'GPS signal lost — waiting for recovery',
    );
    _syncRecordingSummary();
  }

  /// Processes incoming GPS fixes (exposed for deterministic testing).
  void onPositionUpdate(Position pos, {int? nowOverrideMs}) {
    if (!state.isSessionOpen || state.phase == RunPhase.finishing) return;

    if (!GpsFilter.isValidCoordinate(
      lat: pos.latitude,
      lng: pos.longitude,
      accuracyM: pos.accuracy,
    )) {
      state = state.copyWith(
        rejectedPointsCount: state.rejectedPointsCount + 1,
      );
      return;
    }

    final nowMs = nowOverrideMs ?? DateTime.now().millisecondsSinceEpoch;
    // Ignore stale cached GPS fixes emitted from before this run started
    // (when timestamps are in the same wall-clock era as nowMs).
    final posTsMs = pos.timestamp.millisecondsSinceEpoch;
    if ((nowMs - posTsMs).abs() < 86400000 &&
        posTsMs < _sessionStartWallMs - 5000) {
      state = state.copyWith(
        rejectedPointsCount: state.rejectedPointsCount + 1,
      );
      return;
    }
    final signal = _classifySignal(pos.accuracy);
    final rawPoint = TrackedPoint(
      lat: pos.latitude,
      lng: pos.longitude,
      altitudeM: pos.altitude,
      accuracyM: pos.accuracy,
      speedMps: pos.speed,
      timestampEpochMs: pos.timestamp.millisecondsSinceEpoch,
    );

    // While manually paused: track GPS health only, never add distance or resume
    if (state.phase == RunPhase.manuallyPaused) {
      if (pos.accuracy <= GpsFilter.maxAccuracyMeters) {
        _lastValidFixWallMs = nowMs;
        state = state.copyWith(
          isSignalLost: false,
          signalStrength: signal,
          lastAccuracyMeters: pos.accuracy,
        );
      }
      return;
    }

    // Option A GPS Recovery: require 2 consecutive acceptable fixes before resuming distance
    if (state.isSignalLost || state.phase == RunPhase.signalLost) {
      if (_recoveryAnchor == null) {
        final anchorCheck = GpsFilter.evaluatePoint(
          previous: null,
          candidate: rawPoint,
          sportType: state.sportType,
        );
        if (anchorCheck.verdict == GpsFilterVerdict.accepted &&
            rawPoint.accuracyM <= GpsFilter.maxAccuracyMeters) {
          _recoveryAnchor = rawPoint.copyWith(isSegmentBreak: true);
          _lastValidFixWallMs = nowMs;
          state = state.copyWith(
            signalStrength: signal,
            lastAccuracyMeters: pos.accuracy,
            statusMessage: 'GPS recovering (1/2 fixes)...',
          );
        } else {
          state = state.copyWith(
            rejectedPointsCount: state.rejectedPointsCount + 1,
            signalStrength: GpsSignalStrength.weak,
            lastAccuracyMeters: pos.accuracy,
          );
        }
        return;
      }

      // Second consecutive recovery fix validated against _recoveryAnchor
      final secondCheck = GpsFilter.evaluatePoint(
        previous: _recoveryAnchor,
        candidate: rawPoint,
        sportType: state.sportType,
      );
      if (secondCheck.verdict == GpsFilterVerdict.rejectedLowAccuracy ||
          secondCheck.verdict == GpsFilterVerdict.rejectedUnrealisticSpike ||
          rawPoint.timestampEpochMs <= _recoveryAnchor!.timestampEpochMs) {
        _recoveryAnchor = null;
        state = state.copyWith(
          rejectedPointsCount: state.rejectedPointsCount + 1,
          signalStrength: GpsSignalStrength.weak,
          lastAccuracyMeters: pos.accuracy,
          statusMessage: 'GPS recovery interrupted — retrying...',
        );
        return;
      }

      // Recovery confirmed! Start new route segment without bridging the outage gap.
      _lastValidFixWallMs = nowMs;
      final segAnchor = _recoveryAnchor!;
      _recoveryAnchor = null;
      _needsSegmentBreak = false;

      final nextSegIdx = state.currentSegmentIndex + 1;
      final addedPoints = secondCheck.verdict == GpsFilterVerdict.accepted
          ? <TrackedPoint>[segAnchor, rawPoint]
          : <TrackedPoint>[segAnchor];
      final updatedPoints = [...state.points, ...addedPoints];
      final nextDist = state.distanceM + secondCheck.addedDistanceMeters;
      final activeSec = RunMetricsEngine.computeActiveSeconds(
        sessionStartWallMs: _sessionStartWallMs,
        nowWallMs: nowMs,
        accumulatedManualPausedMs: _accumulatedManualPausedMs,
      );
      final currPace = RunMetricsEngine.computeSmoothedCurrentPaceSecPerKm(
        allPoints: updatedPoints,
        isSignalLost: false,
        isManuallyPaused: false,
      );
      final avgPace = RunMetricsEngine.computeAveragePaceSecPerKm(
        distanceMeters: nextDist,
        activeSeconds: activeSec,
      );

      state = state.copyWith(
        phase: RunPhase.active,
        isSignalLost: false,
        currentSegmentIndex: nextSegIdx,
        points: updatedPoints,
        distanceM: nextDist,
        acceptedPointsCount: state.acceptedPointsCount + addedPoints.length,
        currentPaceSecPerKm: currPace,
        clearCurrentPace: currPace == null,
        averagePaceSecPerKm: avgPace,
        clearAveragePace: avgPace == null,
        movingSeconds: activeSec,
        signalStrength: signal,
        lastAccuracyMeters: pos.accuracy,
        statusMessage:
            'GPS Recovered (±${pos.accuracy.round()}m) • Segment ${nextSegIdx + 1}',
      );
      for (final pt in addedPoints) {
        _appendPointIncremental(pt, nextSegIdx);
      }
      _syncRecordingSummary();
      _persistCheckpoint();
      return;
    }

    // Normal acquisition / active tracking
    final prev = state.points.isNotEmpty ? state.points.last : null;
    final candidate = rawPoint.copyWith(isSegmentBreak: _needsSegmentBreak);
    final result = GpsFilter.evaluatePoint(
      previous: prev,
      candidate: candidate,
      sportType: state.sportType,
      isSegmentStart: _needsSegmentBreak,
    );

    switch (result.verdict) {
      case GpsFilterVerdict.accepted:
        _lastValidFixWallMs = nowMs;
        final wasSegmentStart = _needsSegmentBreak && state.points.isNotEmpty;
        _needsSegmentBreak = false;

        final updatedPoints = [...state.points, candidate];
        final nextDist = state.distanceM + result.addedDistanceMeters;
        final activeSec = RunMetricsEngine.computeActiveSeconds(
          sessionStartWallMs: _sessionStartWallMs,
          nowWallMs: nowMs,
          accumulatedManualPausedMs: _accumulatedManualPausedMs,
        );
        final currPace = RunMetricsEngine.computeSmoothedCurrentPaceSecPerKm(
          allPoints: updatedPoints,
          isSignalLost: false,
          isManuallyPaused: false,
        );
        final avgPace = RunMetricsEngine.computeAveragePaceSecPerKm(
          distanceMeters: nextDist,
          activeSeconds: activeSec,
        );
        final kcal = RunMetricsEngine.computeRunningCalories(
          distanceMeters: nextDist,
          activeSeconds: activeSec,
          weightKg: _currentWeightKg(),
        );

        final nextSegIdx = wasSegmentStart
            ? state.currentSegmentIndex + 1
            : state.currentSegmentIndex;
        state = state.copyWith(
          phase: RunPhase.active,
          isSignalLost: false,
          points: updatedPoints,
          distanceM: nextDist,
          currentSegmentIndex: nextSegIdx,
          acceptedPointsCount: state.acceptedPointsCount + 1,
          currentPaceSecPerKm: currPace,
          clearCurrentPace: currPace == null,
          averagePaceSecPerKm: avgPace,
          clearAveragePace: avgPace == null,
          movingSeconds: activeSec,
          caloriesKcal: kcal,
          signalStrength: signal,
          lastAccuracyMeters: pos.accuracy,
          statusMessage:
              'GPS Signal ${_signalLabel(signal)} (±${pos.accuracy.round()}m)',
        );

        _appendPointIncremental(candidate, nextSegIdx);
        if (updatedPoints.length % 3 == 0) {
          _syncRecordingSummary();
          _persistCheckpoint();
        }
        break;

      case GpsFilterVerdict.rejectedLowAccuracy:
        state = state.copyWith(
          rejectedPointsCount: state.rejectedPointsCount + 1,
          signalStrength: GpsSignalStrength.weak,
          lastAccuracyMeters: pos.accuracy,
          statusMessage: state.points.isEmpty
              ? 'Acquiring GPS (±${pos.accuracy.round()}m)...'
              : 'Weak GPS (±${pos.accuracy.round()}m) filtered',
        );
        break;

      case GpsFilterVerdict.rejectedMicroJitter:
        _lastValidFixWallMs = nowMs;
        state = state.copyWith(
          rejectedPointsCount: state.rejectedPointsCount + 1,
          signalStrength: signal,
          lastAccuracyMeters: pos.accuracy,
        );
        break;

      case GpsFilterVerdict.rejectedUnrealisticSpike:
        state = state.copyWith(
          rejectedPointsCount: state.rejectedPointsCount + 1,
        );
        break;
    }
  }

  void pauseManual({int? nowOverrideMs}) {
    if (!state.isSessionOpen ||
        state.phase == RunPhase.manuallyPaused ||
        state.phase == RunPhase.finishing) {
      return;
    }
    final nowMs = nowOverrideMs ?? DateTime.now().millisecondsSinceEpoch;
    _currentManualPauseStartWallMs = nowMs;
    _needsSegmentBreak = true;
    _recoveryAnchor = null;

    final activeSec = RunMetricsEngine.computeActiveSeconds(
      sessionStartWallMs: _sessionStartWallMs,
      nowWallMs: nowMs,
      accumulatedManualPausedMs: _accumulatedManualPausedMs,
      currentPauseStartWallMs: _currentManualPauseStartWallMs,
    );

    state = state.copyWith(
      phase: RunPhase.manuallyPaused,
      movingSeconds: activeSec,
      clearCurrentPace: true,
      statusMessage: 'Paused manually',
    );
    _syncRecordingSummary();
    _persistCheckpoint();
  }

  Future<void> resumeManual({int? nowOverrideMs}) async {
    if (state.phase != RunPhase.manuallyPaused) return;
    final nowMs = nowOverrideMs ?? DateTime.now().millisecondsSinceEpoch;
    if (_currentManualPauseStartWallMs != null &&
        nowMs > _currentManualPauseStartWallMs!) {
      _accumulatedManualPausedMs += (nowMs - _currentManualPauseStartWallMs!);
    }
    _currentManualPauseStartWallMs = null;
    _needsSegmentBreak = true;
    _recoveryAnchor = null;

    final nextPhase = state.isSignalLost
        ? RunPhase.signalLost
        : (state.points.isEmpty ? RunPhase.acquiringGps : RunPhase.active);

    state = state.copyWith(
      phase: nextPhase,
      statusMessage: state.isSignalLost
          ? 'Resumed — waiting for GPS recovery'
          : 'Reacquiring GPS fix...',
    );

    if (_posSub == null) {
      await _subscribeToGpsStream(ref.read(gpsLocationServiceProvider));
      _startTicker();
    }
  }

  Future<void> finishAndSave({int? nowOverrideMs}) async {
    if (!state.isSessionOpen || _isFinishingLock) return;
    _isFinishingLock = true;

    final nowMs = nowOverrideMs ?? DateTime.now().millisecondsSinceEpoch;
    final finalElapsedSec = RunMetricsEngine.computeElapsedSeconds(
      sessionStartWallMs: _sessionStartWallMs,
      nowWallMs: nowMs,
    );
    final finalActiveSec = RunMetricsEngine.computeActiveSeconds(
      sessionStartWallMs: _sessionStartWallMs,
      nowWallMs: nowMs,
      accumulatedManualPausedMs: _accumulatedManualPausedMs,
      currentPauseStartWallMs: _currentManualPauseStartWallMs,
    );

    await _posSub?.cancel();
    _posSub = null;
    _wallClockTicker?.cancel();
    _wallClockTicker = null;

    final finalKcal = RunMetricsEngine.computeRunningCalories(
      distanceMeters: state.distanceM,
      activeSeconds: finalActiveSec,
      weightKg: _currentWeightKg(),
    );

    state = state.copyWith(
      phase: RunPhase.finishing,
      elapsedSeconds: finalElapsedSec,
      movingSeconds: finalActiveSec,
      caloriesKcal: finalKcal,
      clearSaveWarning: true,
      clearSavedWorkoutId: true,
    );

    try {
      final repo = ref.read(runRepositoryProvider);
      final workoutId = _activeWorkoutId ?? 'gps_${state.startEpochMs}';
      final avgAcc = state.points.isEmpty
          ? null
          : state.points.fold<double>(0.0, (s, p) => s + p.accuracyM) /
                state.points.length;
      final savedId = await repo.saveCompletedGpsRun(
        deterministicWorkoutId: workoutId,
        sportType: state.sportType,
        startEpochMs: state.startEpochMs,
        durationSec: finalActiveSec,
        elapsedSec: finalElapsedSec,
        distanceM: state.distanceM,
        caloriesKcal: finalKcal,
        avgAccuracyM: avgAcc,
        acceptedPointsCount: state.acceptedPointsCount,
        rejectedPointsCount: state.rejectedPointsCount,
        outageCount: state.outageCount,
        points: List<TrackedPoint>.from(state.points),
      );

      if (savedId == null) {
        _activeWorkoutId = null;
        state = state.copyWith(
          phase: RunPhase.preRun,
          lastSaveWarning: 'No valid outdoor movement recorded (< 10m). Activity was not saved.',
          statusMessage: 'Ready to track outdoor GPS route',
          points: const [],
          distanceM: 0.0,
          movingSeconds: 0,
          elapsedSeconds: 0,
          caloriesKcal: 0.0,
          clearCurrentPace: true,
          clearAveragePace: true,
        );
      } else {
        _activeWorkoutId = null;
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
    _activeWorkoutId = null;
    state = RunTrackerState(sportType: state.sportType);
  }

  Future<void> openAppSettings() =>
      ref.read(gpsLocationServiceProvider).openAppSettings();

  Future<void> openLocationSettings() =>
      ref.read(gpsLocationServiceProvider).openLocationSettings();

  double _currentWeightKg() {
    final profile = ref.read(metabolicProfileStreamProvider).valueOrNull;
    return profile?.weightKg ?? 75.0;
  }

  void _appendPointIncremental(TrackedPoint point, int segmentIndex) {
    final workoutId = _activeWorkoutId;
    if (workoutId == null) return;
    unawaited(
      ref
          .read(runRepositoryProvider)
          .appendAcceptedRoutePoint(
            workoutId: workoutId,
            point: point,
            segmentIndex: segmentIndex,
          )
          .catchError((_) {}),
    );
  }

  void _syncRecordingSummary() {
    final workoutId = _activeWorkoutId;
    if (workoutId == null) return;
    final avgAcc = state.points.isEmpty
        ? null
        : state.points.fold<double>(0.0, (s, p) => s + p.accuracyM) /
              state.points.length;
    unawaited(
      ref
          .read(runRepositoryProvider)
          .syncRecordingSummary(
            workoutId: workoutId,
            activeSec: state.movingSeconds,
            elapsedSec: state.elapsedSeconds,
            distanceM: state.distanceM,
            caloriesKcal: state.caloriesKcal,
            avgAccuracyM: avgAcc,
            acceptedPointsCount: state.acceptedPointsCount,
            rejectedPointsCount: state.rejectedPointsCount,
            outageCount: state.outageCount,
          )
          .catchError((_) {}),
    );
  }

  void _persistCheckpoint() {
    ref
        .read(runRepositoryProvider)
        .saveDraftCheckpoint(
          RunDraftCheckpoint(
            workoutId: _activeWorkoutId,
            sportType: state.sportType,
            startEpochMs: state.startEpochMs,
            movingSeconds: state.movingSeconds,
            elapsedSeconds: state.elapsedSeconds,
            pausedSeconds: (state.elapsedSeconds - state.movingSeconds).clamp(
              0,
              86400,
            ),
            distanceM: state.distanceM,
            currentSegmentIndex: state.currentSegmentIndex,
            rejectedPointsCount: state.rejectedPointsCount,
            outageCount: state.outageCount,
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
