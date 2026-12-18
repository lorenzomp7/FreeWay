import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Voce 85: la prova nel browser (tools/agents/smoke-browser.sh) in CI non deve
// fallire in silenzio. Il passo resta con continue-on-error (finché non ci
// sono 2 settimane di esecuzioni stabili), ma ha un id, scrive l'esito nel
// riepilogo e un passo finale fa fallire il job sui push a main e main_claude.
String read(String path) => File(path).readAsStringSync();

/// I passi del workflow come blocchi di testo (da `- name:` o `- run:` a
/// `- ` successivo allo stesso livello).
List<String> steps(String yaml) {
  final lines = yaml.split('\n');
  final blocks = <String>[];
  final current = <String>[];
  for (final line in lines) {
    if (RegExp(r'^      - ').hasMatch(line)) {
      if (current.isNotEmpty) blocks.add(current.join('\n'));
      current.clear();
    }
    if (current.isNotEmpty || RegExp(r'^      - ').hasMatch(line)) {
      current.add(line);
    }
  }
  if (current.isNotEmpty) blocks.add(current.join('\n'));
  return blocks;
}

void main() {
  final workflow = read('.github/workflows/agent-qa.yml');
  final all = steps(workflow);

  test('il passo della prova ha id smoke e continue-on-error', () {
    final smoke = all.singleWhere((s) => s.contains('bash tools/agents/smoke-browser.sh'));
    expect(smoke, contains('id: smoke'));
    expect(smoke, contains('continue-on-error: true'));
  });

  test('la sintassi dello script si controlla prima della prova', () {
    final syntax = all.indexWhere((s) => s.contains('bash -n tools/agents/smoke-browser.sh'));
    final smoke = all.indexWhere((s) => s.contains('bash tools/agents/smoke-browser.sh'));
    expect(syntax, isNonNegative);
    expect(syntax, lessThan(smoke));
  });

  test('un passo con always() scrive l\'esito nel riepilogo del job', () {
    final summary = all.singleWhere(
      (s) => s.contains(r'$GITHUB_STEP_SUMMARY') && s.contains('steps.smoke.outcome'),
    );
    expect(summary, contains('if: always()'));
    expect(summary, contains('Prova nel browser:'));
    expect(summary, contains('browser-qa-report'));
  });

  test('il passo finale blocca main e main_claude sui push, dopo l\'upload', () {
    final upload = all.indexWhere((s) => s.contains('actions/upload-artifact'));
    final block = all.indexWhere((s) => s.contains("steps.smoke.outcome == 'failure'") && s.contains('exit 1'));
    expect(upload, isNonNegative);
    expect(block, greaterThan(upload), reason: 'dopo l\'upload: gli screenshot si caricano comunque');
    expect(block, all.length - 1, reason: 'è l\'ultimo passo');
    final step = all[block];
    expect(step, contains('always()'));
    expect(step, contains("github.event_name == 'push'"));
    expect(step, contains('refs/heads/main'));
    expect(step, contains('refs/heads/main_claude'));
    expect(step, contains('::error::'));
    // Non blocca le pull request né le esecuzioni a mano.
    expect(step, isNot(contains('pull_request')));
    expect(step, isNot(contains('workflow_dispatch')));
  });

  test('lo script riprova una volta le misure fallite per la rete', () {
    final script = read('tools/agents/smoke-browser.sh');
    expect(script, contains('run_with_retry()'));
    expect(script, contains('run_with_retry desktop 1280 800'));
    expect(script, contains('run_with_retry telefono 390 844'));
    expect(script, isNot(contains(RegExp(r'^run_case (desktop|telefono)', multiLine: true))));
    expect(script, contains('NET_FAIL'));
    expect(script, contains('errore di rete, nuovo tentativo'));
    // I fallimenti che dipendono dai servizi esterni sono segnati come rete.
    for (final message in [
      'non si apre',
      'non riesco a scrivere la partenza',
      'non riesco a scrivere la destinazione',
      'il percorso non è stato calcolato',
      'percorso senza punteggio',
    ]) {
      final line = script.split('\n').firstWhere((l) => l.contains(message));
      expect(line, contains(' rete'), reason: message);
    }
    // Eccezioni JS e Flutter, zoom e bussola mai ripetuti.
    for (final message in ['eccezioni JS', 'eccezioni Flutter', 'non cambia lo zoom', 'la bussola non riporta']) {
      final line = script.split('\n').firstWhere((l) => l.contains(message));
      expect(line, isNot(contains(' rete')), reason: message);
    }
  });

  test('bash -n sullo script della prova', () {
    final result = Process.runSync('bash', ['-n', 'tools/agents/smoke-browser.sh']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });
}
