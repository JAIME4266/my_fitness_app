import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../workouts/theme/training_theme.dart';
import '../data/location_permission_service.dart';
import '../domain/gps_filter.dart';
import '../domain/run_metrics_engine.dart';
import '../domain/run_tracker_notifier.dart';
import 'route_map_widget.dart';
import 'run_history_and_analytics_screen.dart';
import 'run_summary_view.dart';

class RunTrackerScreen extends ConsumerStatefulWidget {
  final TileProvider? tileProvider;

  const RunTrackerScreen({super.key, this.tileProvider});

  @override
  ConsumerState<RunTrackerScreen> createState() => _RunTrackerScreenState();
}

class _RunTrackerScreenState extends ConsumerState<RunTrackerScreen>
    with WidgetsBindingObserver {
  int _activeTab = 0; // 0 = MAP TRACK, 1 = DATA PANEL

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(runTrackerProvider.notifier).onAppResumed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(runTrackerProvider);
    final notifier = ref.read(runTrackerProvider.notifier);

    final km = (state.distanceM / 1000.0).toStringAsFixed(2);
    final currentPace = RunMetricsEngine.formatPace(state.currentPaceSecPerKm);
    final avgPace = RunMetricsEngine.formatPace(state.averagePaceSecPerKm);
    final movingDur = GpsFilter.formatDuration(state.movingSeconds);
    final elapsedDur = GpsFilter.formatDuration(state.elapsedSeconds);

    return Scaffold(
      backgroundColor: TrainingTheme.bg,
      body: SafeArea(
        child: Column(
          children: [
            // Simple Running Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'GPS RUN TRACKER',
                          style: TextStyle(
                            color: TrainingTheme.textSecondary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Icon(
                              Icons.satellite_alt,
                              size: 13,
                              color: _signalColor(state.signalStrength),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                _headerSignalLabel(state),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _signalColor(state.signalStrength),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (!state.isSessionOpen)
                    IconButton(
                      tooltip: 'GPS History & Analytics',
                      icon: const Icon(
                        Icons.bar_chart_rounded,
                        color: TrainingTheme.textPrimary,
                      ),
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                const RunHistoryAndAnalyticsScreen(),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),

            // MAP TRACK / DATA PANEL switcher
            Row(
              children: [
                _tabButton('MAP TRACK', 0),
                _tabButton('DATA PANEL', 1),
              ],
            ),

            // Alerts: Draft checkpoint / Permission issue / Empty GPS warning
            if (state.hasUnfinishedDraft && !state.isSessionOpen)
              _banner(
                icon: Icons.restore,
                color: TrainingTheme.lime,
                message: 'Unfinished GPS session found.',
                actionLabel: 'Recover',
                onAction: notifier.restoreDraftRun,
                secondaryLabel: 'Discard',
                onSecondary: notifier.discardDraftRun,
              ),
            if (state.phase == RunPhase.permissionIssue)
              _banner(
                icon: Icons.location_off,
                color: TrainingTheme.recoveryAccent,
                message: state.statusMessage,
                actionLabel:
                    state.permissionIssue == LocationReadiness.gpsDisabled
                    ? 'Location Settings'
                    : 'App Settings',
                onAction: state.permissionIssue == LocationReadiness.gpsDisabled
                    ? notifier.openLocationSettings
                    : notifier.openAppSettings,
              ),
            if (state.lastSaveWarning != null)
              _banner(
                icon: Icons.warning_amber_rounded,
                color: TrainingTheme.recoveryAccent,
                message: state.lastSaveWarning!,
                actionLabel: 'Dismiss',
                onAction: notifier.resetToPreRun,
              ),

            // Main Map / Data viewport
            Expanded(
              child: _activeTab == 0
                  ? RouteMapWidget(
                      points: state.points,
                      height: double.infinity,
                      interactive: true,
                      darkMode: true,
                      followUser: state.isSessionOpen,
                      showRecenterButton: true,
                      borderRadius: BorderRadius.zero,
                      tileProvider: widget.tileProvider,
                      fallbackCenter: const LatLng(28.6139, 77.2090),
                    )
                  : _buildDataPanel(
                      state: state,
                      km: km,
                      currentPace: currentPace,
                      avgPace: avgPace,
                      movingDur: movingDur,
                      elapsedDur: elapsedDur,
                    ),
            ),

            // Integrated Bottom Statistics & Controls Sheet
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              decoration: const BoxDecoration(
                color: TrainingTheme.surface,
                border: Border(top: BorderSide(color: TrainingTheme.border)),
              ),
              child: state.phase == RunPhase.saved
                  ? _buildSavedPanel(context, state, km, movingDur, notifier)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.directions_run,
                                  size: 16,
                                  color: _phaseColor(state.phase),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  _phaseLabel(state.phase),
                                  style: TextStyle(
                                    color: _phaseColor(state.phase),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.7,
                                  ),
                                ),
                              ],
                            ),
                            if (!state.isSessionOpen)
                              DropdownButton<String>(
                                value: state.sportType,
                                dropdownColor: TrainingTheme.surfaceElevated,
                                underline: const SizedBox.shrink(),
                                isDense: true,
                                style: const TextStyle(
                                  color: TrainingTheme.textPrimary,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: 'Run',
                                    child: Text('Run'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'Walk',
                                    child: Text('Walk'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'Cycle',
                                    child: Text('Cycle'),
                                  ),
                                ],
                                onChanged: (v) {
                                  if (v != null) notifier.setSportType(v);
                                },
                              )
                            else
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color:
                                      state.isSignalLost ||
                                          state.phase == RunPhase.manuallyPaused
                                      ? TrainingTheme.recoveryAccent.withValues(
                                          alpha: 0.16,
                                        )
                                      : TrainingTheme.limeMuted,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  state.phase == RunPhase.manuallyPaused
                                      ? 'STANDBY'
                                      : (state.isSignalLost
                                            ? 'GPS LOST'
                                            : (state.points.isEmpty
                                                  ? 'WAIT GPS'
                                                  : 'LIVE')),
                                  style: TextStyle(
                                    color:
                                        state.isSignalLost ||
                                            state.phase ==
                                                RunPhase.manuallyPaused
                                        ? TrainingTheme.recoveryAccent
                                        : TrainingTheme.lime,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          km,
                          style: const TextStyle(
                            color: TrainingTheme.textPrimary,
                            fontSize: 38,
                            fontWeight: FontWeight.w900,
                            height: 1.0,
                          ),
                        ),
                        const Text(
                          'KM (DISTANCE)',
                          style: TextStyle(
                            color: TrainingTheme.textSecondary,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: _statCell(currentPace, 'CURRENT PACE /KM'),
                            ),
                            Container(
                              width: 1,
                              height: 30,
                              color: TrainingTheme.border,
                            ),
                            Expanded(
                              child: _statCell(movingDur, 'DURATION (MOVING)'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            Text(
                              '$avgPace avg/km',
                              style: const TextStyle(
                                color: TrainingTheme.textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${state.caloriesKcal.round()} kcal',
                              style: const TextStyle(
                                color: TrainingTheme.textSecondary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _buildControls(context, state, notifier),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabButton(String label, int idx) {
    final selected = _activeTab == idx;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _activeTab = idx),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? TrainingTheme.lime : TrainingTheme.border,
                width: selected ? 2.5 : 1,
              ),
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              color: selected
                  ? TrainingTheme.textPrimary
                  : TrainingTheme.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.8,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDataPanel({
    required RunTrackerState state,
    required String km,
    required String currentPace,
    required String avgPace,
    required String movingDur,
    required String elapsedDur,
  }) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: 2,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.65,
          children: [
            _panelTile('DISTANCE', '$km km', TrainingTheme.lime),
            _panelTile(
              'CURRENT PACE',
              '$currentPace /km',
              TrainingTheme.textPrimary,
            ),
            _panelTile(
              'AVERAGE PACE',
              '$avgPace /km',
              TrainingTheme.textPrimary,
            ),
            _panelTile('MOVING TIME', movingDur, TrainingTheme.enduranceAccent),
            _panelTile('ELAPSED TIME', elapsedDur, TrainingTheme.textSecondary),
            _panelTile(
              'CALORIES',
              '${state.caloriesKcal.round()} kcal',
              TrainingTheme.recoveryAccent,
            ),
            _panelTile(
              'GPS ACCURACY',
              state.lastAccuracyMeters != null
                  ? '±${state.lastAccuracyMeters!.round()} m'
                  : 'Unavailable',
              TrainingTheme.mobilityAccent,
            ),
            _panelTile(
              'ACCEPTED PTS',
              '${state.points.length}',
              TrainingTheme.textPrimary,
            ),
          ],
        ),
      ],
    );
  }

  Widget _panelTile(String label, String val, Color accent) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: TrainingTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: TrainingTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: TrainingTheme.textSecondary,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.7,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            val,
            style: TextStyle(
              color: accent,
              fontSize: 19,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControls(
    BuildContext context,
    RunTrackerState state,
    RunTrackerNotifier notifier,
  ) {
    if (!state.isSessionOpen) {
      return SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: TrainingTheme.lime,
            foregroundColor: TrainingTheme.onLime,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: const StadiumBorder(),
          ),
          onPressed: notifier.startRun,
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(
            'START ${state.sportType.toUpperCase()}',
            style: const TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 14,
              letterSpacing: 0.7,
            ),
          ),
        ),
      );
    }

    final isManualPaused = state.phase == RunPhase.manuallyPaused;
    final isFinishing = state.phase == RunPhase.finishing;

    return Row(
      children: [
        GestureDetector(
          onLongPress: isFinishing ? null : notifier.finishAndSave,
          onTap: isFinishing
              ? null
              : () => _confirmFinishDialog(context, notifier),
          child: Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.redAccent, width: 2.5),
              color: const Color(0x22EF4444),
            ),
            alignment: Alignment.center,
            child: const Text(
              'STOP',
              style: TextStyle(
                color: Colors.redAccent,
                fontSize: 11,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PAUSE / RESUME',
                style: TextStyle(
                  color: TrainingTheme.textPrimary,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                'hold STOP to finish',
                style: TextStyle(
                  color: TrainingTheme.textSecondary,
                  fontSize: 10.5,
                ),
              ),
            ],
          ),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: TrainingTheme.lime,
            foregroundColor: TrainingTheme.onLime,
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
            shape: const StadiumBorder(),
          ),
          onPressed: isFinishing
              ? null
              : (isManualPaused ? notifier.resumeManual : notifier.pauseManual),
          child: Text(
            isFinishing ? 'SAVING...' : (isManualPaused ? 'RESUME' : 'PAUSE'),
            style: const TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 13.5,
              letterSpacing: 0.6,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmFinishDialog(
    BuildContext context,
    RunTrackerNotifier notifier,
  ) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: TrainingTheme.surface,
        title: const Text(
          'Finish Activity?',
          style: TextStyle(color: TrainingTheme.textPrimary),
        ),
        content: const Text(
          'Hold the STOP button to finish immediately, or confirm finishing and saving this session now.',
          style: TextStyle(color: TrainingTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Keep Going'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: TrainingTheme.lime,
              foregroundColor: TrainingTheme.onLime,
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              notifier.finishAndSave();
            },
            child: const Text('Finish & Save'),
          ),
        ],
      ),
    );
  }

  Widget _buildSavedPanel(
    BuildContext context,
    RunTrackerState state,
    String km,
    String movingDur,
    RunTrackerNotifier notifier,
  ) {
    final splits = RunMetricsEngine.computeKilometreSplits(state.points);
    final fastest = RunMetricsEngine.formatPace(
      RunMetricsEngine.computeFastestSplitPaceSecPerKm(splits),
    );
    final avgPace = RunMetricsEngine.formatPace(state.averagePaceSecPerKm);
    final elapsedDur = GpsFilter.formatDuration(state.elapsedSeconds);
    final avgAcc = state.points.isEmpty
        ? null
        : state.points.fold<double>(0.0, (s, p) => s + p.accuracyM) /
              state.points.length;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.check_circle, color: TrainingTheme.lime, size: 32),
        const SizedBox(height: 6),
        Text(
          '${state.sportType.toUpperCase()} SAVED • $km KM',
          style: TrainingTheme.cardTitle,
        ),
        const SizedBox(height: 4),
        Text(
          'Active $movingDur • Elapsed $elapsedDur • Avg $avgPace/km'
          '${fastest != '--:--' ? ' • Best $fastest/km' : ''} • ${state.caloriesKcal.round()} kcal',
          textAlign: TextAlign.center,
          style: TrainingTheme.metaLabel,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: TrainingTheme.textPrimary,
                  side: const BorderSide(color: TrainingTheme.border),
                ),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => RunSummaryScreen(
                        tileProvider: widget.tileProvider,
                        data: RunSummaryData(
                          workoutId: state.savedWorkoutId,
                          sportType: state.sportType,
                          startEpochMs: state.startEpochMs,
                          distanceM: state.distanceM,
                          activeSeconds: state.movingSeconds,
                          elapsedSeconds: state.elapsedSeconds,
                          caloriesKcal: state.caloriesKcal,
                          points: state.points,
                          acceptedPointsCount: state.acceptedPointsCount,
                          rejectedPointsCount: state.rejectedPointsCount,
                          outageCount: state.outageCount,
                          avgAccuracyM: avgAcc,
                        ),
                        onDone: notifier.resetToPreRun,
                      ),
                    ),
                  );
                },
                child: const Text('Summary'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: TrainingTheme.textPrimary,
                  side: const BorderSide(color: TrainingTheme.border),
                ),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const RunHistoryAndAnalyticsScreen(),
                    ),
                  );
                },
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('View History', maxLines: 1),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: TrainingTheme.lime,
                  foregroundColor: TrainingTheme.onLime,
                ),
                onPressed: notifier.resetToPreRun,
                child: const Text('Done'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _statCell(String val, String label) {
    return Column(
      children: [
        Text(
          val,
          style: const TextStyle(
            color: TrainingTheme.textPrimary,
            fontSize: 21,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(
            color: TrainingTheme.textSecondary,
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
          ),
        ),
      ],
    );
  }

  Widget _banner({
    required IconData icon,
    required Color color,
    required String message,
    required String actionLabel,
    required VoidCallback onAction,
    String? secondaryLabel,
    VoidCallback? onSecondary,
  }) {
    return Container(
      width: double.infinity,
      color: TrainingTheme.surfaceElevated,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: TrainingTheme.textPrimary,
                fontSize: 11.5,
              ),
            ),
          ),
          if (secondaryLabel != null && onSecondary != null)
            TextButton(
              onPressed: onSecondary,
              child: Text(secondaryLabel, style: const TextStyle(fontSize: 11)),
            ),
          TextButton(
            onPressed: onAction,
            child: Text(
              actionLabel,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static Color _signalColor(GpsSignalStrength s) {
    switch (s) {
      case GpsSignalStrength.strong:
        return TrainingTheme.lime;
      case GpsSignalStrength.moderate:
        return TrainingTheme.enduranceAccent;
      case GpsSignalStrength.weak:
        return TrainingTheme.recoveryAccent;
      case GpsSignalStrength.unavailable:
        return TrainingTheme.textSecondary;
    }
  }

  static String _headerSignalLabel(RunTrackerState state) {
    switch (state.signalStrength) {
      case GpsSignalStrength.strong:
        return 'GPS SIGNAL: STRONG';
      case GpsSignalStrength.moderate:
        return 'GPS SIGNAL: MODERATE';
      case GpsSignalStrength.weak:
        return 'GPS SIGNAL: WEAK';
      case GpsSignalStrength.unavailable:
        return state.isSessionOpen ? 'GPS SIGNAL: SEARCHING' : 'GPS READY';
    }
  }

  static Color _phaseColor(RunPhase p) {
    switch (p) {
      case RunPhase.active:
        return TrainingTheme.lime;
      case RunPhase.manuallyPaused:
      case RunPhase.signalLost:
        return TrainingTheme.recoveryAccent;
      default:
        return TrainingTheme.textSecondary;
    }
  }

  static String _phaseLabel(RunPhase p) {
    switch (p) {
      case RunPhase.preRun:
        return 'READY';
      case RunPhase.acquiringGps:
        return 'ACQUIRING GPS';
      case RunPhase.active:
        return 'RUN ACTIVE';
      case RunPhase.manuallyPaused:
        return 'PAUSED';
      case RunPhase.signalLost:
        return 'SIGNAL LOST';
      case RunPhase.finishing:
        return 'FINISHING';
      case RunPhase.saved:
        return 'SAVED';
      case RunPhase.permissionIssue:
        return 'PERMISSION REQUIRED';
    }
  }
}
