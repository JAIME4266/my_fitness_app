import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../database/database.dart';
import '../../workouts/theme/training_theme.dart';
import '../data/run_repository.dart';
import '../domain/gps_filter.dart';
import 'route_map_widget.dart';

class RunHistoryAndAnalyticsScreen extends ConsumerWidget {
  const RunHistoryAndAnalyticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gpsAsync = ref.watch(gpsActivitiesProvider);

    return Scaffold(
      backgroundColor: TrainingTheme.bg,
      appBar: AppBar(
        backgroundColor: TrainingTheme.bg,
        foregroundColor: TrainingTheme.textPrimary,
        elevation: 0,
        title: const Text(
          'GPS HISTORY & ANALYTICS',
          style: TrainingTheme.sectionTitle,
        ),
      ),
      body: gpsAsync.when(
        loading: () => const Center(
          child: CircularProgressIndicator(color: TrainingTheme.lime),
        ),
        error: (e, _) => Center(
          child: Text(
            'Error loading GPS runs: $e',
            style: const TextStyle(color: TrainingTheme.textSecondary),
          ),
        ),
        data: (runs) {
          if (runs.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.directions_run,
                      size: 52,
                      color: TrainingTheme.textMuted,
                    ),
                    SizedBox(height: 12),
                    Text(
                      'No GPS activities recorded yet',
                      style: TrainingTheme.cardTitle,
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Complete an outdoor Run, Walk, or Cycle with valid GPS movement to see distance trends and route maps.',
                      textAlign: TextAlign.center,
                      style: TrainingTheme.metaLabel,
                    ),
                  ],
                ),
              ),
            );
          }

          final totalDistKm = runs.fold<double>(
            0.0,
            (acc, r) => acc + r.distanceM / 1000.0,
          );
          final totalSec = runs.fold<int>(0, (acc, r) => acc + r.durationSec);
          final avgPace = GpsFilter.formatPacePerKm(
            distanceMeters: totalDistKm * 1000.0,
            durationSeconds: totalSec,
          );

          final now = DateTime.now();
          final today = DateTime(now.year, now.month, now.day);
          final dailyKm = List.generate(7, (idx) {
            final day = today.subtract(Duration(days: 6 - idx));
            final km = runs
                .where((w) {
                  final dt = DateTime.fromMillisecondsSinceEpoch(
                    w.startEpochMs,
                  );
                  return dt.year == day.year &&
                      dt.month == day.month &&
                      dt.day == day.day;
                })
                .fold<double>(0.0, (acc, w) => acc + w.distanceM / 1000.0);
            return MapEntry(day, km);
          });
          final maxKm = dailyKm.fold<double>(
            2.0,
            (prev, e) => e.value > prev ? e.value : prev,
          );

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  Expanded(
                    child: _statBox(
                      'TOTAL KM',
                      totalDistKm.toStringAsFixed(2),
                      TrainingTheme.lime,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _statBox(
                      'ACTIVITIES',
                      '${runs.length}',
                      TrainingTheme.enduranceAccent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _statBox(
                      'AVG PACE',
                      '$avgPace/km',
                      TrainingTheme.mobilityAccent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              const Text(
                '7-DAY DISTANCE (KM)',
                style: TrainingTheme.sectionTitle,
              ),
              const SizedBox(height: 10),
              Container(
                height: 185,
                padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
                decoration: BoxDecoration(
                  color: TrainingTheme.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: TrainingTheme.border),
                ),
                child: BarChart(
                  BarChartData(
                    maxY: maxKm * 1.25,
                    gridData: const FlGridData(show: false),
                    borderData: FlBorderData(show: false),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 28,
                          getTitlesWidget: (v, _) => Text(
                            v.toStringAsFixed(1),
                            style: const TextStyle(
                              color: TrainingTheme.textMuted,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          getTitlesWidget: (v, _) {
                            final i = v.toInt();
                            if (i < 0 || i >= dailyKm.length) {
                              return const SizedBox.shrink();
                            }
                            const letters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
                            return Text(
                              letters[dailyKm[i].key.weekday - 1],
                              style: const TextStyle(
                                color: TrainingTheme.textSecondary,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    barGroups: List.generate(dailyKm.length, (i) {
                      return BarChartGroupData(
                        x: i,
                        barRods: [
                          BarChartRodData(
                            toY: dailyKm[i].value,
                            color: TrainingTheme.lime,
                            width: 14,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ],
                      );
                    }),
                  ),
                ),
              ),
              const SizedBox(height: 22),
              const Text(
                'RECORDED GPS ACTIVITIES',
                style: TrainingTheme.sectionTitle,
              ),
              const SizedBox(height: 10),
              ...runs.map((w) => _RunHistoryTile(workout: w)),
            ],
          );
        },
      ),
    );
  }

  Widget _statBox(String label, String value, Color accent) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: TrainingTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: TrainingTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: TrainingTheme.textSecondary,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              color: accent,
              fontSize: 18,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _RunHistoryTile extends ConsumerWidget {
  final Workout workout;
  const _RunHistoryTile({required this.workout});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pts = GpsFilter.decodePolyline(workout.polylineJson);
    final km = (workout.distanceM / 1000.0).toStringAsFixed(2);
    final dur = GpsFilter.formatDuration(workout.durationSec);
    final pace = GpsFilter.formatPacePerKm(
      distanceMeters: workout.distanceM,
      durationSeconds: workout.durationSec,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: TrainingTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: TrainingTheme.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => RunDetailScreen(workout: workout),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${workout.type.toUpperCase()} • $km KM',
                    style: TrainingTheme.cardTitle.copyWith(
                      color: TrainingTheme.lime,
                      fontSize: 15,
                    ),
                  ),
                  Row(
                    children: [
                      Text('$dur • $pace/km', style: TrainingTheme.metaLabel),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: 'Delete Activity',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.delete_outline,
                          size: 18,
                          color: Colors.redAccent,
                        ),
                        onPressed: () => ref
                            .read(runRepositoryProvider)
                            .deleteGpsWorkout(workout.id),
                      ),
                    ],
                  ),
                ],
              ),
              if (pts.length >= 2) ...[
                const SizedBox(height: 10),
                RouteMapWidget(
                  points: pts,
                  height: 125,
                  interactive: false,
                  darkMode: true,
                  borderRadius: BorderRadius.circular(12),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class RunDetailScreen extends ConsumerWidget {
  final Workout workout;
  const RunDetailScreen({super.key, required this.workout});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pts = GpsFilter.decodePolyline(workout.polylineJson);
    final km = (workout.distanceM / 1000.0).toStringAsFixed(2);
    final dur = GpsFilter.formatDuration(workout.durationSec);
    final pace = GpsFilter.formatPacePerKm(
      distanceMeters: workout.distanceM,
      durationSeconds: workout.durationSec,
    );
    final dt = DateTime.fromMillisecondsSinceEpoch(workout.startEpochMs);

    return Scaffold(
      backgroundColor: TrainingTheme.bg,
      appBar: AppBar(
        backgroundColor: TrainingTheme.bg,
        foregroundColor: TrainingTheme.textPrimary,
        elevation: 0,
        title: Text(
          '${workout.type.toUpperCase()} DETAILS',
          style: TrainingTheme.sectionTitle,
        ),
        actions: [
          IconButton(
            tooltip: 'Delete Activity',
            icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
            onPressed: () async {
              await ref
                  .read(runRepositoryProvider)
                  .deleteGpsWorkout(workout.id);
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          RouteMapWidget(
            points: pts,
            height: 280,
            interactive: true,
            darkMode: true,
            showRecenterButton: true,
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
                Text(
                  '$km KM',
                  style: TrainingTheme.displayHero.copyWith(
                    color: TrainingTheme.lime,
                    fontSize: 34,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} • ${pts.length} GPS points',
                  style: TrainingTheme.metaLabel,
                ),
                const Divider(height: 24, color: TrainingTheme.border),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _kv('MOVING TIME', dur),
                    _kv('AVG PACE', '$pace /km'),
                    _kv('CALORIES', '${workout.caloriesKcal.round()} kcal'),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _kv(String label, String val) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: TrainingTheme.textSecondary,
            fontSize: 10,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          val,
          style: const TextStyle(
            color: TrainingTheme.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}
