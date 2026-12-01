import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../../workouts/theme/training_theme.dart';
import '../domain/gps_filter.dart';
import '../domain/run_metrics_engine.dart';
import 'route_map_widget.dart';
import 'run_history_and_analytics_screen.dart';

class RunSummaryData {
  final String? workoutId;
  final String sportType;
  final int startEpochMs;
  final double distanceM;
  final int activeSeconds;
  final int elapsedSeconds;
  final double caloriesKcal;
  final List<TrackedPoint> points;
  final int acceptedPointsCount;
  final int rejectedPointsCount;
  final int outageCount;
  final double? avgAccuracyM;

  const RunSummaryData({
    this.workoutId,
    required this.sportType,
    required this.startEpochMs,
    required this.distanceM,
    required this.activeSeconds,
    required this.elapsedSeconds,
    required this.caloriesKcal,
    required this.points,
    this.acceptedPointsCount = 0,
    this.rejectedPointsCount = 0,
    this.outageCount = 0,
    this.avgAccuracyM,
  });
}

/// Reusable dark athletic summary body shared by [RunSummaryScreen] (Phase 9)
/// and [RunDetailScreen] (Phase 10).
class RunSummaryContent extends StatelessWidget {
  final RunSummaryData data;
  final TileProvider? tileProvider;

  const RunSummaryContent({super.key, required this.data, this.tileProvider});

