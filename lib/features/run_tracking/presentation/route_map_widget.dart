import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../domain/gps_filter.dart';

/// Reusable map widget powered by flutter_map + OpenStreetMap tiles.
/// Supports live follow-user camera tracking, segment-broken polylines,
/// dark athletic styling (`darkModeTilesContainerBuilder`), and recenter control.
class RouteMapWidget extends StatefulWidget {
  final List<TrackedPoint> points;
  final double height;
  final bool interactive;
  final LatLng? fallbackCenter;
  final BorderRadius borderRadius;
  final TileProvider? tileProvider;
  final bool darkMode;
  final bool followUser;
  final bool showRecenterButton;
  final LatLng? liveLocation;
  final MapController? controller;

  const RouteMapWidget({
    super.key,
    required this.points,
    this.height = 200,
    this.interactive = true,
    this.fallbackCenter,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.tileProvider,
    this.darkMode = false,
    this.followUser = false,
    this.showRecenterButton = false,
    this.liveLocation,
    this.controller,
  });

  @override
  State<RouteMapWidget> createState() => _RouteMapWidgetState();
}

class _RouteMapWidgetState extends State<RouteMapWidget> {
  static const String _cartoKey = String.fromEnvironment('CARTO_API_KEY');
  static const Color _lime = Color(0xFFD4FF00);
  static const Color _teal = Color(0xFF0F766E);

  late final MapController _internalController;
  bool _ownsController = false;
  bool _isFollowing = true;
  bool _mapReady = false;
  bool _tileUnavailable = false;
  int _tileErrorCount = 0;
  double _zoom = 16.0;

