import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/services/geo_utils.dart';
import 'package:freeway/services/route_explain.dart';
import 'package:latlong2/latlong.dart';

/// Punti in fila verso est, a circa 10 m l'uno dall'altro (200 m in tutto).
final points = [
  for (var i = 0; i <= 20; i++) LatLng(45.54, 10.22 + i * 0.000128),
];

RouteOption route({List<RouteWarning> warnings = const []}) => RouteOption(
  points: points,
  distance: 200,
  duration: 150,
  steps: const [],
  index: 0,
)..warnings = warnings;

void main() {
  group('segni degli avvisi sulla mappa', () {
    test('icona della salita nel punto giusto (±20 m)', () {
      final measure = PolylineMeasure(points);
      final marks = warningMapMarks(
        route(
          warnings: [
            RouteWarning(
              RouteWarningKind.steepUp,
              80,
              segments: [
                WarningSegment(
                  fromIndex: 5,
                  toIndex: 13,
                  from: measure.alongAtIndex(5),
                  to: measure.alongAtIndex(13),
                  value: 4,
                ),
              ],
            ),
          ],
        ),
      );
      final mark = marks.single;
      expect(mark.kind, RouteWarningKind.steepUp);
      // Metà del tratto, a circa 90 m dalla partenza.
      expect(haversineDistance(mark.center, measure.pointAt(90)), lessThan(20));
      expect(
        haversineDistance(mark.points.first, measure.pointAt(50)),
        lessThan(20),
      );
      expect(
        haversineDistance(mark.points.last, measure.pointAt(130)),
        lessThan(20),
      );
      expect(mark.points.length, greaterThanOrEqualTo(2));
    });

    test('cordoli: icona alla posizione, senza linea', () {
      final measure = PolylineMeasure(points);
      final marks = warningMapMarks(
        route(
          warnings: const [
            RouteWarning(
              RouteWarningKind.highKerb,
              0,
              detail: 'da salire di 5 cm',
              positions: [120],
            ),
          ],
        ),
      );
      final mark = marks.single;
      expect(mark.points, isEmpty);
      expect(
        haversineDistance(mark.center, measure.pointAt(120)),
        lessThan(20),
      );
      expect(mark.along, 120);
    });

    test('i segni sono in ordine di distanza dalla partenza', () {
      final marks = warningMapMarks(
        route(
          warnings: const [
            RouteWarning(
              RouteWarningKind.steepUp,
              40,
              segments: [
                WarningSegment(
                  fromIndex: 12,
                  toIndex: 16,
                  from: 120,
                  to: 160,
                  value: 4,
                ),
              ],
            ),
            RouteWarning(
              RouteWarningKind.steps,
              10,
              segments: [
                WarningSegment(fromIndex: 2, toIndex: 3, from: 20, to: 30),
              ],
            ),
          ],
        ),
      );
      expect(marks.map((m) => m.kind), [
        RouteWarningKind.steps,
        RouteWarningKind.steepUp,
      ]);
    });

    test('percorso senza punti o senza avvisi: nessun segno', () {
      expect(warningMapMarks(route()), isEmpty);
      final empty = RouteOption(
        points: const [],
        distance: 0,
        duration: 0,
        steps: const [],
        index: 0,
      )..warnings = const [RouteWarning(RouteWarningKind.steps, 5)];
      expect(warningMapMarks(empty), isEmpty);
    });
  });
}
