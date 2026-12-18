import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/info_page.dart';
import 'package:freeway/screens/login_screen.dart';
import 'package:freeway/services/open_link.dart';
import 'package:freeway/widgets/info_sheet.dart';

/// Pagina «Privacy» statica (voce 106): pubblicata con il sito su GitHub Pages.
void main() {
  final file = File('web/privacy/index.html');

  test("l'URL dell'informativa è quello di GitHub Pages", () {
    expect(kPrivacyUrl, endsWith('/FreeWay/privacy/'));
    expect(kPrivacyUrl, startsWith('https://'));
  });

  group('web/privacy/index.html', () {
    late String html;
    late String italian;
    late String english;

    setUpAll(() {
      expect(file.existsSync(), isTrue);
      html = file.readAsStringSync();
      final split = html.indexOf('<section lang="en"');
      expect(split, greaterThan(0), reason: 'manca la sezione inglese');
      italian = html.substring(0, split);
      english = html.substring(split);
    });

    test('ha le due lingue', () {
      expect(html, contains('<html lang="it"'));
      expect(html, contains('<section lang="en"'));
      expect(html, contains('id="en"'));
    });

    test('«In breve» è il primo h2 di ogni lingua', () {
      final h2 = RegExp(r'<h2[^>]*>(.*?)</h2>', dotAll: true);
      expect(h2.firstMatch(italian)!.group(1), contains('In breve'));
      expect(h2.firstMatch(english)!.group(1), contains('In short'));
    });

    test("titolare ed email compaiono in italiano e in inglese", () {
      for (final part in [italian, english]) {
        expect(part, contains(kPrivacyContact));
        expect(part, contains(kPrivacyController));
      }
    });

    test('ha la data di entrata in vigore', () {
      expect(
        italian,
        matches(RegExp(r'In vigore dal\s+\d{1,2}\s+\w+\s+\d{4}', dotAll: true)),
      );
      expect(
        english,
        matches(RegExp(r'Effective date\s+\d{1,2}\s+\w+\s+\d{4}', dotAll: true)),
      );
    });

    test('cita i fornitori e il Garante', () {
      for (final word in [
        'Firebase',
        'HERE',
        'TomTom',
        'Oracle',
        'Render',
        'Garante',
      ]) {
        expect(italian, contains(word), reason: word);
      }
      expect(english, contains('Garante'));
    });

    test('non promette ciò che non esiste ancora', () {
      expect(html, contains('In arrivo (non ancora attivo)'));
      // Prima di «In arrivo» non si dice che le foto sono senza metadati.
      final beforeSoon = italian.substring(
        0,
        italian.indexOf('In arrivo (non ancora attivo)'),
      );
      expect(beforeSoon.toLowerCase(), isNot(contains('senza metadati')));
      expect(html.toLowerCase(), isNot(contains('cancellato dopo 4 ore')));
    });

    test('in inglese non promette ciò che non esiste ancora', () {
      final soon = english.indexOf('Coming soon (not yet active)');
      expect(soon, greaterThan(0));
      final before = english.substring(0, soon).toLowerCase();
      expect(before, isNot(contains('metadata')));
      expect(before, isNot(contains('private zone')));
      final beforeIt = italian
          .substring(0, italian.indexOf('In arrivo (non ancora attivo)'))
          .toLowerCase();
      expect(beforeIt, isNot(contains('metadati')));
      expect(beforeIt, isNot(contains('zona privata')));
    });

    test('dice quanto la scheda interna: ingresso, 200 m, elenchi, dispositivo', () {
      expect(italian.toLowerCase(), contains('ingresso'));
      expect(italian, contains('200 m'));
      expect(italian, contains('negli elenchi'));
      expect(italian, contains('il viaggio in corso (per 3 ore)'));
      expect(italian, contains('il conteggio del tuo contributo'));
      expect(english.toLowerCase(), contains('entrance'));
      expect(english, contains('200 m'));
      expect(english, contains('in the lists'));
      expect(english, contains('trip in progress (for 3 hours)'));
      expect(english, contains('Data on your device'));
      expect(english, contains('contribution count'));
    });

    test('«In breve» non dice che la posizione non è salvata senza la riserva', () {
      expect(italian, contains('"sul posto"'));
      final breve = italian.substring(0, italian.indexOf('Titolare del trattamento'));
      expect(breve, contains('sul posto'));
      final breveEn = english.substring(0, english.indexOf('<h2>Controller'));
      expect(breveEn, contains('on site'));
    });

    test('c\'è il promemoria per le voci 104 e 43', () {
      expect(html, contains('voci 104 e 43'));
    });

    test('«Casa» e «Lavoro» restano sul dispositivo, in entrambe le lingue', () {
      expect(italian, contains('restano solo sul tuo dispositivo'));
      expect(english, contains('stay on your device only'));
    });

    test('ogni link esterno è https o mailto', () {
      final links = RegExp(r'href="([^"]*)"').allMatches(html);
      for (final m in links) {
        final url = m.group(1)!;
        expect(
          url.startsWith('https://') ||
              url.startsWith('mailto:') ||
              url.startsWith('#') ||
              url.startsWith('../'),
          isTrue,
          reason: url,
        );
      }
    });

    test('torna al sito', () {
      expect(html, contains('href="../"'));
    });
  });

  test('la scheda interna non promette metadati rimossi né zona privata', () {
    final text = [...privacyPage.paragraphs, ...privacyPage.bullets]
        .join(' ')
        .toLowerCase();
    expect(text, isNot(contains('senza metadati')));
    expect(text, isNot(contains('zona privata')));
  });

  test("nell'APK openLink chiede al canale freeway/link di aprire l'URL", () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('freeway/link');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    openLink(kPrivacyUrl);
    await pumpEventQueue();
    expect(calls, hasLength(1));
    expect(calls.single.method, 'open');
    expect(calls.single.arguments, kPrivacyUrl);
  });

  test('senza il canale (test, desktop) openLink non fa danni', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    openLink(kPrivacyUrl);
    await pumpEventQueue();
  });

  testWidgets('la scheda Privacy offre «Leggi l\'informativa completa»', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: InfoSheet(page: privacyPage))),
    );
    expect(find.text("Leggi l'informativa completa"), findsOneWidget);
    expect(privacyPage.url, kPrivacyUrl);
  });

  testWidgets('le altre schede non hanno il pulsante', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: InfoSheet(page: infoPages.first))),
    );
    expect(find.text("Leggi l'informativa completa"), findsNothing);
  });

  group('schermata di accesso', () {
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: LoginScreen()));
    }

    testWidgets('in accesso c\'è «Informativa sulla privacy»', (tester) async {
      await open(tester);
      expect(find.text('Informativa sulla privacy'), findsOneWidget);
      expect(
        find.text("Registrandoti dichiari di aver letto l'informativa"),
        findsNothing,
      );
    });

    testWidgets('in registrazione c\'è la dichiarazione di lettura', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.text('Registrati'));
      await tester.pumpAndSettle();
      expect(
        find.text("Registrandoti dichiari di aver letto l'informativa"),
        findsOneWidget,
      );
      expect(find.text('Informativa sulla privacy'), findsNothing);
    });

    testWidgets('il piè di pagina ha il link all\'informativa completa', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('Informativa privacy completa'), findsOneWidget);
    });
  });
}
