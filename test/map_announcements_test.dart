import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/along_route_service.dart';
import 'package:freeway/services/camera_motion.dart';
import 'package:freeway/services/map_announcements.dart';
import 'package:freeway/services/nearby_accessible_service.dart';
import 'package:freeway/widgets/map_widgets.dart';
import 'package:latlong2/latlong.dart';

// Luoghi di prova a Brescia.
const loggia = LatLng(45.5396, 10.2187);
const nearLoggia = LatLng(45.5397, 10.2188); // Stessa cella di 100 m.
const north300 = LatLng(45.5423, 10.2187); // Circa 300 m più a nord.

/// Annunciatore di prova: registra annunci e richieste del nome della via.
class _Probe {
  _Probe({
    bool streetNames = false,
    Future<String?> Function(LatLng position)? street,
  }) {
    announcer = MapAnnouncer(
      announce: announced.add,
      readView: () => view,
      lookupStreet: (position) {
        lookups.add(position);
        return street == null
            ? Future<String?>.value('Via Musei')
            : street(position);
      },
    )
      ..enabled = true
      ..streetNames = streetNames;
  }

  final announced = <String>[];
  final lookups = <LatLng>[];
  MapViewSnapshot? view = const MapViewSnapshot(
    center: loggia,
    zoom: 16,
    obstacles: 3,
    accessiblePlaces: 2,
  );
  late final MapAnnouncer announcer;
}

