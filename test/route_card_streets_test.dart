import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/route_option.dart';
import 'package:freeway/widgets/route_options_sheet.dart';
import 'package:latlong2/latlong.dart';

// Percorso di prova: nessun dato reale.
RouteOption route({bool recommended = true}) =>
    RouteOption(
        points: const [LatLng(45.54, 10.22), LatLng(45.54, 10.226)],
        distance: 470,
        duration: 400,
        steps: const [],
        index: 0,
      )
      ..provider = 'openrouteservice'
      ..dataLevel = RouteDataLevel.complete
      ..hasTerrainData = true
      ..label = recommended ? 'Consigliato' : 'Alternativa 2'
      ..isRecommended = recommended;

Widget card(
  RouteOption r, {
  String? via,
  double height = 152,
  double scale = 1,
}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: SizedBox(
            height: height,
            child: RouteCard(
              route: r,
              isSelected: true,
              onTap: () {},
              departure: DateTime(2026, 11, 30, 12, 30),
              via: via,
            ),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('la scheda mostra «via Roma» e il lettore legge '
      '«Consigliato, via Roma»', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(card(route(), via: 'via Roma'));
    expect(find.text('via Roma'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Consigliato, via Roma')), findsOneWidget);
    expect(tester.takeException(), isNull);
    handle.dispose();
  });

  testWidgets('una scheda non consigliata legge «Alternativa 2, via Roma»', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(card(route(recommended: false), via: 'via Roma'));
    expect(find.bySemanticsLabel(RegExp('Alternativa 2, via Roma')), findsOneWidget);
    handle.dispose();
  });

  testWidgets('senza via nessuna riga in più', (tester) async {
    await tester.pumpWidget(card(route()));
    expect(find.textContaining('via '), findsNothing);
    expect(find.text('Consigliato'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la scheda da 168 px con la riga della via resta senza '
      'eccezioni', (tester) async {
    await tester.pumpWidget(
      card(route(), via: 'via Corso Italia e via Roma Lunghissima'),
    );
    expect(tester.takeException(), isNull);
    // Con il testo più grande l'altezza non basta, qui conta la larghezza.
    await tester.pumpWidget(
      card(route(), via: 'via Roma', height: 200, scale: 1.3),
    );
    expect(tester.takeException(), isNull);
  });
}
