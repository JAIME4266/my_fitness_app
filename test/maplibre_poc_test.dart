import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:my_fitness_app/features/run_tracking/presentation/experimental/maplibre_poc_screen.dart';
import 'package:my_fitness_app/features/run_tracking/presentation/route_map_widget.dart';
import 'package:my_fitness_app/features/run_tracking/presentation/run_map_adapter.dart';

void main() {
  group('Phase 4 — MapLibre PoC & RunMapAdapter', () {
    test('GeoJSON builder preserves disconnected route segments without bridging gaps', () {
      final geojson = MapLibreRouteHelper.buildGeoJsonFeatureCollection(
        MapLibrePocScreen.sampleRoute,
      );
      expect(geojson['type'], 'FeatureCollection');
      final features = geojson['features'] as List<dynamic>;
      expect(features.length, 2);

      final f0 = features[0] as Map<String, dynamic>;
      final f1 = features[1] as Map<String, dynamic>;
      expect(f0['id'], 'segment_0');
      expect(f1['id'], 'segment_1');
      expect((f0['geometry'] as Map)['type'], 'LineString');
      expect(((f0['geometry'] as Map)['coordinates'] as List).length, 3);
      expect(((f1['geometry'] as Map)['coordinates'] as List).length, 3);

      final lineFeatures = MapLibreRouteHelper.buildLineFeatures(
        MapLibrePocScreen.sampleRoute,
      );
      expect(lineFeatures.length, 2);
    });

    test('Current position marker helper prefers liveLocation and falls back to last point', () {
      final fromLast = MapLibreRouteHelper.buildMarkerFeatures(
        points: MapLibrePocScreen.sampleRoute,
      );
      expect(fromLast.length, 1);
      expect(fromLast.first.geometry?.position.y, closeTo(28.6180, 1e-4));

      final fromLive = MapLibreRouteHelper.buildMarkerFeatures(
        points: MapLibrePocScreen.sampleRoute,
        liveLocation: const LatLng(28.6200, 77.2150),
      );
      expect(fromLive.first.geometry?.position.y, closeTo(28.6200, 1e-4));
    });

    test('RunMapAdapter keeps FlutterMapAdapter as production RouteMapWidget and isolates MapLibrePocAdapter', () {
      const RunMapAdapter prodAdapter = FlutterMapAdapter();
      const RunMapAdapter expAdapter = MapLibrePocAdapter();

      expect(prodAdapter.engineName, 'flutter_map');
      expect(expAdapter.engineName, contains('maplibre'));

      expect(
        prodAdapter.buildMap(points: MapLibrePocScreen.sampleRoute),
        isA<RouteMapWidget>(),
      );
      expect(
        expAdapter.buildMap(points: MapLibrePocScreen.sampleRoute),
        isA<MapLibrePocMapWidget>(),
      );
    });

    testWidgets(
      'MapLibrePocScreen handles route progression, follow/recenter, attribution, offline failure, and disposal',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => MapLibrePocScreen(
                            testMapOverride:
                                (
                                  ctx,
                                  isFollowing,
                                  mapUnavailable,
                                  onSimulateError,
                                  onUserGesture,
                                ) {
                                  return Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          isFollowing
                                              ? 'FOLLOW_ON'
                                              : 'FOLLOW_PAUSED',
                                        ),
                                        TextButton(
                                          onPressed: onUserGesture,
                                          child: const Text('Pan Map'),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                          ),
                        ),
                      );
                    },
                    child: const Text('Open PoC'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open PoC'));
        await tester.pumpAndSettle();

        expect(find.text('MapLibre PoC (Experimental)'), findsOneWidget);
        expect(
          find.text('OpenFreeMap © OpenMapTiles Data from OpenStreetMap'),
          findsOneWidget,
        );
        expect(find.text('FOLLOW_ON'), findsOneWidget);
        expect(find.text('Points: 3/6 • Segments: 1'), findsOneWidget);

        // Step route into segment 2
        await tester.tap(find.text('Step Route'));
        await tester.pump();
        expect(find.text('Points: 4/6 • Segments: 2'), findsOneWidget);

        await tester.tap(find.text('Step Route'));
        await tester.pump();
        expect(find.text('Points: 5/6 • Segments: 2'), findsOneWidget);

        // Simulate user pan -> follow pauses and recenter appears
        await tester.tap(find.text('Pan Map'));
        await tester.pump();
        expect(find.text('FOLLOW_PAUSED'), findsOneWidget);
        expect(find.byIcon(Icons.my_location), findsOneWidget);

        // Recenter restores follow mode
        await tester.tap(find.byIcon(Icons.my_location));
        await tester.pump();
        expect(find.text('FOLLOW_ON'), findsOneWidget);

        // Simulate offline tile failure -> non-blocking banner, route still visible
        await tester.tap(find.text('Simulate Offline'));
        await tester.pump();
        expect(
          find.textContaining(
            'Map tiles unavailable — GPS route still tracked',
          ),
          findsOneWidget,
        );

        // Navigate back to verify clean disposal
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Open PoC'), findsOneWidget);
      },
    );
  });
}
