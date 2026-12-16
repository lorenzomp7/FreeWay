import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/widgets/map_widgets.dart';

void main() {
  Future<void> show(WidgetTester tester, int count) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 44,
            height: 44,
            child: CellCountMarker(count: count),
          ),
        ),
      ),
    ),
  );

  testWidgets('il conteggio per cella si legge e si annuncia', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, 12);
    expect(find.text('12'), findsOneWidget);
    expect(
      find.bySemanticsLabel('12 segnalazioni in questa zona'),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('con una sola segnalazione il testo è al singolare', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await show(tester, 1);
    expect(
      find.bySemanticsLabel('1 segnalazione in questa zona'),
      findsOneWidget,
    );
    handle.dispose();
  });
}
