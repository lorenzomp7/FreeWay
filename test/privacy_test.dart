import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/models/info_page.dart';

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

    test('torna al sito', () {
      expect(html, contains('href="../"'));
    });
  });
}
