import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:maplibre/maplibre.dart';

import '../../domain/gps_filter.dart';
import '../run_map_adapter.dart';

/// Pure helpers for converting [TrackedPoint] segments into MapLibre GeoJSON
/// features without bridging disconnected segments across pauses or outages.
class MapLibreRouteHelper {
  static const String openFreeMapDarkStyleUrl =
      'https://tiles.openfreemap.org/styles/dark';

  static List<Feature<LineString>> buildLineFeatures(
    List<TrackedPoint> points,
  ) {
    final segments = GpsFilter.splitSegments(points);
    final features = <Feature<LineString>>[];
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      if (seg.length < 2) continue;
      final positions = seg
          .map((p) => Geographic(lon: p.lng, lat: p.lat))
          .toList(growable: false);
      features.add(
        Feature<LineString>(
          id: 'segment_$i',
          geometry: LineString.from(positions),
          properties: {'segmentIndex': i},
        ),
      );
    }
    return features;
  }

  static Map<String, dynamic> buildGeoJsonFeatureCollection(
    List<TrackedPoint> points,
  ) {
    final segments = GpsFilter.splitSegments(points);
    return {
      'type': 'FeatureCollection',
      'features': [
        for (var i = 0; i < segments.length; i++)
          if (segments[i].length >= 2)
            {
              'type': 'Feature',
              'id': 'segment_$i',
              'properties': {'segmentIndex': i},
              'geometry': {
                'type': 'LineString',
                'coordinates': [
                  for (final p in segments[i]) [p.lng, p.lat],
                ],
              },
            },
      ],
    };
  }

  static List<Feature<Point>> buildMarkerFeatures({
    required List<TrackedPoint> points,
    LatLng? liveLocation,
  }) {
    final markers = <Feature<Point>>[];
    final current =
        liveLocation ??
        (points.isNotEmpty ? LatLng(points.last.lat, points.last.lng) : null);
    if (current != null) {
      markers.add(
        Feature<Point>(
          id: 'current_position',
          geometry: Point(
            Geographic(lon: current.longitude, lat: current.latitude),
          ),
        ),
      );
    }
    return markers;
  }
}

/// Experimental MapLibre implementation of [RunMapAdapter].
/// Not wired into production RunTrackerScreen.
class MapLibrePocAdapter implements RunMapAdapter {
  const MapLibrePocAdapter({
    this.styleUrl = MapLibreRouteHelper.openFreeMapDarkStyleUrl,
  });

  final String styleUrl;

  @override
  String get engineName => 'maplibre (experimental)';

  @override
  Widget buildMap({
    required List<TrackedPoint> points,
    double height = 200,
    bool interactive = true,
    LatLng? fallbackCenter,
    BorderRadius borderRadius = const BorderRadius.all(Radius.circular(16)),
    bool darkMode = true,
    bool followUser = false,
    bool showRecenterButton = false,
    LatLng? liveLocation,
  }) {
    return MapLibrePocMapWidget(
      points: points,
      height: height,
      interactive: interactive,
      fallbackCenter: fallbackCenter,
      borderRadius: borderRadius,
      followUser: followUser,
      showRecenterButton: showRecenterButton,
      liveLocation: liveLocation,
      styleUrl: styleUrl,
    );
  }
}

/// Isolated MapLibre map widget used for Phase 4 evaluation.
class MapLibrePocMapWidget extends StatefulWidget {
  final List<TrackedPoint> points;
  final double height;
  final bool interactive;
  final LatLng? fallbackCenter;
  final BorderRadius borderRadius;
  final bool followUser;
  final bool showRecenterButton;
  final LatLng? liveLocation;
  final String styleUrl;
  final bool simulateTileFailure;

  /// Optional test hook so headless widget tests can exercise camera,
  /// follow mode, attribution, and offline-error UI without a native GL view.
  final Widget Function(
    BuildContext context,
    bool isFollowing,
    bool mapUnavailable,
    VoidCallback onSimulateError,
    VoidCallback onUserGesture,
  )?
  testMapOverride;

  const MapLibrePocMapWidget({
    super.key,
    required this.points,
    this.height = 240,
    this.interactive = true,
    this.fallbackCenter,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.followUser = true,
    this.showRecenterButton = true,
    this.liveLocation,
    this.styleUrl = MapLibreRouteHelper.openFreeMapDarkStyleUrl,
    this.simulateTileFailure = false,
    this.testMapOverride,
  });

