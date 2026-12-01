import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/services/geo_utils.dart';
import 'package:freeway/services/route_cost.dart';
import 'package:freeway/services/route_cost_tuning.dart';
import 'package:freeway/services/traffic_service.dart';
import 'package:latlong2/latlong.dart';

// Percorsi di prova verso nord: nessun dato reale. Lungo un meridiano un
// metro vale sempre 1/111194,93 di grado, quindi le lunghezze sono esatte
// (qualche micrometro in meno, per non creare un pezzo in più).
const origin = LatLng(45.54, 10.22);
LatLng north(double meters) => LatLng(45.54 + meters / 111194.93, 10.22);

RouteOption straight(
  double meters,
  double seconds, {
  RouteDataLevel? level = RouteDataLevel.complete,
  List<RouteWarning> warnings = const [],
  List<ObstacleOnRoute> obstacles = const [],
  List<TerrainSpan> spans = const [],
  int blocking = 0,
}) => RouteOption(
  points: [origin, north(meters)],
  distance: meters,
  duration: seconds,
  steps: const [],
  index: 0,
)
  ..dataLevel = level
  ..warnings = warnings
  ..obstaclesOnRoute = obstacles
  ..terrainSpans = spans
  ..blockingCount = blocking;

const potholes = 'Buche o pavimentazione accidentata';
const signage = 'Mancanza di segnaletica adeguata';
const step = 'Gradino che rende impossibile il passaggio';

ObstacleOnRoute hit(
  String id,
  String type,
  double along, {
  bool blocks = false,
}) => ObstacleOnRoute(
  Obstacle(id: id, position: north(along), type: type),
  along,
  2,
  blocks: blocks,
);

