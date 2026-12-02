import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// La repo è pubblica: l'IP della VM sta solo nel secret VM_HOST (come in
// BoatRadar). Nessun file tracciato da git lo scrive, né come IP (al posto del
// secret o della variabile) né dentro un nome sslip.io; l'unico IP ammesso
// negli esempi è 130.61.10.20.
void main() {
  test("l'IP della VM non è scritto nella repo: solo il secret VM_HOST", () {
    final tracked = Process.runSync('git', ['ls-files', '-z']);
    expect(tracked.exitCode, 0, reason: 'git ls-files');
    final files = (tracked.stdout as String)
        .split('\u0000')
        .where((f) => RegExp(r'\.(ya?ml|md|dart|mjs|js|json|sh)$').hasMatch(f) || f.endsWith('Dockerfile'))
        .where((f) => !f.endsWith('package-lock.json') && File(f).existsSync())
        .toList();
    expect(files, contains('.github/workflows/sentinella.yml'));
    const examples = {'130-61-10-20', '130.61.10.20'};
    // indirizzi locali e privati (servizi dei test, container) non sono l'IP della VM
    final local = RegExp(r'^(127\.|0\.0\.0\.0$|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)');
    final sslip = RegExp(r'\b(\d{1,3}(?:-\d{1,3}){3})\.sslip\.io');
    final vmHost = RegExp(r'VM_HOST\s*[:=]\s*\$\{\{([^}]*)\}\}');
    final ipv4 = RegExp(r'\b\d{1,3}(?:\.\d{1,3}){3}\b');
    for (final f in files) {
      final text = File(f).readAsStringSync();
      for (final m in sslip.allMatches(text)) {
        expect(examples, contains(m.group(1)),
            reason: '$f: nome sslip.io con un IP vero: usa il secret VM_HOST');
      }
      for (final m in vmHost.allMatches(text)) {
        expect(m.group(1)!.trim(), 'secrets.VM_HOST',
            reason: '$f: VM_HOST va preso solo dal secret, senza IP di riserva');
      }
      if (f.startsWith('.github/workflows/')) {
        for (final m in ipv4.allMatches(text)) {
          expect(examples.contains(m.group(0)) || local.hasMatch(m.group(0)!), isTrue,
              reason: '$f: indirizzo IPv4 scritto nel file: usa il secret VM_HOST');
        }
      }
    }
    // i workflow che usano la VM nascondono nei log anche la forma con i trattini
    for (final f in ['deploy-backend.yml', 'sentinella.yml', 'pages.yml', 'build-apk.yml']) {
      expect(File('.github/workflows/$f').readAsStringSync(),
          matches(RegExp(r'::add-mask::\$\{?(?:VM_HOST//\./-\}|ip\b)')),
          reason: '$f: ::add-mask:: della forma con i trattini');
    }
  });
}
