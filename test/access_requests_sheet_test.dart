import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/approval_service.dart';
import 'package:freeway/widgets/access_requests_sheet.dart';
import 'package:freeway/widgets/top_bar.dart';

AccessRequest request(String uid, DateTime? at) =>
    AccessRequest(uid: uid, email: '$uid@example.test', createdAt: at);

Widget host(
  Stream<List<AccessRequest>> requests,
  Future<void> Function(String, bool) onDecide,
) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: AccessRequestsSheet(requests: requests, onDecide: onDecide),
    ),
  ),
);

void main() {
  testWidgets('mostra email e data di ogni richiesta', (tester) async {
    await tester.pumpWidget(
      host(
        Stream.value([
          request('anna', DateTime(2026, 12, 1, 9, 5)),
          request('luca', DateTime(2026, 12, 2, 18, 30)),
        ]),
        (_, _) async {},
      ),
    );
    await tester.pump();
    expect(find.text('anna@example.test'), findsOneWidget);
    expect(find.text('Richiesta del 01/12/2026 09:05'), findsOneWidget);
    expect(find.text('luca@example.test'), findsOneWidget);
    expect(find.text('Richiesta del 02/12/2026 18:30'), findsOneWidget);
    expect(find.text('2 richieste'), findsOneWidget);
  });

  testWidgets('Approva e Rifiuta chiamano onDecide e la riga sparisce', (
    tester,
  ) async {
    final decisions = <String>[];
    await tester.pumpWidget(
      host(
        Stream.value([
          request('anna', DateTime(2026, 12, 1)),
          request('luca', DateTime(2026, 12, 2)),
        ]),
        (uid, approve) async => decisions.add('$uid:$approve'),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Approva').first);
    await tester.pump();
    expect(decisions, ['anna:true']);
    expect(find.text('anna@example.test'), findsNothing);
    await tester.tap(find.text('Rifiuta').first);
    await tester.pump();
    expect(decisions, ['anna:true', 'luca:false']);
    expect(find.text('luca@example.test'), findsNothing);
    expect(find.text('Nessuna richiesta in attesa.'), findsOneWidget);
  });

  testWidgets('senza richieste lo dice', (tester) async {
    await tester.pumpWidget(host(Stream.value([]), (_, _) async {}));
    await tester.pump();
    expect(find.text('Nessuna richiesta in attesa.'), findsOneWidget);
  });

  testWidgets('se la decisione fallisce la richiesta resta', (tester) async {
    await tester.pumpWidget(
      host(
        Stream.value([request('anna', DateTime(2026, 12, 1))]),
        (_, _) async => throw Exception('rete'),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Approva').first);
    await tester.pump();
    expect(find.text('anna@example.test'), findsOneWidget);
  });

  group('menu della barra superiore', () {
    Widget bar({VoidCallback? onOpen, int pending = 0}) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: TopBar(
            onLogout: () {},
            onOpenAccessRequests: onOpen,
            pendingRequests: pending,
          ),
        ),
      ),
    );

    testWidgets('«Richieste di accesso (3)» e il tocco la apre', (
      tester,
    ) async {
      var opened = 0;
      await tester.pumpWidget(bar(onOpen: () => opened++, pending: 3));
      await tester.tap(find.byTooltip('Informazioni'));
      await tester.pumpAndSettle();
      expect(find.text('Richieste di accesso (3)'), findsOneWidget);
      await tester.tap(find.text('Richieste di accesso (3)'));
      await tester.pumpAndSettle();
      expect(opened, 1);
    });

    testWidgets('senza richieste il numero non c\'è', (tester) async {
      await tester.pumpWidget(bar(onOpen: () {}));
      await tester.tap(find.byTooltip('Informazioni'));
      await tester.pumpAndSettle();
      expect(find.text('Richieste di accesso'), findsOneWidget);
    });

    testWidgets('senza callback la voce non c\'è', (tester) async {
      await tester.pumpWidget(bar());
      await tester.tap(find.byTooltip('Informazioni'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Richieste di accesso'), findsNothing);
    });
  });
}
