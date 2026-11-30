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
      containsSemantics(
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
      containsSemantics(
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
      containsSemantics(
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
}