  MapController get _mapController => widget.controller ?? _internalController;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _internalController = MapController();
      _ownsController = true;
    }
    _isFollowing = widget.followUser;
  }

  @override
  void didUpdateWidget(covariant RouteMapWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.followUser && !oldWidget.followUser) {
      _isFollowing = true;
    }
    if (_mapReady && widget.followUser && _isFollowing) {
      final target = _latestTarget();
      final prevTarget =
          oldWidget.liveLocation ??
          (oldWidget.points.isNotEmpty
              ? LatLng(oldWidget.points.last.lat, oldWidget.points.last.lng)
              : null);
      if (target != null && target != prevTarget) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _mapReady) {
            _mapController.move(target, _zoom);
          }
        });
      }
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _internalController.dispose();
    }
    super.dispose();
  }

  LatLng? _latestTarget() {
    if (widget.liveLocation != null) return widget.liveLocation;
    if (widget.points.isNotEmpty) {
      final p = widget.points.last;
      return LatLng(p.lat, p.lng);
    }
    return null;
  }

  void _recenter() {
    final target = _latestTarget() ?? widget.fallbackCenter;
    setState(() => _isFollowing = true);
    if (target != null && _mapReady) {
      _mapController.move(target, _zoom);
    }
  }

  @override
  Widget build(BuildContext context) {
    final segments = GpsFilter.splitSegments(widget.points);
    final allLatLngs = widget.points.map((p) => LatLng(p.lat, p.lng)).toList();

    final center = widget.followUser
        ? (_latestTarget() ??
              widget.fallbackCenter ??
              const LatLng(28.6139, 77.2090))
        : (allLatLngs.isNotEmpty
              ? allLatLngs[allLatLngs.length ~/ 2]
              : (widget.fallbackCenter ?? const LatLng(28.6139, 77.2090)));

    final bounds = !widget.followUser && allLatLngs.length >= 2
        ? LatLngBounds.fromPoints(allLatLngs)
        : null;

    final routeColor = widget.darkMode ? _lime : _teal;
    final useCartoDark = widget.darkMode && _cartoKey.isNotEmpty;
    final tileUrl = useCartoDark
        ? 'https://basemaps.cartocdn.com/rastertiles/dark_all/{z}/{x}/{y}.png?key=$_cartoKey'
        : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
    final attributionText = useCartoDark
        ? '© OpenStreetMap contributors • CARTO'
        : '© OpenStreetMap contributors';

    final livePos = _latestTarget();

    return ClipRRect(
      borderRadius: widget.borderRadius,
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: Stack(
          children: [
            FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                backgroundColor: widget.darkMode
                    ? const Color(0xFF101214)
                    : const Color(0xFFF3F4F6),
                initialCenter: center,
                initialZoom: _zoom,
                initialCameraFit: bounds != null
                    ? CameraFit.bounds(
                        bounds: bounds,
                        padding: const EdgeInsets.all(28),
                        maxZoom: 17.0,
                      )
                    : null,
                onMapReady: () {
                  _mapReady = true;
                },
                onPositionChanged: (camera, hasGesture) {
                  _zoom = camera.zoom;
                  if (hasGesture && widget.followUser && _isFollowing) {
                    setState(() => _isFollowing = false);
                  }
                },
                interactionOptions: InteractionOptions(
                  flags: widget.interactive
                      ? InteractiveFlag.all
                      : InteractiveFlag.none,
                ),
              ),
              children: [
                TileLayer(
                  urlTemplate: tileUrl,
                  userAgentPackageName: 'com.example.my_fitness_app',
                  tileProvider: widget.tileProvider,
                  tileBuilder: widget.darkMode && !useCartoDark
                      ? darkModeTileBuilder
                      : null,
                  errorTileCallback: (tile, error, stackTrace) {
                    _tileErrorCount++;
                    if (!_tileUnavailable && _tileErrorCount >= 3 && mounted) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted && !_tileUnavailable) {
                          setState(() => _tileUnavailable = true);
                        }
                      });
                    }
                  },
                ),
                if (segments.any((s) => s.length >= 2))
                  PolylineLayer(
                    polylines: [
                      if (widget.darkMode)
                        for (final seg in segments)
                          if (seg.length >= 2)
                            Polyline(
                              points: seg
                                  .map((p) => LatLng(p.lat, p.lng))
                                  .toList(),
                              strokeWidth: 9.0,
                              color: _lime.withValues(alpha: 0.28),
                            ),
                      for (final seg in segments)
                        if (seg.length >= 2)
                          Polyline(
                            points: seg
                                .map((p) => LatLng(p.lat, p.lng))
                                .toList(),
                            strokeWidth: 4.5,
                            color: routeColor,
                          ),
                    ],
                  ),
                if (allLatLngs.isNotEmpty || livePos != null)
                  MarkerLayer(
                    markers: [
                      if (allLatLngs.isNotEmpty)
                        Marker(
                          point: allLatLngs.first,
                          width: 28,
                          height: 28,
                          child: Icon(
                            widget.followUser
                                ? Icons.flag_rounded
                                : Icons.location_on,
                            color: widget.followUser
                                ? const Color(0xFFFB7185)
                                : routeColor,
                            size: 26,
                          ),
                        ),
                      if (!widget.followUser && allLatLngs.length >= 2)
                        Marker(
                          point: allLatLngs.last,
                          width: 28,
                          height: 28,
                          child: const Icon(
                            Icons.flag_circle,
                            color: Colors.deepOrange,
                            size: 26,
                          ),
                        ),
                      if (widget.followUser && livePos != null)
                        Marker(
                          point: livePos,
                          width: 30,
                          height: 30,
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _lime.withValues(alpha: 0.28),
                            ),
                            alignment: Alignment.center,
                            child: Container(
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _lime,
                                border: Border.all(
                                  color: const Color(0xFF101214),
                                  width: 2.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
            if (_tileUnavailable && widget.interactive)
              Positioned(
                top: 10,
                left: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xCC181B20),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.12),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.cloud_off_rounded,
                        size: 13,
                        color: Colors.white70,
                      ),
                      SizedBox(width: 6),
                      Text(
                        'Map tiles offline — GPS route active',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (widget.showRecenterButton)
              Positioned(
                right: 12,
                bottom: 28,
                child: Material(
                  color: widget.darkMode
                      ? const Color(0xDD181B20)
                      : Colors.white.withValues(alpha: 0.92),
                  shape: CircleBorder(
                    side: BorderSide(
                      color: _isFollowing
                          ? routeColor.withValues(alpha: 0.7)
                          : Colors.grey.withValues(alpha: 0.4),
                    ),
                  ),
                  elevation: 3,
                  child: IconButton(
                    tooltip: 'Recenter Map',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      _isFollowing
                          ? Icons.my_location
                          : Icons.location_searching,
                      size: 18,
                      color: _isFollowing
                          ? routeColor
                          : (widget.darkMode ? Colors.white70 : Colors.black87),
                    ),
                    onPressed: _recenter,
                  ),
                ),
              ),
            Positioned(
              right: 8,
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: widget.darkMode
                      ? const Color(0xBB101214)
                      : Colors.white.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  attributionText,
                  style: TextStyle(
                    fontSize: 9,
                    color: widget.darkMode ? Colors.white70 : Colors.black87,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