void main() {
  group('testi', () {
    test('descrizione della mappa con e senza via', () {
      expect(
        describeMapView(
          street: 'Via Roma',
          zoom: 16,
          maxZoom: 19,
          obstacles: 3,
          accessiblePlaces: 2,
        ),
        'Centrata su Via Roma, zoom 16 di 19, 3 ostacoli e 2 luoghi '
        'accessibili in vista',
      );
      expect(
        describeMapView(zoom: 16, maxZoom: 19, obstacles: 0, accessiblePlaces: 0),
        'Zoom 16 di 19, nessun ostacolo in vista',
      );
      expect(
        describeMapView(
          street: '',
          zoom: 12,
          maxZoom: 19,
          obstacles: 1,
          accessiblePlaces: 1,
        ),
        'Zoom 12 di 19, 1 ostacolo e 1 luogo accessibile in vista',
      );
      expect(
        describeMapView(zoom: 3, maxZoom: 19, obstacles: 0, accessiblePlaces: 4),
        'Zoom 3 di 19, nessun ostacolo e 4 luoghi accessibili in vista',
      );
    });

    test('spostamento con le frecce', () {
      expect(
        panAnnouncement(282, PanDirection.north),
        'Spostata di 300 metri verso nord',
      );
      expect(
        panAnnouncement(1240, PanDirection.east),
        'Spostata di 1,2 chilometri verso est',
      );
      expect(
        panBlockedAnnouncement(PanDirection.south),
        'La mappa non si sposta più verso sud',
      );
    });

    test('percorsi pronti', () {
      expect(
        routesReadyAnnouncement(
          count: 3,
          firstDistance: 1200,
          firstObstacles: 1,
        ),
        '3 percorsi, il primo 1,2 chilometri, 1 ostacolo',
      );
      expect(
        routesReadyAnnouncement(count: 1, firstDistance: 850, firstObstacles: 0),
        '1 percorso, 850 metri, nessun ostacolo',
      );
      expect(
        routesReadyAnnouncement(count: 2, firstDistance: 400, firstObstacles: 4),
        '2 percorsi, il primo 400 metri, 4 ostacoli',
      );
      expect(
        routesReadyAnnouncement(count: 0, firstDistance: 0, firstObstacles: 0),
        'Nessun percorso trovato',
      );
    });

    test('tratto peggiore', () {
      expect(
        worstStretchAnnouncement(
          worst: 0,
          reason: 'gradini o scale',
          along: 490,
        ),
        'Tratto peggiore: 0%, gradini o scale, a 490 m dalla partenza',
      );
      expect(
        worstStretchAnnouncement(worst: 20, reason: 'lavori', along: 1234),
        'Tratto peggiore: 20%, lavori, a 1,2 km dalla partenza',
      );
      expect(metersFromStartText(487), '490 m');
      expect(metersFromStartText(996), '1,0 km');
      expect(metersFromStartText(-3), '0 m');
    });

    test('partenza, arrivo e segnaposto', () {
      expect(
        endpointAnnouncement(isStart: true, name: 'Via Roma, Brescia'),
        'Partenza: Via Roma, Brescia',
      );
      expect(
        endpointAnnouncement(isStart: false, name: 'Piazza Loggia'),
        'Arrivo: Piazza Loggia',
      );
      expect(placeAnnouncement('Piazza Loggia'), 'Luogo: Piazza Loggia');
      expect(markerSemanticsLabel('Arrivo'), 'Arrivo');
      expect(
        markerSemanticsLabel('Arrivo', selected: true, saved: true),
        'Arrivo, selezionato, salvato',
      );
      expect(markerSemanticsLabel('Partenza', saved: true), 'Partenza, salvato');
    });
  });

  group('accessiblePlacesInView', () {
    // Lo schermo copre il centro di Brescia, non i 300 m più a nord.
    bool inView(LatLng p) => p.latitude < 45.541;
    AlongRoutePlace along(
      AlongRouteCategory category,
      LatLng position, {
      bool limited = false,
    }) => AlongRoutePlace(
      category: category,
      position: position,
      name: category.singular,
      metersFromStart: 0,
      isLimited: limited,
    );
    Map<String, dynamic> nearby(LatLng p) => {
      'name': 'Luogo di prova',
      'lat': p.latitude,
      'lon': p.longitude,
    };

    test('contano i bagni accessibili, non panchine e fontanelle', () {
      final places = {
        AlongRouteCategory.toilets: [
          along(AlongRouteCategory.toilets, loggia),
          along(AlongRouteCategory.toilets, nearLoggia, limited: true),
          along(AlongRouteCategory.toilets, north300),
        ],
        AlongRouteCategory.benches: [
          along(AlongRouteCategory.benches, loggia),
        ],
        AlongRouteCategory.water: [along(AlongRouteCategory.water, loggia)],
      };
      expect(accessiblePlacesInView(inView, along: places), 1);
    });

    test('contano i luoghi accessibili vicini, una volta sola', () {
      final results = [
        nearby(loggia), // Anche bagno lungo il percorso.
        nearby(nearLoggia),
        nearby(north300), // Fuori dallo schermo.
      ];
      final places = {
        AlongRouteCategory.toilets: [along(AlongRouteCategory.toilets, loggia)],
      };
      expect(
        accessiblePlacesInView(
          inView,
          along: places,
          nearbyFilter: NearbyFilter.wheelchair,
          nearbyResults: results,
        ),
        2,
      );
      // I parcheggi non sono luoghi accessibili.
      expect(
        accessiblePlacesInView(
          inView,
          nearbyFilter: NearbyFilter.parking,
          nearbyResults: results,
        ),
        0,
      );
      expect(accessiblePlacesInView(inView), 0);
    });

    test('anche in parte conta i luoghi', () {
      expect(
        accessiblePlacesInView(
          inView,
          nearbyFilter: NearbyFilter.wheelchairPartial,
          nearbyResults: [nearby(loggia), nearby(nearLoggia), nearby(north300)],
        ),
        2,
      );
    });
  });

  group('StreetNameCache', () {
    test('punti vicini hanno la stessa cella, a 300 m no', () {
      final cache = StreetNameCache();
      expect(cache.cellKey(loggia), cache.cellKey(nearLoggia));
      expect(cache.cellKey(loggia), isNot(cache.cellKey(north300)));
      expect(
        cache.cellKey(loggia),
        isNot(cache.cellKey(const LatLng(45.5396, 10.2225))),
      );
    });

    test('ricorda la via e anche la sua assenza', () {
      final cache = StreetNameCache();
      expect(cache.contains(loggia), isFalse);
      expect(cache.lookup(loggia), isNull);
      cache.store(loggia, 'Via Musei');
      expect(cache.contains(nearLoggia), isTrue);
      expect(cache.lookup(nearLoggia), 'Via Musei');
      cache.store(north300, null);
      expect(cache.contains(north300), isTrue);
      expect(cache.lookup(north300), '');
    });

    test('oltre 200 celle dimentica la meno recente', () {
      final cache = StreetNameCache();
      LatLng cell(int i) => LatLng(45 + i * 0.01, 10);
      for (var i = 0; i < 200; i++) {
        cache.store(cell(i), 'Via $i');
      }
      expect(cache.length, 200);
      // La prima torna recente: la più vecchia diventa la seconda.
      expect(cache.lookup(cell(0)), 'Via 0');
      cache.store(cell(200), 'Via 200');
      expect(cache.length, 200);
      expect(cache.contains(cell(0)), isTrue);
      expect(cache.contains(cell(1)), isFalse);
      expect(cache.contains(cell(200)), isTrue);
    });
  });

  group('MapAnnouncer', () {
    testWidgets('mentre la mappa si muove tace, ferma da 1,5 s annuncia', (
      tester,
    ) async {
      final probe = _Probe();
      addTearDown(probe.announcer.dispose);
      probe.announcer.cameraMoved();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
        probe.announcer.cameraMoved();
      }
      expect(probe.announced, isEmpty);
      await tester.pump(const Duration(milliseconds: 1499));
      expect(probe.announced, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(probe.announced, [
        'Zoom 16 di 19, 3 ostacoli e 2 luoghi accessibili in vista',
      ]);
    });

    testWidgets('con un dito sulla mappa non annuncia', (tester) async {
      final probe = _Probe();
      addTearDown(probe.announcer.dispose);
      probe.announcer.holding = true;
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(seconds: 3));
      expect(probe.announced, isEmpty);
      probe.announcer.holding = false;
      await tester.pump(const Duration(milliseconds: 1499));
      expect(probe.announced, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(probe.announced, hasLength(1));
    });

    testWidgets('senza lettore di schermo niente annunci né richieste', (
      tester,
    ) async {
      final probe = _Probe(streetNames: true);
      addTearDown(probe.announcer.dispose);
      probe.announcer.enabled = false;
      probe.announcer.cameraMoved();
      probe.announcer.buttonMoved();
      probe.announcer.panned(PanDirection.north, loggia);
      probe.announcer.announceNow('Partenza: Via Roma');
      await tester.pump(const Duration(seconds: 3));
      expect(probe.announced, isEmpty);
      expect(probe.lookups, isEmpty);
    });

    testWidgets('senza nomi delle vie non chiede nulla a Nominatim', (
      tester,
    ) async {
      final probe = _Probe();
      addTearDown(probe.announcer.dispose);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(seconds: 2));
      expect(probe.lookups, isEmpty);
      expect(probe.announced.single, startsWith('Zoom'));
    });

    testWidgets('nella stessa cella di 100 m la via si chiede una volta', (
      tester,
    ) async {
      final probe = _Probe(streetNames: true);
      addTearDown(probe.announcer.dispose);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump();
      expect(probe.lookups, hasLength(1));
      expect(
        probe.announced.single,
        'Centrata su Via Musei, zoom 16 di 19, 3 ostacoli e 2 luoghi '
        'accessibili in vista',
      );

      // Stessa cella, altro zoom: la via viene dalla memoria.
      probe.view = const MapViewSnapshot(center: nearLoggia, zoom: 17);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump();
      expect(probe.lookups, hasLength(1));
      expect(probe.announced.last, startsWith('Centrata su Via Musei, zoom 17'));

      // 300 m più in là: nuova richiesta.
      probe.view = const MapViewSnapshot(center: north300, zoom: 17);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump();
      expect(probe.lookups, hasLength(2));
      expect(probe.announced, hasLength(3));
    });

    testWidgets('la stessa vista non si annuncia due volte', (tester) async {
      final probe = _Probe();
      addTearDown(probe.announcer.dispose);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(seconds: 2));
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(seconds: 2));
      expect(probe.announced, hasLength(1));
    });

    testWidgets('dopo una freccia annuncia lo spostamento in 500 ms', (
      tester,
    ) async {
      final probe = _Probe();
      addTearDown(probe.announcer.dispose);
      probe.view = MapViewSnapshot(
        center: panCenter(loggia, 16, PanDirection.north, 390, 844),
        zoom: 16,
      );
      probe.announcer.panned(PanDirection.north, loggia);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 499));
      expect(probe.announced, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(
        probe.announced.single,
        'Spostata di 300 metri verso nord. Zoom 16 di 19, nessun ostacolo in '
        'vista',
      );
    });

    testWidgets('frecce ripetute: un solo annuncio con la distanza totale', (
      tester,
    ) async {
      final probe = _Probe();
      addTearDown(probe.announcer.dispose);
      final first = panCenter(loggia, 16, PanDirection.north, 390, 844);
      final second = panCenter(first, 16, PanDirection.north, 390, 844);
      probe.announcer.panned(PanDirection.north, loggia);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 200));
      probe.announcer.panned(PanDirection.north, first);
      probe.announcer.cameraMoved();
      probe.view = MapViewSnapshot(center: second, zoom: 16);
      await tester.pump(const Duration(seconds: 1));
      expect(probe.announced, hasLength(1));
      expect(probe.announced.single, startsWith('Spostata di 550 metri verso nord.'));
    });

    testWidgets('un annuncio esplicito non viene coperto dalla mappa', (
      tester,
    ) async {
      final probe = _Probe();
      addTearDown(probe.announcer.dispose);
      probe.announcer.announceNow('3 percorsi, il primo 1,2 chilometri, 1 ostacolo');
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(seconds: 2));
      expect(probe.announced, [
        '3 percorsi, il primo 1,2 chilometri, 1 ostacolo',
      ]);
      // Dopo, la mappa si annuncia di nuovo.
      probe.view = const MapViewSnapshot(center: north300, zoom: 15);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(seconds: 2));
      expect(probe.announced, hasLength(2));
      expect(probe.announced.last, startsWith('Zoom 15 di 19'));
    });

    testWidgets('dopo un annuncio esplicito le frecce si annunciano', (
      tester,
    ) async {
      final probe = _Probe();
      addTearDown(probe.announcer.dispose);
      probe.announcer.announceNow('Partenza: Via Roma');
      probe.view = MapViewSnapshot(
        center: panCenter(loggia, 16, PanDirection.east, 390, 844),
        zoom: 16,
      );
      probe.announcer.panned(PanDirection.east, loggia);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 500));
      expect(probe.announced, hasLength(2));
      expect(probe.announced.last, startsWith('Spostata di'));
      expect(probe.announced.last, contains('verso est.'));
    });

    testWidgets('dopo un annuncio esplicito lo zoom si annuncia', (
      tester,
    ) async {
      final probe = _Probe();
      addTearDown(probe.announcer.dispose);
      probe.announcer.announceNow('Arrivo: Piazza Loggia');
      probe.view = const MapViewSnapshot(center: loggia, zoom: 17);
      probe.announcer.buttonMoved();
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 500));
      expect(probe.announced.last, startsWith('Zoom 17 di 19'));
    });

    testWidgets('un errore di Nominatim non vale come «nessuna via»', (
      tester,
    ) async {
      var calls = 0;
      final probe = _Probe(
        streetNames: true,
        street: (_) async {
          calls++;
          if (calls == 1) throw StateError('rete assente');
          return 'Via Musei';
        },
      );
      addTearDown(probe.announcer.dispose);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump();
      expect(probe.announced.single, startsWith('Zoom 16 di 19'));
      expect(probe.announcer.cache.contains(loggia), isFalse);

      // Stessa cella, altro zoom: si richiede e la via arriva.
      probe.view = const MapViewSnapshot(center: nearLoggia, zoom: 17);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump();
      expect(probe.lookups, hasLength(2));
      expect(probe.announced.last, startsWith('Centrata su Via Musei'));
    });

    testWidgets('una risposta senza via si ricorda e non si richiede', (
      tester,
    ) async {
      final probe = _Probe(
        streetNames: true,
        street: (_) => Future<String?>.value(''),
      );
      addTearDown(probe.announcer.dispose);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump();
      expect(probe.announced.single, startsWith('Zoom 16 di 19'));
      expect(probe.announcer.cache.lookup(loggia), '');

      probe.view = const MapViewSnapshot(center: nearLoggia, zoom: 17);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump();
      expect(probe.lookups, hasLength(1));
      expect(probe.announced.last, startsWith('Zoom 17 di 19'));
    });

    testWidgets('con Nominatim lento annuncia senza via dopo 2 s', (
      tester,
    ) async {
      final slow = Completer<String?>();
      final probe = _Probe(streetNames: true, street: (_) => slow.future);
      addTearDown(probe.announcer.dispose);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 1500));
      expect(probe.lookups, hasLength(1));
      expect(probe.announced, isEmpty);
      await tester.pump(const Duration(milliseconds: 1999));
      expect(probe.announced, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(probe.announced.single, startsWith('Zoom 16 di 19'));

      // La risposta tardiva va in memoria ma non si annuncia.
      slow.complete('Via Tardiva');
      await tester.pump();
      expect(probe.announced, hasLength(1));
      expect(probe.announcer.cache.lookup(loggia), 'Via Tardiva');
    });

    testWidgets('una risposta superata da un nuovo movimento si scarta', (
      tester,
    ) async {
      final slow = Completer<String?>();
      final probe = _Probe(streetNames: true, street: (_) => slow.future);
      addTearDown(probe.announcer.dispose);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 1500));
      expect(probe.lookups, hasLength(1));

      // La mappa si muove ancora prima della risposta.
      probe.view = const MapViewSnapshot(center: nearLoggia, zoom: 17);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 1500));
      expect(probe.lookups, hasLength(1));
      expect(probe.announced.single, startsWith('Zoom 17 di 19'));

      slow.complete('Via Vecchia');
      await tester.pump(const Duration(seconds: 2));
      expect(probe.announced, hasLength(1));
      expect(probe.announced.single, isNot(contains('Via Vecchia')));
    });

    testWidgets('con la mappa non pronta non annuncia', (tester) async {
      final probe = _Probe()..view = null;
      addTearDown(probe.announcer.dispose);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(seconds: 2));
      expect(probe.announced, isEmpty);
    });

    testWidgets('cancel dimentica il movimento in sospeso', (tester) async {
      final probe = _Probe();
      addTearDown(probe.announcer.dispose);
      probe.announcer.cameraMoved();
      await tester.pump(const Duration(milliseconds: 500));
      probe.announcer.cancel();
      await tester.pump(const Duration(seconds: 2));
      expect(probe.announced, isEmpty);
    });
  });

  group('segnaposto', () {
    testWidgets('l\'arrivo dice se è selezionato e salvato', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: RouteEndpointMarker(
                color: Colors.blue,
                icon: Icons.place_rounded,
                label: 'Luogo cercato',
                selected: true,
                saved: true,
              ),
            ),
          ),
        ),
      );
      expect(
        tester.getSemantics(
          find.bySemanticsLabel('Luogo cercato, selezionato, salvato'),
        ),
        isSemantics(isSelected: true),
      );
    });

    testWidgets('senza stato l\'etichetta resta quella di prima', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: RouteEndpointMarker(
                color: Colors.green,
                icon: Icons.trip_origin_rounded,
                label: 'Partenza',
              ),
            ),
          ),
        ),
      );
      expect(find.bySemanticsLabel('Partenza'), findsOneWidget);
    });

    testWidgets('il parcheggio del percorso scelto è «selezionato»', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ParkingMarker(
                label: 'Parcheggio per disabili',
                isSelected: true,
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      expect(
        tester.getSemantics(
          find.bySemanticsLabel('Parcheggio per disabili, selezionato'),
        ),
        isSemantics(isSelected: true, isButton: true),
      );
    });
  });
}
