import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../domain/gps_filter.dart';
import 'route_map_widget.dart';

/// Minimal adapter interface allowing the production [FlutterMapAdapter]
/// and an experimental MapLibre implementation to coexist without coupling
/// the Run Tracker to a specific map engine.
abstract interface class RunMapAdapter {
  String get engineName;

  Widget buildMap({
    required List<TrackedPoint> points,
    double height = 200,
    bool interactive = true,
    LatLng? fallbackCenter,
    BorderRadius borderRadius = const BorderRadius.all(Radius.circular(16)),
    bool darkMode = false,
    bool followUser = false,
    bool showRecenterButton = false,
    LatLng? liveLocation,
  });
}

/// Production map adapter backed by the existing [RouteMapWidget] (`flutter_map`).
class FlutterMapAdapter implements RunMapAdapter {
  const FlutterMapAdapter();

  @override
  String get engineName => 'flutter_map';

  @override
  Widget buildMap({
    required List<TrackedPoint> points,
    double height = 200,
    bool interactive = true,
    LatLng? fallbackCenter,
    BorderRadius borderRadius = const BorderRadius.all(Radius.circular(16)),
    bool darkMode = false,
    bool followUser = false,
    bool showRecenterButton = false,
    LatLng? liveLocation,
  }) {
    return RouteMapWidget(
      points: points,
      height: height,
      interactive: interactive,
      fallbackCenter: fallbackCenter,
      borderRadius: borderRadius,
      darkMode: darkMode,
      followUser: followUser,
      showRecenterButton: showRecenterButton,
      liveLocation: liveLocation,
    );
  }
}