  @override
  Widget build(BuildContext context) {
    final km = (data.distanceM / 1000.0).toStringAsFixed(2);
    final activeDur = GpsFilter.formatDuration(data.activeSeconds);
    final elapsedDur = GpsFilter.formatDuration(
      data.elapsedSeconds > 0 ? data.elapsedSeconds : data.activeSeconds,
    );
    final avgPaceSec = RunMetricsEngine.computeAveragePaceSecPerKm(
      distanceMeters: data.distanceM,
      activeSeconds: data.activeSeconds,
    );
    final avgPace = RunMetricsEngine.formatPace(avgPaceSec);
    final splits = RunMetricsEngine.computeKilometreSplits(data.points);
    final fastestSplitSec = RunMetricsEngine.computeFastestSplitPaceSecPerKm(
      splits,
    );
    final fastestPace = RunMetricsEngine.formatPace(fastestSplitSec);
    final dt = DateTime.fromMillisecondsSinceEpoch(data.startEpochMs);
    final dateStr =
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (data.points.length >= 2)
          RouteMapWidget(
            points: data.points,
            height: 260,
            interactive: true,
            darkMode: true,
            showRecenterButton: true,
            tileProvider: tileProvider,
          )
        else
          Container(
            height: 150,
            decoration: BoxDecoration(
              color: TrainingTheme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: TrainingTheme.border),
            ),
            alignment: Alignment.center,
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.location_off_rounded,
                  color: TrainingTheme.textMuted,
                  size: 32,
                ),
                SizedBox(height: 8),
                Text(
                  'No GPS route points available',
                  style: TrainingTheme.metaLabel,
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: TrainingTheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: TrainingTheme.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: TrainingTheme.lime.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      data.sportType.toUpperCase(),
                      style: const TextStyle(
                        color: TrainingTheme.lime,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                  Text(dateStr, style: TrainingTheme.metaLabel),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                '$km KM',
                style: TrainingTheme.displayHero.copyWith(
                  color: TrainingTheme.lime,
                  fontSize: 34,
                ),
              ),
              const Divider(height: 24, color: TrainingTheme.border),
              Row(
                children: [
                  Expanded(child: _metricCell('ACTIVE TIME', activeDur)),
                  Expanded(child: _metricCell('ELAPSED TIME', elapsedDur)),
                  Expanded(
                    child: _metricCell(
                      'CALORIES',
                      '${data.caloriesKcal.round()} kcal',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _metricCell(
                      'AVG PACE',
                      avgPace == '--:--' ? '--:--' : '$avgPace /km',
                    ),
                  ),
                  Expanded(
                    child: _metricCell(
                      'FASTEST SPLIT',
                      fastestPace == '--:--' ? '--:--' : '$fastestPace /km',
                    ),
                  ),
                  Expanded(
                    child: _metricCell(
                      'POINTS',
                      '${data.acceptedPointsCount > 0 ? data.acceptedPointsCount : data.points.length}',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildSplitsCard(splits),
        if (data.acceptedPointsCount > 0 ||
            data.rejectedPointsCount > 0 ||
            data.outageCount > 0 ||
            data.avgAccuracyM != null) ...[
          const SizedBox(height: 16),
          _buildGpsQualityCard(),
        ],
      ],
    );
  }

  Widget _buildSplitsCard(List<RunSplit> splits) {
    final validPaces = splits
        .map((s) => s.paceSecPerKm)
        .whereType<int>()
        .toList();
    final minPace = validPaces.isEmpty
        ? null
        : validPaces.reduce((a, b) => a < b ? a : b);
    final maxPace = validPaces.isEmpty
        ? null
        : validPaces.reduce((a, b) => a > b ? a : b);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: TrainingTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: TrainingTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('KILOMETRE SPLITS', style: TrainingTheme.sectionTitle),
          const SizedBox(height: 10),
          if (splits.isEmpty)
            const Text(
              'Insufficient GPS distance for kilometre splits.',
              style: TrainingTheme.metaLabel,
            )
          else
            for (final split in splits)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 82,
                      child: Text(
                        split.isPartial
                            ? '${(split.distanceMeters / 1000.0).toStringAsFixed(2)} km'
                            : 'KM ${split.splitNumber}',
                        style: TextStyle(
                          color: split.isPartial
                              ? TrainingTheme.textSecondary
                              : TrainingTheme.textPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: _splitBarFraction(
                            split.paceSecPerKm,
                            minPace,
                            maxPace,
                          ),
                          minHeight: 7,
                          backgroundColor: TrainingTheme.surfaceElevated,
                          color: split.isPartial
                              ? TrainingTheme.textMuted
                              : TrainingTheme.lime,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 66,
                      child: Text(
                        RunMetricsEngine.formatPace(split.paceSecPerKm),
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          color: TrainingTheme.lime,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 44,
                      child: Text(
                        GpsFilter.formatDuration(split.durationSeconds),
                        textAlign: TextAlign.right,
                        style: TrainingTheme.metaLabel,
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  double _splitBarFraction(int? pace, int? minPace, int? maxPace) {
    if (pace == null || minPace == null || maxPace == null) return 0.25;
    if (maxPace <= minPace) return 0.85;
    // Faster pace (lower sec/km) fills more of the bar
    final normalized = 1.0 - ((pace - minPace) / (maxPace - minPace));
    return (0.35 + normalized * 0.65).clamp(0.25, 1.0);
  }

  Widget _buildGpsQualityCard() {
    final accText = data.avgAccuracyM != null
        ? '±${data.avgAccuracyM!.round()}m'
        : '--';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: TrainingTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: TrainingTheme.border),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _metricCell(
            'ACCEPTED',
            '${data.acceptedPointsCount > 0 ? data.acceptedPointsCount : data.points.length}',
          ),
          _metricCell('FILTERED', '${data.rejectedPointsCount}'),
          _metricCell('OUTAGES', '${data.outageCount}'),
          _metricCell('AVG ACC', accText),
        ],
      ),
    );
  }

  Widget _metricCell(String label, String val) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: TrainingTheme.textSecondary,
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          val,
          style: const TextStyle(
            color: TrainingTheme.textPrimary,
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

/// Full-screen post-run summary opened after finishing a GPS activity.
class RunSummaryScreen extends StatelessWidget {
  final RunSummaryData data;
  final VoidCallback? onDone;
  final TileProvider? tileProvider;

  const RunSummaryScreen({
    super.key,
    required this.data,
    this.onDone,
    this.tileProvider,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: TrainingTheme.bg,
      appBar: AppBar(
        backgroundColor: TrainingTheme.bg,
        foregroundColor: TrainingTheme.textPrimary,
        elevation: 0,
        title: const Text('RUN SUMMARY', style: TrainingTheme.sectionTitle),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          RunSummaryContent(data: data, tileProvider: tileProvider),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: TrainingTheme.textPrimary,
                    side: const BorderSide(color: TrainingTheme.border),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const RunHistoryAndAnalyticsScreen(),
                      ),
                    );
                  },
                  child: const Text('View History'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: TrainingTheme.lime,
                    foregroundColor: TrainingTheme.onLime,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: () {
                    onDone?.call();
                    Navigator.of(context).pop();
                  },
                  child: const Text('Done'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
