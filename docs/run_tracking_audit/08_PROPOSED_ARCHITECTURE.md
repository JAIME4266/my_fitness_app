# 08 — Proposed Architecture (Phase 6)

## 1. Component Responsibilities (Decoupled from UI & Map Renderer)
- **`GpsLocationService`** (`GeolocatorGpsService`): Permissions, GPS-enabled check, Android foreground notification stream.
- **`GpsFilter`** (Pure Dart): Staged accuracy (`35m` initial / `25m` active), spike rejection, stationary jitter filtering (NO auto-pause), segment-break handling.
- **`RunMetricsEngine`** (Pure Dart): Wall-clock `elapsedSeconds` vs `activeSeconds`, rolling-window `currentPace`, `averagePace`, kilometre splits, GPS recording quality stats.
- **`RunSessionRepository`** (`RunRepository`): Incremental Drift `Workouts` (`recording` -> `completed`) + `RoutePoints` (`segmentIndex`) persistence, crash recovery, GPS-only query, `DailySummaries` update.
- **`RunTrackerController`** (`RunTrackerNotifier`, Riverpod): Orchestrates GPS stream -> `GpsFilter` -> `RunMetricsEngine` -> `RunSessionRepository` -> immutable `RunTrackerState`.
- **`RunMapAdapter`**: Abstract map interface receiving accepted `List<List<TrackedPoint>>` segments + live location, backed by `FlutterMapAdapter` (`RouteMapWidget`) or `MapLibreAdapter` (after Phase 4 POC). Map **never** computes distance.

## 2. Required Architecture Diagrams

### Component Architecture & GPS Data Flow
```mermaid
flowchart LR
  GPS[Phone GPS / Geolocator FGS] --> LS[GpsLocationService]
  LS --> C[RunTrackerNotifier]
  C --> F[GpsFilter]
  F -->|Accepted / SegmentBreak| M[RunMetricsEngine]
  M --> State[RunTrackerState]
  C -->|Incremental Point| Repo[RunRepository]
  Repo --> DB[(Drift SQLite: Workouts & RoutePoints)]
  State --> UI[RunTrackerScreen]
  State --> Map[RunMapAdapter: flutter_map / MapLibre]
```

### Tracking State Machine (Manual Pause Only + Option A GPS Loss)
```mermaid
stateDiagram-v2
  [*] --> preRun
  preRun --> acquiringGps: startRun()
  acquiringGps --> active: first valid fix (<=35m)
  acquiringGps --> signalLost: >15s no valid fix
  active --> signalLost: >15s no valid fix (clocks KEEP running)
  signalLost --> active: 2 consecutive valid fixes (new segment)
  active --> manuallyPaused: pauseManual() (freezes active clock)
  signalLost --> manuallyPaused: pauseManual()
  manuallyPaused --> active: resumeManual() + valid fix (new segment)
  active --> finishing: hold STOP / confirm
  manuallyPaused --> finishing: hold STOP / confirm
  signalLost --> finishing: hold STOP / confirm
  finishing --> saved: valid route saved
  finishing --> preRun: <10m or <2 pts (discarded with warning)
```

### Database Persistence & Android FGS Lifecycle
```mermaid
sequenceDiagram
  participant User
  participant Notifier as RunTrackerNotifier
  participant FGS as GeolocatorLocationService
  participant DB as Drift SQLite
  User->>Notifier: Tap START RUN
  Notifier->>DB: Insert Workout(status='recording')
  Notifier->>FGS: Start FGS + Notification (WAKE_LOCK)
  loop Screen On or Locked
    FGS-->>Notifier: Position
    Notifier->>DB: Insert RoutePoint(segmentIndex)
  end
  User->>Notifier: Hold STOP -> Finish
  Notifier->>FGS: Stop stream & notification
  Notifier->>DB: Tx: Update Workout(status='completed') + DailySummaries
```