  @override
  State<MapLibrePocMapWidget> createState() => _MapLibrePocMapWidgetState();
}

class _MapLibrePocMapWidgetState extends State<MapLibrePocMapWidget> {
  static const Color _lime = Color(0xFFD4FF00);
  static const Color _charcoal = Color(0xFF101214);

  MapController? _controller;
  bool _isFollowing = true;
  bool _mapUnavailable = false;
  String? _lastErrorMessage;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _isFollowing = widget.followUser;
    _mapUnavailable = widget.simulateTileFailure;
    if (_mapUnavailable) {
      _lastErrorMessage = 'Simulated tile failure';
    }
  }

  @override
  void didUpdateWidget(covariant MapLibrePocMapWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.simulateTileFailure != oldWidget.simulateTileFailure) {
      _mapUnavailable = widget.simulateTileFailure;
    }
    if (widget.followUser && !oldWidget.followUser) {
      _isFollowing = true;
    }
    if (_isFollowing && widget.followUser) {
      final target = _latestTarget();
      final prev =
          oldWidget.liveLocation ??
          (oldWidget.points.isNotEmpty
              ? LatLng(oldWidget.points.last.lat, oldWidget.points.last.lng)
              : null);
      if (target != null && target != prev) {
        _moveCameraTo(target);
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _controller = null;
    super.dispose();
  }

  LatLng? _latestTarget() {
    if (widget.liveLocation != null) return widget.liveLocation;
    if (widget.points.isNotEmpty) {
      final p = widget.points.last;
      return LatLng(p.lat, p.lng);
    }
    return widget.fallbackCenter;
  }

  void _moveCameraTo(LatLng target) {
    final controller = _controller;
    if (controller == null || _disposed) return;
    unawaited(
      controller
          .moveCamera(
            CameraUpdate.position(
              center: Geographic(lon: target.longitude, lat: target.latitude),
              zoom: 16.0,
            ),
          )
          .catchError((_) {}),
    );
  }

  void _handleRecenter() {
    setState(() => _isFollowing = true);
    final target = _latestTarget();
    if (target != null) {
      _moveCameraTo(target);
    }
  }

  void _handleUserGesture() {
    if (widget.followUser && _isFollowing) {
      setState(() => _isFollowing = false);
    }
  }

  void _handleMapError(String message) {
    if (!mounted || _disposed) return;
    setState(() {
      _mapUnavailable = true;
      _lastErrorMessage = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final center = _latestTarget() ?? const LatLng(28.6139, 77.2090);
    final lineFeatures = MapLibreRouteHelper.buildLineFeatures(widget.points);
    final markerFeatures = MapLibreRouteHelper.buildMarkerFeatures(
      points: widget.points,
      liveLocation: widget.liveLocation,
    );

    return ClipRRect(
      borderRadius: widget.borderRadius,
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: ColoredBox(
          color: _charcoal,
          child: Stack(
            children: [
              if (widget.testMapOverride != null)
                widget.testMapOverride!(
                  context,
                  _isFollowing,
                  _mapUnavailable,
                  () => _handleMapError('Simulated tile failure'),
                  _handleUserGesture,
                )
              else
                MapLibreMap(
                  options: MapOptions(
                    style: MapStyle.url(widget.styleUrl),
                    initCamera: CameraUpdate.position(
                      center: Geographic(
                        lon: center.longitude,
                        lat: center.latitude,
                      ),
                      zoom: 16.0,
                    ),
                    gestures: widget.interactive
                        ? const MapGestures()
                        : const MapGestures.none(),
                  ),
                  onMapCreated: (controller) {
                    _controller = controller;
                  },
                  onCameraMoveStart: (event) {
                    if (event.reason == CameraChangeReason.gesture) {
                      _handleUserGesture();
                    }
                  },
                  onError: (event) {
                    _handleMapError(event.message);
                  },
                  layers: [
                    if (lineFeatures.isNotEmpty) ...[
                      PolylineLayer(
                        id: 'poc_route_glow',
                        polylines: lineFeatures,
                        color: const .literal(_lime),
                        opacity: const .literal(0.28),
                        width: const .literal(9.0),
                      ),
                      PolylineLayer(
                        id: 'poc_route_core',
                        polylines: lineFeatures,
                        color: const .literal(_lime),
                        width: const .literal(4.5),
                      ),
                    ],
                    if (markerFeatures.isNotEmpty)
                      CircleLayer(
                        id: 'poc_live_marker',
                        points: markerFeatures,
                        radius: const .literal(7.0),
                        color: const .literal(_lime),
                        strokeWidth: const .literal(2.5),
                        strokeColor: const .literal(_charcoal),
                      ),
                  ],
                  children: const [
                    SourceAttribution(
                      alignment: Alignment.bottomRight,
                      showMapLibre: true,
                    ),
                  ],
                ),
              if (_mapUnavailable)
                Positioned(
                  top: 10,
                  left: 10,
                  right: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xCC181B20),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                    child: Text(
                      'Map tiles unavailable — GPS route still tracked'
                      '${_lastErrorMessage != null ? ' ($_lastErrorMessage)' : ''}',
                      style: const TextStyle(
                        color: Color(0xFFE5E7EB),
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 8,
                bottom: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'OpenFreeMap © OpenMapTiles Data from OpenStreetMap',
                    style: TextStyle(color: Colors.white70, fontSize: 10),
                  ),
                ),
              ),
              if (widget.showRecenterButton &&
                  widget.followUser &&
                  !_isFollowing)
                Positioned(
                  right: 12,
                  bottom: 36,
                  child: FloatingActionButton.small(
                    heroTag: 'poc_recenter_btn',
                    backgroundColor: const Color(0xFF181B20),
                    foregroundColor: _lime,
                    onPressed: _handleRecenter,
                    child: const Icon(Icons.my_location),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Isolated experimental screen to evaluate MapLibre with simulated route
/// progression, disconnected segments, follow mode, and tile-failure state.
class MapLibrePocScreen extends StatefulWidget {
  final Widget Function(
    BuildContext context,
    bool isFollowing,
    bool mapUnavailable,
    VoidCallback onSimulateError,
    VoidCallback onUserGesture,
  )?
  testMapOverride;

  const MapLibrePocScreen({super.key, this.testMapOverride});

  static final List<TrackedPoint> sampleRoute = [
    const TrackedPoint(lat: 28.6139, lng: 77.2090, timestampEpochMs: 1000),
    const TrackedPoint(lat: 28.6146, lng: 77.2095, timestampEpochMs: 12000),
    const TrackedPoint(lat: 28.6154, lng: 77.2102, timestampEpochMs: 24000),
    // Segment 1 after simulated pause / outage
    const TrackedPoint(
      lat: 28.6164,
      lng: 77.2112,
      timestampEpochMs: 50000,
      isSegmentBreak: true,
    ),
    const TrackedPoint(lat: 28.6172, lng: 77.2118, timestampEpochMs: 62000),
    const TrackedPoint(lat: 28.6180, lng: 77.2125, timestampEpochMs: 74000),
  ];

  @override
  State<MapLibrePocScreen> createState() => _MapLibrePocScreenState();
}

class _MapLibrePocScreenState extends State<MapLibrePocScreen> {
  int _visibleCount = 3;
  bool _simulateOffline = false;

  @override
  Widget build(BuildContext context) {
    final visiblePoints = MapLibrePocScreen.sampleRoute
        .take(_visibleCount)
        .toList(growable: false);

    return Scaffold(
      backgroundColor: const Color(0xFF0B0D0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF101214),
        foregroundColor: Colors.white,
        title: const Text('MapLibre PoC (Experimental)'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: MapLibrePocMapWidget(
                points: visiblePoints,
                height: double.infinity,
                followUser: true,
                showRecenterButton: true,
                simulateTileFailure: _simulateOffline,
                testMapOverride: widget.testMapOverride,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Points: ${visiblePoints.length}/${MapLibrePocScreen.sampleRoute.length} • '
              'Segments: ${GpsFilter.splitSegments(visiblePoints).length}',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  onPressed:
                      _visibleCount < MapLibrePocScreen.sampleRoute.length
                      ? () => setState(() => _visibleCount++)
                      : null,
                  child: const Text('Step Route'),
                ),
                OutlinedButton(
                  onPressed: () => setState(() => _visibleCount = 2),
                  child: const Text('Reset'),
                ),
                OutlinedButton(
                  onPressed: () =>
                      setState(() => _simulateOffline = !_simulateOffline),
                  child: Text(
                    _simulateOffline ? 'Restore Tiles' : 'Simulate Offline',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