void main() {
  group('Tobler', () {
    test('vale 1 in piano, il massimo a -5% e cala in salita', () {
      expect(toblerFactor(0), closeTo(1.0, 1e-9));
      expect(toblerFactor(-0.05), closeTo(1.1912, 1e-4));
      expect(toblerFactor(0.05), closeTo(0.8395, 1e-4));
      expect(toblerFactor(-0.10), closeTo(1.0, 1e-9));
      expect(toblerFactor(0.085), closeTo(0.7427, 1e-4));
      // Sulla griglia da -20% a +20% il massimo è a -5%.
      var best = -0.20;
      for (var i = 0; i <= 160; i++) {
        final slope = -0.20 + i * 0.0025;
        if (toblerFactor(slope) > toblerFactor(best)) best = slope;
      }
      expect(best, closeTo(RouteCostTuning.toblerPeakSlope, 1e-9));
    });

    test('pendenza tipica di ogni classe, con il segno', () {
      expect(slopeOfClass(0), 0);
      expect(slopeOfClass(3), 0.085);
      expect(slopeOfClass(-2), -0.055);
      expect(slopeOfClass(5), 0.18);
      expect(slopeOfClass(-7), -0.18);
    });
  });

  group('costo', () {
    test('tempo con la pendenza: 100 m in salita al 7-10%', () {
      final route = straight(
        1000,
        900,
        spans: const [TerrainSpan(TerrainKind.slope, 0, 100, value: 3)],
      );
      // 900 m a 1,11 m/s (810 s) più 100 m a 1,11 × 0,7427 m/s (121 s).
      expect(route.cost.moveSeconds, 931);
      expect(
        route.cost.debugText,
        'move 931 · ostacoli 0 · avvisi 0 · traffico 0 · dati 0 · '
        'peggiore 0 · fascia 0',
      );
      // Senza dati di pendenza il tempo è la durata.
      expect(straight(1000, 900).cost.moveSeconds, 900);
    });

    test('ostacoli secondo la gravità', () {
      final pothole = straight(
        470,
        400,
        obstacles: [hit('p', potholes, 235)],
      ).cost;
      expect(pothole.obstacleSeconds, 60);
      expect(pothole.worstSeconds, 0);
      expect(pothole.total, 460);

      final sign = straight(470, 400, obstacles: [hit('s', signage, 235)]);
      expect(sign.cost.obstacleSeconds, 0);
      expect(sign.cost.total, 400);

      final blocked = straight(
        470,
        400,
        obstacles: [hit('g', step, 235, blocks: true)],
        blocking: 1,
      ).cost;
      expect(blocked.obstacleSeconds, 2400);
      // Il tratto peggiore è 0%: sotto la soglia del 30%.
      expect(blocked.worstSeconds, 600);
      expect(blocked.penaltySeconds, 3000);
      expect(blocked.total, 3400);

      // Un gradino tolto da «Ostacoli che non posso superare» rallenta.
      final allowed = straight(470, 400, obstacles: [hit('g', step, 235)]);
      expect(allowed.cost.obstacleSeconds, 60);
    });

    test('a piedi bloccano solo i «blocca», anche se si contano tutti', () {
      // A piedi blockingCount conta tutti gli ostacoli sul percorso.
      final pothole = straight(
        470,
        400,
        level: null,
        obstacles: [hit('p', potholes, 235)],
        blocking: 1,
      ).cost;
      expect(pothole.obstacleSeconds, 60);
      expect(pothole.worstSeconds, 0);
      final both = straight(
        470,
        400,
        level: null,
        obstacles: [hit('g', step, 100, blocks: true), hit('p', potholes, 235)],
        blocking: 2,
      ).cost;
      expect(both.obstacleSeconds, 2400 + 60);
      // Uno contato in più senza posizione blocca.
      final extra = straight(
        470,
        400,
        level: null,
        obstacles: [hit('p', potholes, 235)],
        blocking: 2,
      ).cost;
      expect(extra.obstacleSeconds, 2400 + 60);
    });

    test('avvisi, traffico e dati parziali', () {
      final cost = straight(
        1000,
        900,
        level: RouteDataLevel.partial,
        warnings: const [
          RouteWarning(RouteWarningKind.roughSurface, 30),
          RouteWarning(RouteWarningKind.busyRoad, 0, count: 2),
          RouteWarning(RouteWarningKind.moderateSlope, 100),
        ],
      ).cost;
      expect(cost.warningSeconds, 30);
      expect(cost.trafficSeconds, 90);
      expect(cost.dataSeconds, 60);
      expect(cost.worstSeconds, 0);
      expect(cost.total, 900 + 30 + 90 + 60);
    });

    test('400 m con una buca battono 3 km senza ostacoli', () {
      final long = straight(3000, 2700);
      final short = straight(
        400,
        360,
        obstacles: [hit('p', potholes, 200)],
      );
      final routes = [long, short];
      sortByCost(routes);
      expect(routes, [short, long]);
      expect(long.cost.total, 2700);
      expect(short.cost.total, 420);
      expect(short.accessibility!.worst, 50);
    });

    test('fasce: dati verificati e limiti contano più di tutto', () {
      final verified = straight(2000, 2000);
      final unverified = straight(300, 300, level: RouteDataLevel.unverified);
      final routes = [unverified, verified];
      sortByCost(routes);
      expect(routes, [verified, unverified]);

      const steep = [RouteWarning(RouteWarningKind.steepUp, 5, limit: '7%')];
      final within = straight(900, 900);
      final over = straight(300, 300, warnings: steep);
      final byLimits = [over, within];
      sortByCost(byLimits);
      expect(byLimits, [within, over]);

      expect(verified.cost.tier, 0);
      expect(over.cost.tier, 1);
      expect(unverified.cost.tier, 2);
      expect(
        straight(
          300,
          300,
          level: RouteDataLevel.unverified,
          warnings: steep,
        ).cost.tier,
        3,
      );
      expect(unverified.cost.total, 200300);
      // Le penalità non superano mai una fascia.
      final huge = straight(1000, 900, blocking: 60);
      expect(huge.cost.softSeconds, greaterThan(100000));
      expect(huge.cost.total, RouteCostTuning.tierSeconds - 1);
    });

    test('«blocca» su tutti: vince chi ne ha meno, poi il più corto', () {
      final a = straight(500, 500, blocking: 1);
      final b = straight(800, 800, blocking: 1);
      final c = straight(900, 900, blocking: 2);
      final routes = [c, b, a];
      sortByCost(routes);
      expect(routes, [a, b, c]);
      expect(a.cost.total, 3500);
      expect(b.cost.total, 3800);
      expect(c.cost.total, 6300);
    });

    test('l\'ordine non dipende dall\'ordine d\'ingresso', () {
      final a = straight(500, 500);
      final b = straight(600, 600);
      final c = straight(700, 700);
      for (final permutation in [
        [a, b, c],
        [a, c, b],
        [b, a, c],
        [b, c, a],
        [c, a, b],
        [c, b, a],
      ]) {
        final routes = List.of(permutation);
        sortByCost(routes);
        expect(routes, [a, b, c]);
      }
      // Percorsi identici restano nell'ordine in cui sono arrivati.
      final x = straight(500, 500);
      final y = straight(500, 500);
      final z = straight(500, 500);
      for (final permutation in [
        [x, y, z],
        [z, y, x],
        [y, z, x],
      ]) {
        final routes = List.of(permutation);
        sortByCost(routes);
        expect(routes, permutation);
      }
      expect(compareByCost(x, y, 0, 1), lessThan(0));
      expect(compareByCost(x, y, 1, 0), greaterThan(0));
    });

    test('a parità di costo vince il tratto peggiore migliore', () {
      // 600 s più una buca (60 s) contro 660 s senza ostacoli.
      final bumpy = straight(500, 600, obstacles: [hit('p', potholes, 250)]);
      final clean = straight(500, 660);
      expect(bumpy.cost.total, clean.cost.total);
      expect(bumpy.accessibility!.worst, 50);
      final routes = [bumpy, clean];
      sortByCost(routes);
      expect(routes, [clean, bumpy]);
    });

    test('i pesi restano in ordine: traffico < lavori < blocca < gradini', () {
      expect(
        TrafficService.maxPoints * RouteCostTuning.trafficSecondsPerPoint,
        lessThan(RouteCostTuning.constructionSeconds),
      );
      expect(
        RouteCostTuning.constructionSeconds,
        lessThan(RouteCostTuning.blockingObstacleSeconds),
      );
      expect(
        RouteCostTuning.blockingObstacleSeconds,
        lessThan(RouteCostTuning.stepsSeconds),
      );
    });
  });

  group('spiegazione', () {
    final chosen = straight(690, 621);

    test('i minuti in più per evitare gli ostacoli', () {
      final reference = straight(
        470,
        423,
        obstacles: [
          hit('g', step, 100, blocks: true),
          hit('p', potholes, 300),
          // La segnaletica non si «evita».
          hit('s', signage, 400),
        ],
        blocking: 1,
      );
      // 198 s in più: 4 minuti per eccesso.
      expect(
        costExplanation(chosen, [chosen, reference]),
        '+4 min per evitare 2 ostacoli',
      );
      // Il percorso più veloce non ha niente da spiegare.
      expect(costExplanation(reference, [chosen, reference]), isNull);
      expect(costExplanation(chosen, [chosen]), isNull);
    });

    test('gradini, limiti e fondo sconnesso', () {
      final stairs = straight(
        470,
        423,
        warnings: const [RouteWarning(RouteWarningKind.steps, 10)],
      );
      expect(
        costExplanation(chosen, [chosen, stairs]),
        '+4 min per evitare gradini',
      );
      final steep = straight(
        470,
        423,
        warnings: const [
          RouteWarning(RouteWarningKind.steepUp, 40, limit: '7%'),
        ],
      );
      expect(
        costExplanation(chosen, [steep, chosen]),
        '+4 min per restare nei tuoi limiti',
      );
      final gravel = straight(
        470,
        423,
        warnings: const [RouteWarning(RouteWarningKind.roughSurface, 50)],
      );
      expect(
        costExplanation(chosen, [chosen, gravel]),
        '+4 min per evitare fondo sconnesso',
      );
      // Più lento senza un motivo noto: niente spiegazione.
      expect(costExplanation(chosen, [chosen, straight(470, 423)]), isNull);
    });
  });

  group('accessibilità per pezzi', () {
    test('un solo gradino: media alta, tratto peggiore a 0', () {
      final route = straight(
        1000,
        900,
        spans: const [TerrainSpan(TerrainKind.steps, 481, 489)],
      );
      final pieces = ratePieces(route);
      expect(pieces, hasLength(50));
      final accessibility = route.accessibility!;
      expect(accessibility.average, 98);
      expect(accessibility.worst, 0);
      expect(accessibility.reason, StretchReason.steps);
      final stretch = accessibility.stretch!;
      expect(stretch.from, closeTo(480, 0.01));
      expect(stretch.to, closeTo(500, 0.01));
      expect(stretch.along, closeTo(490, 0.01));
      expect(stretch.reason, StretchReason.steps);
      expect(stretch.reason.label, 'gradini o scale');
      expect(haversineDistance(stretch.center, north(490)), lessThan(0.1));
      expect(stretch.points.first.latitude, closeTo(north(480).latitude, 1e-7));
      expect(stretch.points.last.latitude, closeTo(north(500).latitude, 1e-7));
    });

    test('una buca a metà di 470 m (24 pezzi)', () {
      final route = straight(470, 400, obstacles: [hit('p', potholes, 235)]);
      expect(ratePieces(route), hasLength(24));
      expect(route.accessibility!.average, 98);
      expect(route.accessibility!.worst, 50);
      expect(route.accessibility!.stretch!.detail, potholes);

      final blocked = straight(
        470,
        400,
        obstacles: [hit('g', step, 235, blocks: true)],
        blocking: 1,
      );
      expect(blocked.accessibility!.average, 96);
      expect(blocked.accessibility!.worst, 0);
      expect(
        blocked.accessibility!.reason,
        StretchReason.blockingObstacle,
      );
      expect(blocked.accessibilityScore, 96);
    });

    test('pendenza oltre i limiti all\'inizio: tratto di due pezzi', () {
      final route = straight(
        1000,
        900,
        spans: const [
          TerrainSpan(TerrainKind.slope, 0, 39, value: 4, overLimit: true),
        ],
      );
      final accessibility = route.accessibility!;
      expect(accessibility.average, 97);
      expect(accessibility.worst, 20);
      expect(accessibility.stretch!.from, 0);
      expect(accessibility.stretch!.to, closeTo(40, 0.01));
      expect(accessibility.stretch!.reason, StretchReason.slopeOverLimit);
      expect(accessibility.stretch!.detail, 'salita 10–16%');
    });

    test('un cordolo oltre i limiti con la sua posizione', () {
      final route = straight(
        1000,
        900,
        warnings: const [
          RouteWarning(
            RouteWarningKind.highKerb,
            0,
            count: 1,
            limit: '3 cm',
            detail: 'da scendere di 4 cm',
            positions: [105],
          ),
        ],
      );
      expect(route.accessibility!.average, 98);
      expect(route.accessibility!.worst, 10);
      expect(route.accessibility!.stretch!.from, closeTo(100, 0.01));
      expect(route.accessibility!.stretch!.detail, 'da scendere di 4 cm');
    });

    test('avvisi senza posizione: media più bassa, tratto non noto', () {
      final stairs = straight(
        200,
        160,
        warnings: const [RouteWarning(RouteWarningKind.steps, 10)],
      );
      expect(stairs.accessibility!.average, 95);
      expect(stairs.accessibility!.worst, 0);
      expect(stairs.accessibility!.stretch, isNull);
      expect(stairs.accessibility!.reason, StretchReason.steps);

      final gravel = straight(
        200,
        160,
        warnings: const [RouteWarning(RouteWarningKind.roughSurface, 30)],
      );
      expect(gravel.accessibility!.average, 94);
      expect(gravel.accessibility!.worst, 60);
      expect(gravel.accessibility!.stretch, isNull);
    });

    test('salita ripida senza tratto: 20 oltre i limiti, se no 65', () {
      // Senza limiti personali (a piedi) «ripida» è oltre il 7%: classe 3.
      final standard = straight(
        200,
        160,
        level: null,
        warnings: const [RouteWarning(RouteWarningKind.steepUp, 40)],
      );
      // 100 − 40 × 35 / 200 = 93.
      expect(standard.accessibility!.average, 93);
      expect(standard.accessibility!.worst, 65);
      expect(standard.accessibility!.reason, StretchReason.slope);
      expect(standard.cost.worstSeconds, 0);
      expect(standard.cost.warningSeconds, 400);

      final over = straight(
        200,
        160,
        warnings: const [
          RouteWarning(RouteWarningKind.steepUp, 40, limit: '7%'),
        ],
      );
      // 100 − 40 × 80 / 200 = 84, sotto il 30%: 600 s in più.
      expect(over.accessibility!.average, 84);
      expect(over.accessibility!.worst, 20);
      expect(over.accessibility!.reason, StretchReason.slopeOverLimit);
      expect(over.cost.worstSeconds, 600);
      expect(over.cost.tier, 1);
    });

    test('non verificato: nessun punteggio; a piedi sì', () {
      final unverified = straight(470, 400, level: RouteDataLevel.unverified);
      expect(unverified.accessibility, isNull);
      expect(unverified.accessibilityScore, isNull);
      expect(unverified.cost.worstSeconds, 0);

      final walking = straight(
        470,
        400,
        level: null,
        obstacles: [hit('p', potholes, 235)],
      );
      expect(walking.accessibility!.worst, 50);
      final clean = straight(470, 400, level: null).accessibility!;
      expect(clean.average, 100);
      expect(clean.worst, 100);
      expect(clean.stretch, isNull);
      expect(clean.reason, isNull);
    });

    test('in auto contano solo i pezzi dopo il parcheggio', () {
      final car =
          RouteOption(
              points: [origin, north(1000), north(1000), north(1200)],
              distance: 1200,
              duration: 400,
              steps: const [],
              index: 0,
            )
            ..driveEndIndex = 1
            ..walkDistance = 200
            ..walkDuration = 150
            ..dataLevel = RouteDataLevel.complete
            ..terrainSpans = const [
              TerrainSpan(TerrainKind.slope, 1000, 1100, value: 3),
            ];
      final pieces = ratePieces(car);
      expect(pieces, hasLength(10));
      expect(pieces.first.from, closeTo(1000, 0.01));
      expect(pieces.last.to, closeTo(1200, 0.01));
      // 250 s in auto, 100 m in piano e 100 m in salita a 1,33 m/s.
      expect(car.cost.moveSeconds, 426);

      // Senza parcheggio tutto il percorso è in auto: nessun pezzo.
      final driveOnly =
          RouteOption(
              points: [origin, north(1000)],
              distance: 1000,
              duration: 100,
              steps: const [],
              index: 0,
            )
            ..driveEndIndex = 1;
      expect(ratePieces(driveOnly), isEmpty);
      expect(driveOnly.accessibility!.worst, 100);
      expect(driveOnly.cost.moveSeconds, 100);
    });

    test('meno di due punti: nessun pezzo', () {
      final point = RouteOption(
        points: const [origin],
        distance: 0,
        duration: 0,
        steps: const [],
        index: 0,
      );
      expect(ratePieces(point), isEmpty);
      expect(point.accessibility!.average, 100);
      expect(point.cost.total, 0);
    });

    test('sostituendo gli avvisi l\'accessibilità si aggiorna', () {
      final route = straight(200, 160);
      expect(route.accessibility!.average, 100);
      expect(route.cost.total, 160);
      route.warnings = const [RouteWarning(RouteWarningKind.steps, 10)];
      expect(route.accessibility!.average, 95);
      expect(route.cost.warningSeconds, 3600);
      route.dataLevel = RouteDataLevel.unverified;
      expect(route.accessibility, isNull);
      expect(route.cost.tier, 2);
    });
  });
}
