import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/services/data_coverage.dart';
import 'package:freeway/services/geo_utils.dart';
import 'package:freeway/services/route_warnings.dart';
import 'package:latlong2/latlong.dart';

/// Punti in fila verso est, a circa 10 m l'uno dall'altro (200 m in tutto).
final points = [
  for (var i = 0; i <= 20; i++) LatLng(45.54, 10.22 + i * 0.000128),
];

final now = DateTime(2026, 12, 17, 12);

DateTime daysAgo(int days) => now.subtract(Duration(days: days));

/// Segnalazione di prova a [metersNorth] metri a nord del tracciato.
Obstacle report(
  String id, {
  double metersNorth = 10,
  DateTime? reportedAt,
  DateTime? confirmedAt,
  DateTime? resolvedAt,
  double lng = 10.2213,
}) => Obstacle(
  id: id,
  position: LatLng(45.54 + metersNorth / 110540, lng),
  type: 'Gradino che rende impossibile il passaggio',
  reportedAt: reportedAt,
  lastConfirmedAt: confirmedAt,
  resolvedAt: resolvedAt,
);

Map<String, dynamic> extra(List<List<int>> values) => {'values': values};

void main() {
  group('copertura per percorso (voce 8)', () {
    test('fondo noto per metà: 50%', () {
      final coverage = parseDataCoverage({
        'surface': extra([
          [0, 10, 0],
          [10, 20, 3],
        ]),
      }, points);
      expect(coverage.surface, closeTo(0.5, 0.02));
      expect(coverage.surfacePercent, 50);
    });

    test('senza extras la copertura è 0', () {
      final coverage = parseDataCoverage(const {}, points);
      expect(coverage.surface, 0);
      expect(coverage.surfacePercent, 0);
      expect(parseDataCoverage(const {}, const []).surfacePercent, 0);
    });

    test('centro e periferia danno percentuali diverse', () {
      final centre = parseDataCoverage({
        'surface': extra([
          [0, 20, 3],
        ]),
      }, points);
      final outskirts = parseDataCoverage({
        'surface': extra([
          [0, 5, 0],
          [5, 20, 3],
        ]),
      }, points);
      expect(centre.surfacePercent, 100);
      expect(outskirts.surfacePercent, 75);
    });

    test('range malformati si ignorano', () {
      final coverage = parseDataCoverage({
        'surface': {
          'values': [
            [0, 20],
            'x',
            [0, 10, 3],
          ],
        },
      }, points);
      expect(coverage.surfacePercent, 50);
    });

    test('testo della copertura', () {
      const coverage = RouteDataCoverage(surface: 0.45);
      expect(
        coverageText(coverage, 3),
        'Dati sul fondo per il 45% del tragitto · 3 controlli recenti',
      );
      expect(
        coverageText(coverage, 1),
        'Dati sul fondo per il 45% del tragitto · 1 controllo recente',
      );
      expect(
        coverageText(coverage, 0),
        'Dati sul fondo per il 45% del tragitto · nessun controllo recente',
      );
    });

    test('conta segnalazioni e conferme degli ultimi 30 giorni entro 30 m', () {
      final docs = [
        report('vicina', metersNorth: 10, reportedAt: daysAgo(5)),
        report(
          'confermata',
          metersNorth: 20,
          reportedAt: daysAgo(60),
          confirmedAt: daysAgo(3),
          lng: 10.2220,
        ),
        report('lontana', metersNorth: 50, reportedAt: daysAgo(1)),
      ];
      expect(recentChecksAlong(points, docs, now), 2);
    });

    test('fuori finestra o troppo lontano non conta', () {
      final docs = [
        report('vecchia', metersNorth: 10, reportedAt: daysAgo(31)),
        report('lontana', metersNorth: 31, reportedAt: daysAgo(5)),
        report('senza data', metersNorth: 10),
      ];
      expect(recentChecksAlong(points, docs, now), 0);
    });

    test('al massimo una segnalazione e una conferma per documento', () {
      final docs = [
        report(
          'a',
          reportedAt: daysAgo(5),
          confirmedAt: daysAgo(2),
        ),
      ];
      expect(recentChecksAlong(points, docs, now), 2);
    });

    test('contano anche le segnalazioni nascoste (risolte)', () {
      final docs = [
        report(
          'risolta',
          reportedAt: daysAgo(10),
          resolvedAt: daysAgo(1),
        ),
      ];
      expect(recentChecksAlong(points, docs, now), 1);
    });

    test('percorso vuoto o senza segnalazioni: 0', () {
      expect(recentChecksAlong(const [], [report('a')], now), 0);
      expect(recentChecksAlong(points, const [], now), 0);
    });
  });

  group('strato «Copertura» (voce 8)', () {
    Obstacle at(
      String id,
      LatLng position, {
      DateTime? reportedAt,
      DateTime? confirmedAt,
    }) => Obstacle(
      id: id,
      position: position,
      type: 'Gradino che rende impossibile il passaggio',
      reportedAt: reportedAt,
      lastConfirmedAt: confirmedAt,
    );

    /// Il punto a [meters] metri a est di [p].
    LatLng east(LatLng p, double meters) => LatLng(
      p.latitude,
      p.longitude + meters / (111320 * math.cos(p.latitude * math.pi / 180)),
    );

    const base = LatLng(45.5, 10.2);

    LatLng centerOf(CoverageCell cell) => LatLng(
      (cell.corners[0].latitude + cell.corners[2].latitude) / 2,
      (cell.corners[0].longitude + cell.corners[2].longitude) / 2,
    );

    test('le celle sono di circa 200 m per lato', () {
      final cell = coverageCells([
        at('a', base, reportedAt: daysAgo(2)),
      ], now).single;
      expect(cell.corners, hasLength(4));
      // Angoli: sud-ovest, sud-est, nord-est, nord-ovest.
      expect(
        haversineDistance(cell.corners[0], cell.corners[1]),
        closeTo(200, 5),
      );
      expect(
        haversineDistance(cell.corners[0], cell.corners[3]),
        closeTo(200, 5),
      );
      // Il punto sta dentro la sua cella.
      expect(cell.corners[0].latitude, lessThanOrEqualTo(base.latitude));
      expect(cell.corners[2].latitude, greaterThan(base.latitude));
      expect(cell.corners[0].longitude, lessThanOrEqualTo(base.longitude));
      expect(cell.corners[2].longitude, greaterThan(base.longitude));
    });

    test('due punti vicini stanno nella stessa cella, uno lontano no', () {
      final first = coverageCells([
        at('a', base, reportedAt: daysAgo(2)),
      ], now).single;
      final center = centerOf(first);
      final near = at('b', east(center, 80), reportedAt: daysAgo(2));
      final far = at('c', east(center, 250), reportedAt: daysAgo(2));
      expect(
        coverageCells([at('a', center, reportedAt: daysAgo(2)), near], now),
        hasLength(1),
      );
      expect(
        coverageCells([at('a', center, reportedAt: daysAgo(2)), far], now),
        hasLength(2),
      );
    });

    test('una cella si colora solo con dati recenti', () {
      expect(
        coverageCells([at('vecchia', base, reportedAt: daysAgo(40))], now),
        isEmpty,
      );
      expect(coverageCells([at('senza data', base)], now), isEmpty);
      expect(coverageCells(const [], now), isEmpty);
    });

    test('conteggio per cella e livello', () {
      final docs = [
        at('a', base, reportedAt: daysAgo(2), confirmedAt: daysAgo(1)),
        at('b', east(base, 20), reportedAt: daysAgo(3)),
      ];
      final cell = coverageCells(docs, now).single;
      expect(cell.count, 3);
      expect(coverageLevelFor(cell.count), CoverageLevel.medium);
      expect(coverageLevelFor(0), CoverageLevel.none);
      expect(coverageLevelFor(1), CoverageLevel.low);
      expect(coverageLevelFor(2), CoverageLevel.medium);
      expect(coverageLevelFor(4), CoverageLevel.high);
      expect(coverageLevelFor(40), CoverageLevel.high);
      expect(CoverageLevel.none.opacity, 0);
      expect(
        CoverageLevel.low.opacity < CoverageLevel.medium.opacity &&
            CoverageLevel.medium.opacity < CoverageLevel.high.opacity,
        isTrue,
      );
    });

    test('lo strato non legge Firestore: calcolo solo sugli ostacoli in memoria', () {
      final source = File('lib/services/data_coverage.dart').readAsStringSync();
      expect(source, isNot(contains('cloud_firestore')));
      expect(source, isNot(contains('obstacle_service')));
    });
  });
}
