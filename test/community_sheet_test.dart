import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/obstacle.dart';
import 'package:freeway/services/moderation_service.dart';
import 'package:freeway/services/obstacle_reliability.dart';
import 'package:freeway/services/vote_band.dart';
import 'package:freeway/widgets/map_widgets.dart';
import 'package:freeway/widgets/obstacle_sheets.dart';
import 'package:latlong2/latlong.dart';

const step = 'Gradino che rende impossibile il passaggio';

Widget sheet(
  Obstacle obstacle, {
  String? userId = 'io',
  VoteBand? band,
  double? distance,
  PhotoLoader? loadPhoto,
  bool isAdmin = false,
}) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: ObstacleDetailsSheet(
        obstacle: obstacle,
        currentUserId: userId,
        band: band,
        distance: distance,
        loadPhoto: loadPhoto,
        isAdmin: isAdmin,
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

  group('gruppi di segnalazioni', () {
    final now = DateTime.now();
    Obstacle member(String id, String type, String by, int minutes) => Obstacle(
      id: id,
      position: const LatLng(45.54, 10.22),
      type: type,
      userId: by,
      reportedAt: now.subtract(Duration(minutes: 60 - minutes)),
    );
    final group = Obstacle.merged([
      member('a', step, 'a', 0),
      member('b', 'Mancanza di rampa/ascensore', 'b', 1),
      member('c', step, 'c', 2),
    ]);

    testWidgets('la scheda dice quante persone e l\'affidabilità', (
      tester,
    ) async {
      await tester.pumpWidget(sheet(group));
      expect(find.text('Segnalato da 3 persone'), findsOneWidget);
      expect(find.text('Anche: Mancanza di rampa/ascensore'), findsOneWidget);
      expect(
        find.text('Affidabilità: Confermato da più persone'),
        findsOneWidget,
      );
    });

    testWidgets('chi ha fatto una delle segnalazioni può eliminare la sua', (
      tester,
    ) async {
      await tester.pumpWidget(sheet(group, userId: 'b'));
      expect(
        find.text('Elimina la segnalazione: era sbagliata'),
        findsOneWidget,
      );
      // Può confermare quelle degli altri.
      expect(find.text("Confermo, c'è ancora"), findsOneWidget);
    });

    testWidgets('chi ha segnalato conta solo i grazie alle sue', (
      tester,
    ) async {
      Obstacle thanked(String id, String by, List<String> thanks, int m) =>
          Obstacle(
            id: id,
            position: const LatLng(45.54, 10.22),
            type: step,
            userId: by,
            reportedAt: now.subtract(Duration(minutes: 60 - m)),
            thankedBy: thanks,
          );
      final thankedGroup = Obstacle.merged([
        thanked('a', 'io', const ['x'], 0),
        thanked('b', 'altro', const ['x', 'y', 'z'], 1),
      ]);
      await tester.pumpWidget(sheet(thankedGroup, userId: 'io'));
      expect(
        find.text('1 persona ti ha ringraziato per questa segnalazione'),
        findsOneWidget,
      );
      await tester.pumpWidget(sheet(thankedGroup, userId: 'terzo'));
      expect(find.text('Ringraziato da 3 persone'), findsOneWidget);
    });

    testWidgets('«In attesa di invio» nella scheda solo se la segnalazione lo è', (
      tester,
    ) async {
      Obstacle make({required bool pending}) => Obstacle(
        id: 'q',
        position: const LatLng(45.54, 10.22),
        type: step,
        userId: 'io',
        pending: pending,
      );
      await tester.pumpWidget(sheet(make(pending: true)));
      expect(find.text('In attesa di invio'), findsOneWidget);
      await tester.pumpWidget(sheet(make(pending: false)));
      expect(find.text('In attesa di invio'), findsNothing);
    });

    testWidgets('il marker in attesa ha la nuvola e lo dice ai lettori di schermo', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      Widget marker({required bool pending}) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 40,
              height: 40,
              child: ObstacleMarker(
                color: Colors.red,
                icon: Icons.stairs_rounded,
                label: 'Ostacolo: $step',
                pending: pending,
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(marker(pending: true));
      expect(find.byIcon(Icons.cloud_upload_outlined), findsOneWidget);
      expect(
        find.bySemanticsLabel('Ostacolo: $step, in attesa di invio'),
        findsOneWidget,
      );
      await tester.pumpWidget(marker(pending: false));
      expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);
      expect(find.bySemanticsLabel('Ostacolo: $step'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('il marker mostra quante persone hanno segnalato', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 40,
                height: 40,
                child: ObstacleMarker(
                  color: group.color,
                  icon: group.icon,
                  count: group.reporterCount,
                  label: obstacleMarkerLabel(group, now),
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('3'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Ostacolo: $step, segnalato da 3 persone, affidabilità: '
          'confermato da più persone',
        ),
        findsOneWidget,
      );
      handle.dispose();
    });
  });

  group('segnalare foto e segnalazioni', () {
    Obstacle withPhoto({bool hidden = false, String by = 'autore'}) => Obstacle(
      id: 'p',
      position: const LatLng(45.54, 10.22),
      type: step,
      userId: by,
      hasPhoto: true,
      photoHidden: hidden,
      photoFlaggedBy: hidden ? const ['x'] : const [],
    );

    testWidgets('foto nascosta: agli altri non si carica', (tester) async {
      final loaded = <String>[];
      Future<Uint8List?> load(Obstacle obstacle) async {
        loaded.add(obstacle.id);
        return null;
      }

      await tester.pumpWidget(
        sheet(withPhoto(hidden: true), loadPhoto: load),
      );
      await tester.pumpAndSettle();
      expect(find.text('Foto nascosta in attesa di controllo'), findsOneWidget);
      expect(loaded, isEmpty);
    });

    testWidgets("l'autore vede la sua foto in revisione", (tester) async {
      final loaded = <String>[];
      Future<Uint8List?> load(Obstacle obstacle) async {
        loaded.add(obstacle.id);
        return null;
      }

      await tester.pumpWidget(
        sheet(withPhoto(hidden: true, by: 'io'), loadPhoto: load),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('La tua foto è in revisione: gli altri non la vedono'),
        findsOneWidget,
      );
      expect(find.text('Foto nascosta in attesa di controllo'), findsNothing);
      expect(loaded, ['p']);
      // L'autore non segnala la propria.
      expect(find.text('Segnala un problema'), findsNothing);
    });

    testWidgets('«Segnala un problema» per chi non è l\'autore', (
      tester,
    ) async {
      await tester.pumpWidget(sheet(withPhoto()));
      expect(find.text('Segnala un problema'), findsOneWidget);
    });

    Future<void> openFlagSheet(
      WidgetTester tester, {
      required bool canFlagPhoto,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FlagSheet(canFlagPhoto: canFlagPhoto),
          ),
        ),
      );
    }

    testWidgets('«Cosa non va?»: 5 motivi con la foto, 1 senza', (
      tester,
    ) async {
      await openFlagSheet(tester, canFlagPhoto: true);
      expect(find.text('Cosa non va?'), findsOneWidget);
      expect(find.byType(RadioListTile<FlagReason>), findsNWidgets(5));
      for (final reason in FlagReason.values) {
        expect(find.text(reason.label), findsOneWidget);
      }
      await openFlagSheet(tester, canFlagPhoto: false);
      expect(find.byType(RadioListTile<FlagReason>), findsOneWidget);
      expect(find.text(FlagReason.unreliable.label), findsOneWidget);
    });

    testWidgets('«Invia» si attiva solo dopo aver scelto', (tester) async {
      await openFlagSheet(tester, canFlagPhoto: true);
      FilledButton send() => tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Invia'),
      );
      expect(send().onPressed, isNull);
      await tester.tap(find.text(FlagReason.outdated.label));
      await tester.pump();
      expect(send().onPressed, isNotNull);
    });
  });
}
