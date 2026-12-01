# 03 — GPS & Metrics Specification

## 1. GPS Acquisition & Recovery (Option A)
- **Initial Lock**: Accept first fix with `accuracyM <= 35.0m` (`initialAcquisitionMaxAccuracyMeters`). Reject fixes `> 35.0m` while staying in `acquiringGps`.
- **Active Tracking**: Accept fixes with `accuracyM <= 25.0m` (`maxAccuracyMeters`).
- **Signal Loss (`> 12s–15s` without valid fix)**:
  - Transition to `RunPhase.signalLost` and display subtle `GPS SIGNAL: WEAK / LOST` warning.
  - **Do NOT pause**: both `elapsedSeconds` and `activeSeconds` continue ticking.
  - Freeze distance accumulation and show `--:--` for `currentPace`.
  - Mark `_needsSegmentBreak = true` and require **2 consecutive valid fixes (`<= 25m`)** within plausible running speed (`<= 10.5 m/s`) to exit `signalLost` and start a new route segment without adding straight-line outage distance.

## 2. Filtering & Distance Rules (Manual Pause Only)
- **No Auto-Pause**: Stationary noise (`distM < 2.5m` or `effectiveSpeed < 0.8 m/s`) returns `rejectedMicroJitter` without pausing the run or freezing `activeSeconds`.
- **Spike Rejection**: Reject `derivedSpeedMps > 10.5 m/s` (Running) and duplicate/non-monotonic timestamps (`dtMs <= 0`).
- **Manual Pause & Resume**:
  - `pauseManual()` freezes `activeSeconds` and sets `_needsSegmentBreak = true`.
  - `resumeManual()` resumes `activeSeconds`, requires a valid fix as the new segment anchor (`addedDistanceMeters = 0.0`), and records `isSegmentBreak = true` on that point.

## 3. Authoritative Timekeeping Model
- **Wall-Clock Anchors** (immune to Dart `Timer.periodic` throttling when screen is off):
  - `sessionStartWallMs`: UTC epoch ms when `startRun()` starts.
  - `totalManualPausedMs`: sum of `(resumeWallMs - pauseWallMs)` across completed manual pauses, plus `(nowMs - currentPauseStartWallMs)` while manually paused.
  - **`elapsedSeconds`** = `((nowMs - sessionStartWallMs) / 1000).floor()` (includes manual pauses and GPS outages).
  - **`activeSeconds`** = `((nowMs - sessionStartWallMs - totalManualPausedMs) / 1000).floor()` (excludes manual pauses; includes GPS outages).

## 4. Pace & Splits Calculations
- **Current Pace**: Rolling window over accepted points from the **current contiguous segment** spanning the last `>= 5s` and `>= 15m` (up to last 10s–15s). Display `--:--` when `signalLost`, paused, or `< 15m` in current segment.
- **Average Pace**: `activeSeconds / (distanceM / 1000.0)` when `distanceM >= 50m` and `activeSeconds > 0`, else `--:--`.
- **Kilometre Splits**: Computed strictly from consecutive accepted `RoutePoints` (interpolating timestamp at exact 1,000m boundaries within contiguous segments; never fabricating splits across outage/pause gaps).
