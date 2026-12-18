import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// La chiave openrouteservice sta solo sul server (tools/traffic-worker): l'app
// e il sito non la conoscono, i workflow di build non la passano e controllano
// che non sia finita nei file generati. La leggono solo «Deploy backend» e
// «Chiavi su Render».
String read(String path) => File(path).readAsStringSync();

void main() {
  test('in lib/ nessun ORS_API_KEY né api.openrouteservice.org', () {
    final tracked = Process.runSync('git', ['ls-files', '-z', 'lib']);
    expect(tracked.exitCode, 0, reason: 'git ls-files');
    final files = (tracked.stdout as String)
        .split('\u0000')
        .where((f) => f.endsWith('.dart') && File(f).existsSync())
        .toList();
    expect(files, contains('lib/services/routing_service.dart'));
    for (final f in files) {
      final text = read(f);
      expect(text, isNot(contains('ORS_API_KEY')), reason: f);
      expect(text, isNot(contains('api.openrouteservice.org')), reason: f);
    }
  });

  test('i build di sito e APK non passano la chiave e la cercano nei file', () {
    for (final f in ['pages.yml', 'build-apk.yml']) {
      final text = read('.github/workflows/$f');
      expect(text, isNot(contains('ORS_API_KEY')), reason: f);
    }
    expect(
      read('.github/workflows/pages.yml'),
      allOf(
        contains('Nessuna chiave openrouteservice nei file generati'),
        contains('build/web'),
      ),
    );
    expect(
      read('.github/workflows/build-apk.yml'),
      allOf(
        contains('Nessuna chiave openrouteservice nei file generati'),
        contains('app-release.apk'),
        contains('unzip'),
      ),
    );
    for (final f in ['pages.yml', 'build-apk.yml']) {
      final text = read('.github/workflows/$f');
      // Stampa solo il nome del file, mai la corrispondenza.
      expect(text, contains('grep -rlEa'), reason: f);
      expect(text, contains('5b3ce3597851110001cf6248'), reason: f);
      expect(text, contains('eyJvcmciOi'), reason: f);
    }
  });

  test('solo Deploy backend e Chiavi su Render prendono ORS_API_KEY', () {
    for (final f in ['deploy-backend.yml', 'chiavi-render.yml']) {
      expect(
        read('.github/workflows/$f'),
        contains(r'ORS_API_KEY: ${{ secrets.ORS_API_KEY }}'),
        reason: f,
      );
    }
    expect(read('.github/workflows/chiavi-render.yml'), contains('HERE_API_KEY TOMTOM_KEY ORS_API_KEY'));
    final workflows = Directory('.github/workflows')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.yml'));
    for (final f in workflows) {
      final name = f.uri.pathSegments.last;
      if (name == 'deploy-backend.yml' || name == 'chiavi-render.yml') continue;
      expect(f.readAsStringSync(), isNot(contains('ORS_API_KEY')), reason: name);
    }
  });

  test('render.yaml: ORS_API_KEY non sincronizzata dal Blueprint', () {
    final text = read('render.yaml');
    expect(text, matches(RegExp(r'- key: ORS_API_KEY\s*\n\s*sync: false')));
    expect(text, contains('LIMITE_MESE_ORS'));
    expect(text, contains('LIMITE_UTENTE_GIORNO_ORS'));
    final compose = read('deploy/compose.yml');
    expect(compose, contains('LIMITE_MESE_ORS: "55000"'));
    expect(compose, contains('LIMITE_UTENTE_GIORNO_ORS: "100"'));
  });
}
