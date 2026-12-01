# 05 — Database & Session Recovery Audit (Phase 3)

## 1. Current Drift Schema (`schemaVersion = 6`, `lib/database/database.dart`)
- **`Workouts`**: `id` (PK), `type` (`Run`, `Walk`, `Cycle`, `Routine: ...`), `startEpochMs`, `durationSec` (currently stores moving seconds), `distanceM`, `caloriesKcal`, `polylineJson`.
- **`RoutePoints`**: `id` (autoIncrement PK), `workoutId`, `lat`, `lng`, `altitudeM`, `accuracyM`, `speedMps`, `timestampEpochMs`.
- **`DailySummaries`**: `date` (PK `YYYY-MM-DD`), `steps`, `activeCalories`, `targetCalories`, `consumedCalories`, `waterMl`, `lastSync`.

## 2. Identified Schema & Persistence Gaps
1. **No `status` on `Workouts`**: Cannot distinguish an in-progress/interrupted (`recording`) session from a `completed` or `abandoned` session inside SQLite.
2. **Missing Elapsed Time & GPS Quality Columns**: `Workouts` has only `durationSec` (no `elapsedSec` vs `activeSec`, no `avgAccuracyM`, `acceptedPointsCount`, `rejectedPointsCount`, `outageCount`).
3. **`RoutePoints` lacks `isSegmentBreak`**: `TrackedPoint` stores `'brk': true` inside `polylineJson`, but the `RoutePoints` SQLite table has no `isSegmentBreak` (or `segmentIndex`) column, so reconstructing multi-segment routes solely from `RoutePoints` loses segment boundaries!
4. **Incremental Persistence**: Currently `RoutePoints` are inserted only in `saveCompletedRun` at the end of a run; mid-run recovery relies on `SharedPreferences` (`active_gps_run_checkpoint_v1`).

## 3. Backward-Compatible Additive Migration Plan (v6 -> v7)
Never delete existing tables or records:
- Add nullable/defaulted columns to `Workouts` (`from < 7`):
  - `status` (`TEXT DEFAULT 'completed'`)
  - `elapsedSec` (`INTEGER NOT NULL DEFAULT 0`)
  - `avgAccuracyM` (`REAL NULL`)
  - `acceptedPointsCount` (`INTEGER NOT NULL DEFAULT 0`)
  - `rejectedPointsCount` (`INTEGER NOT NULL DEFAULT 0`)
- Add column to `RoutePoints` (`from < 7`):
  - `segmentIndex` (`INTEGER NOT NULL DEFAULT 0`)
- **Incremental Flow**:
  - On `startRun()`: insert `Workouts` row with `status = 'recording'`.
  - On every accepted point: insert 1 `RoutePoints` row with current `segmentIndex` and update `Workouts` summary (`distanceM`, `durationSec`, `elapsedSec`, `polylineJson` periodically).
  - On `finishAndSave()`: update `status = 'completed'` inside a transaction and update `DailySummaries`.
  - On app restart: query `Workouts WHERE status = 'recording'` -> offer **Resume** or **Save/Discard**.
  - Existing `watchGpsWorkouts()` filters `status = 'completed' AND type IN ('Run', 'Walk', 'Cycle')`, keeping `watchRecentWorkouts()` (`ChallengesScreen`) and Training History unaffected.
