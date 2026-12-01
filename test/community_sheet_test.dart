import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/vote_band.dart';
import 'package:freeway/widgets/obstacle_sheets.dart';
import 'package:latlong2/latlong.dart';

const step = 'Gradino che rende impossibile il passaggio';

Widget sheet(
  Obstacle obstacle, {
  String? userId = 'io',
  VoteBand? band,
  double? distance,
}) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: ObstacleDetailsSheet(
        obstacle: obstacle,
        currentUserId: userId,
        band: band,
        distance: distance,
      ),
    ),
  ),
);

void main() {
  group('voti da remoto nella scheda', () {
    testWidgets('«Segnalata da remoto» finché manca una conferma sul posto', (
      tester,
    ) async {
      final remote = Obstacle(
        id: 'r',
        position: const LatLng(45.54, 10.22),
        type: step,
        userId: 'autore',
        reportedRemotely: true,
      );
      await tester.pumpWidget(sheet(remote));
      expect(
        find.text('Segnalata da remoto: manca una conferma sul posto'),
        findsOneWidget,
      );

      final confirmed = Obstacle(
        id: 'r',
        position: const LatLng(45.54, 10.22),
        type: step,
        userId: 'autore',
        reportedRemotely: true,
        confirmedBy: const ['b'],
      );
      await tester.pumpWidget(sheet(confirmed));
      expect(
        find.text('Segnalata da remoto: manca una conferma sul posto'),
        findsNothing,
      );
    });

    testWidgets('voti sul posto e da lontano contati a parte', (tester) async {
      final o = Obstacle(
        id: 'v',
        position: const LatLng(45.54, 10.22),
        type: step,
        userId: 'autore',
        notThereBy: const ['a'],
        notThereRemoteBy: const ['b', 'c'],
        passYesBy: const ['d'],
        passNoRemoteBy: const ['e', 'f'],
      );
      await tester.pumpWidget(sheet(o));
      expect(
        find.text("Non c'è più: 1 persona sul posto, 2 da lontano"),
        findsOneWidget,
      );
      expect(
        find.text(
          'In sedia a rotelle: si passa per 1 persona · 2 risposte da lontano',
        ),
        findsOneWidget,
      );
    });

    testWidgets('da lontano la scheda dice la distanza', (tester) async {
      final o = Obstacle(
        id: 'd',
        position: const LatLng(45.54, 10.22),
        type: step,
        userId: 'autore',
      );
      await tester.pumpWidget(
        sheet(o, band: VoteBand.remote, distance: 1234),
      );
      expect(
        find.text(
          'Sei a circa 1,2 km: le tue risposte si vedono, ma contano solo '
          'quelle date sul posto.',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(sheet(o, band: VoteBand.onSite, distance: 40));
      expect(find.textContaining('Sei a circa'), findsNothing);
    });

    testWidgets('chi ha già confermato da lontano non riconferma da lontano', (
      tester,
    ) async {
      final o = Obstacle(
        id: 'c',
        position: const LatLng(45.54, 10.22),
        type: step,
        userId: 'autore',
        confirmedRemoteBy: const ['io'],
      );
      await tester.pumpWidget(sheet(o, band: VoteBand.remote, distance: 900));
      expect(find.text('Hai già confermato questo ostacolo'), findsOneWidget);
      await tester.pumpWidget(sheet(o, band: VoteBand.onSite, distance: 20));
      expect(find.text("Confermo, c'è ancora"), findsOneWidget);
    });
  });
}
