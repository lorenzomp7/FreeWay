import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/camera_motion.dart';
import 'package:freeway/widgets/map_widgets.dart';

Widget controls({
  bool showPanArrows = false,
  ValueChanged<PanDirection>? onPan,
  bool canZoomIn = true,
  bool canZoomOut = true,
  VoidCallback? onZoomIn,
  VoidCallback? onZoomOut,
}) => MaterialApp(
  home: Scaffold(
    body: Align(
      alignment: Alignment.bottomRight,
      child: MapControls(
        onZoomIn: onZoomIn ?? () {},
        onZoomOut: onZoomOut ?? () {},
        onLocate: () {},
        isLocating: false,
        canZoomIn: canZoomIn,
        canZoomOut: canZoomOut,
        showPanArrows: showPanArrows,
        onPan: onPan,
      ),
    ),
  ),
);

void main() {
  const labels = {
    PanDirection.north: 'Sposta la mappa a nord',
    PanDirection.south: 'Sposta la mappa a sud',
    PanDirection.east: 'Sposta la mappa a est',
    PanDirection.west: 'Sposta la mappa a ovest',
  };

  testWidgets('con le frecce attive compaiono le quattro direzioni', (
    tester,
  ) async {
    final pans = <PanDirection>[];
    await tester.pumpWidget(controls(showPanArrows: true, onPan: pans.add));
    for (final label in labels.values) {
      expect(find.bySemanticsLabel(label), findsOneWidget);
    }
    expect(find.bySemanticsLabel('Spostamento della mappa'), findsOneWidget);

    await tester.tap(find.byTooltip('Sposta a nord'));
    await tester.tap(find.byTooltip('Sposta a ovest'));
    await tester.tap(find.byTooltip('Sposta a est'));
    await tester.tap(find.byTooltip('Sposta a sud'));
    expect(pans, [
      PanDirection.north,
      PanDirection.west,
      PanDirection.east,
      PanDirection.south,
    ]);
  });

  testWidgets('senza la preferenza le frecce non ci sono', (tester) async {
    await tester.pumpWidget(controls(onPan: (_) {}));
    for (final label in labels.values) {
      expect(find.bySemanticsLabel(label), findsNothing);
    }
    // Anche chiedendole, senza chi le gestisce non compaiono.
    await tester.pumpWidget(controls(showPanArrows: true));
    expect(find.bySemanticsLabel(labels[PanDirection.north]!), findsNothing);
  });

  testWidgets('le frecce sono grandi almeno 48 dp e hanno un\'etichetta', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(child: MapPanPad(onPan: (_) {})),
        ),
      ),
    );
    for (final direction in PanDirection.values) {
      final size = tester.getSize(find.byTooltip('Sposta a ${direction.label}'));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });

  testWidgets('le frecce non si sovrappongono ai pulsanti di zoom', (
    tester,
  ) async {
    await tester.pumpWidget(controls(showPanArrows: true, onPan: (_) {}));
    final zoomIn = tester.getRect(find.byTooltip('Ingrandisci'));
    final zoomOut = tester.getRect(find.byTooltip('Riduci'));
    for (final direction in PanDirection.values) {
      final arrow = tester.getRect(
        find.byTooltip('Sposta a ${direction.label}'),
      );
      expect(arrow.overlaps(zoomIn), isFalse);
      expect(arrow.overlaps(zoomOut), isFalse);
    }
    // Le frecce stanno a sinistra dello zoom, che resta sul bordo destro.
    final east = tester.getRect(find.byTooltip('Sposta a est'));
    expect(east.right, lessThanOrEqualTo(zoomIn.left));
  });

  testWidgets('allo zoom massimo «Ingrandisci» è disattivato', (tester) async {
    var zoomedIn = 0;
    await tester.pumpWidget(
      controls(canZoomIn: false, onZoomIn: () => zoomedIn++),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Ingrandisci')),
      isSemantics(
        label: 'Ingrandisci',
        isButton: true,
        hasEnabledState: true,
        isEnabled: false,
        hasTapAction: false,
      ),
    );
    expect(find.byTooltip('Ingrandisci (zoom massimo)'), findsOneWidget);
    await tester.tap(find.byTooltip('Ingrandisci (zoom massimo)'));
    expect(zoomedIn, 0);

    // «Riduci» resta attivo.
    expect(
      tester.getSemantics(find.bySemanticsLabel('Riduci')),
      isSemantics(
        label: 'Riduci',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
  });

  testWidgets('allo zoom minimo «Riduci» è disattivato', (tester) async {
    var zoomedOut = 0;
    await tester.pumpWidget(
      controls(canZoomOut: false, onZoomOut: () => zoomedOut++),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Riduci')),
      isSemantics(
        label: 'Riduci',
        isButton: true,
        hasEnabledState: true,
        isEnabled: false,
        hasTapAction: false,
      ),
    );
    await tester.tap(find.byTooltip('Riduci (zoom minimo)'));
    expect(zoomedOut, 0);
  });

  testWidgets('le frecce in una riga sono quattro, da 48 dp ciascuna', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final pans = <PanDirection>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(child: MapPanPad(onPan: pans.add, compact: true)),
        ),
      ),
    );
    expect(tester.getSize(find.byType(MapPanPad)), const Size(192, 48));
    for (final direction in PanDirection.values) {
      final finder = find.byTooltip('Sposta a ${direction.label}');
      final size = tester.getSize(finder);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      await tester.tap(finder);
    }
    expect(pans, PanDirection.values);
    // Da sinistra a destra: ovest, nord, sud, est.
    final west = tester.getRect(find.byTooltip('Sposta a ovest'));
    final east = tester.getRect(find.byTooltip('Sposta a est'));
    expect(west.left, lessThan(east.left));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });

  testWidgets('MapControls mette la riga compatta accanto allo zoom', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: MapControls(
              onZoomIn: () {},
              onZoomOut: () {},
              onLocate: () {},
              isLocating: false,
              showPanArrows: true,
              compactPanArrows: true,
              onPan: (_) {},
            ),
          ),
        ),
      ),
    );
    final pad = tester.getRect(find.byType(MapPanPad));
    final zoomIn = tester.getRect(find.byTooltip('Ingrandisci'));
    expect(pad.height, 48);
    expect(pad.right, lessThanOrEqualTo(zoomIn.left));
  });

  group('placePanPad', () {
    // Senza bussola, con posizione, parcheggi, segnalazione e microfono:
    // colonna di 67 + 4 x 42 = 235 dp; la croce ne aggiunge 77.
    test('360 x 640 con la scheda del luogo aperta: frecce nascoste', () {
      final placement = placePanPad(
        screen: const Size(360, 640),
        topReserved: 200,
        controlsBottom: 196 + 22.0 * 3,
        compass: false,
        buttons: 4,
      );
      expect(placement.layout, PanPadLayout.hidden);
      expect(placement.cardRightInset, 64);
    });

    test('360 x 640 senza schede: c\'è posto per la croce', () {
      final placement = placePanPad(
        screen: const Size(360, 640),
        topReserved: 200,
        controlsBottom: 80,
        compass: false,
        buttons: 4,
      );
      expect(placement.layout, PanPadLayout.cross);
    });

    test('poco spazio in altezza: le frecce vanno in una riga', () {
      expect(
        placePanPad(
          screen: const Size(360, 640),
          topReserved: 260,
          controlsBottom: 80,
          compass: false,
          buttons: 4,
        ).layout,
        PanPadLayout.row,
      );
      // La bussola alza la colonna di 52 dp: 287 + 77 > 360.
      expect(
        placePanPad(
          screen: const Size(360, 640),
          topReserved: 200,
          controlsBottom: 80,
          compass: true,
          buttons: 4,
        ).layout,
        PanPadLayout.row,
      );
    });

    test('schermo stretto: la riga non ci sta e le frecce si nascondono', () {
      expect(
        placePanPad(
          screen: const Size(240, 640),
          topReserved: 260,
          controlsBottom: 80,
          compass: false,
          buttons: 4,
        ).layout,
        PanPadLayout.hidden,
      );
      // Alto abbastanza, la croce (186 + 24 dp) ci sta anche qui.
      expect(
        placePanPad(
          screen: const Size(240, 900),
          topReserved: 200,
          controlsBottom: 80,
          compass: false,
          buttons: 4,
        ).layout,
        PanPadLayout.cross,
      );
    });

    test('una scheda che sale fino alle frecce si stringe a sinistra', () {
      PanPadPlacement place(double cardTop, {double topReserved = 200}) =>
          placePanPad(
            screen: const Size(600, 900),
            topReserved: topReserved,
            controlsBottom: 32,
            compass: false,
            buttons: 4,
            bottomCardTop: cardTop,
          );
      // Il fondo della riga delle frecce è a 900 - 32 - 168 = 700 dp.
      expect(place(600).layout, PanPadLayout.cross);
      expect(place(600).cardRightInset, 12 + 186 + 8);
      expect(place(720).layout, PanPadLayout.cross);
      expect(place(720).cardRightInset, 64);
      // Con la riga compatta serve più spazio a destra.
      final row = place(600, topReserved: 560);
      expect(row.layout, PanPadLayout.row);
      expect(row.cardRightInset, 12 + 234 + 8);
    });

    test('la scheda resta larga almeno 280 dp, se no niente frecce', () {
      PanPadPlacement place(double width, double cardTop) => placePanPad(
        screen: Size(width, 640),
        topReserved: 200,
        controlsBottom: 80,
        compass: false,
        buttons: 2,
        bottomCardTop: cardTop,
      );
      // Colonna di 67 + 2 x 42 = 151 dp; il fondo delle frecce è a
      // 640 - 80 - 84 = 476 dp.
      // 360 dp: con la croce la scheda sarebbe larga 360 - 12 - 206 = 142,
      // con la riga 94: frecce nascoste finché la scheda è visibile.
      final narrow = place(360, 420);
      expect(narrow.layout, PanPadLayout.hidden);
      expect(narrow.cardRightInset, 64);
      // Una scheda bassa, sotto le frecce, non le tocca: croce.
      final low = place(360, 500);
      expect(low.layout, PanPadLayout.cross);
      expect(low.cardRightInset, 64);
      // 500 dp: con la croce restano 500 - 12 - 206 = 282 dp.
      final wide = place(500, 420);
      expect(wide.layout, PanPadLayout.cross);
      expect(wide.cardRightInset, 206);
      // Senza schede tutto come prima.
      expect(
        placePanPad(
          screen: const Size(360, 640),
          topReserved: 200,
          controlsBottom: 80,
          compass: false,
          buttons: 2,
        ).layout,
        PanPadLayout.cross,
      );
    });
  });

  group('pulsante «Copertura» (voce 8)', () {
    Widget withCoverage({required bool shown, required VoidCallback onTap}) =>
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomRight,
              child: MapControls(
                onZoomIn: () {},
                onZoomOut: () {},
                onLocate: () {},
                isLocating: false,
                onToggleCoverage: onTap,
                showsCoverage: shown,
              ),
            ),
          ),
        );

    testWidgets('mostra e nasconde la copertura dei dati', (tester) async {
      var taps = 0;
      await tester.pumpWidget(withCoverage(shown: false, onTap: () => taps++));
      expect(find.byTooltip('Mostra la copertura dei dati'), findsOneWidget);
      await tester.tap(find.byTooltip('Mostra la copertura dei dati'));
      expect(taps, 1);

      await tester.pumpWidget(withCoverage(shown: true, onTap: () => taps++));
      expect(find.byTooltip('Nascondi la copertura dei dati'), findsOneWidget);
      expect(find.byTooltip('Mostra la copertura dei dati'), findsNothing);
    });

    testWidgets('senza il callback il pulsante non c\'è', (tester) async {
      await tester.pumpWidget(controls());
      expect(find.byTooltip('Mostra la copertura dei dati'), findsNothing);
    });
  });
}
