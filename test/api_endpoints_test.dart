import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/api_endpoints.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const vm = 'https://freeway.vm.example';
const render = 'https://freeway.render.example';

/// Risultato di una richiesta: il codice HTTP o l'errore lanciato.
Future<Object?> outcome(Future<http.Response> request) =>
    request.then<Object?>((r) => r.statusCode, onError: (Object e) => e);

void main() {
  test('indirizzi predefiniti: VM solo da TRAFFIC_URL, Render di FreeWay', () {
    // l'IP della VM non è scritto nell'app: lo dà il build con TRAFFIC_URL
    expect(kApiUrl, const String.fromEnvironment('TRAFFIC_URL'));
    expect(kApiBackupUrl, startsWith('https://freeway-api'));
    expect(kApiBackupUrl, endsWith('.onrender.com'));
  });

  test('con la VM che risponde Render non si chiama', () async {
    final asked = <String>[];
    final client = MockClient((r) async {
      asked.add(r.url.origin);
      return http.Response('ok', 200);
    });
    final endpoints = ApiEndpoints([vm, render], probeClient: client);
    final response = await endpoints.get(client, (b) => Uri.parse('$b/health'));
    expect(response.statusCode, 200);
    expect(asked, [vm]);
  });

  test(
    'VM giù: al secondo errore di fila si va a Render, che resta per 5 minuti',
    () async {
      var now = DateTime(2026, 12, 1, 10);
      final asked = <String>[];
      var vmDown = true;
      final client = MockClient((r) async {
        asked.add(r.url.origin);
        if (r.url.origin == vm && vmDown) {
          return http.Response('Bad Gateway', 502);
        }
        return http.Response('ok', 200);
      });
      final endpoints = ApiEndpoints([vm, render], clock: () => now, probeClient: client);
      Future<Object?> ask() =>
          outcome(endpoints.get(client, (b) => Uri.parse('$b/here/route')));

      // Primo errore: niente Render, la richiesta fallisce.
      expect(await ask(), isA<http.ClientException>());
      expect(asked, [vm]);

      // Secondo errore dopo 4 s: la stessa richiesta va a Render.
      asked.clear();
      now = now.add(const Duration(seconds: 4));
      expect(await ask(), 200);
      expect(asked, [vm, render]);

      // Nei 5 minuti dopo si va dritti a Render.
      asked.clear();
      now = now.add(const Duration(minutes: 4));
      vmDown = false;
      expect(await ask(), 200);
      expect(asked, [render]);

      // Poi si riprova la VM e, se risponde, si torna lì.
      asked.clear();
      now = now.add(const Duration(minutes: 2));
      expect(await ask(), 200);
      expect(asked, [vm]);
      asked.clear();
      expect(await ask(), 200);
      expect(asked, [vm]);
    },
  );

  test(
    'errore di rete o tempo scaduto: al secondo di fila si prova Render',
    () async {
      var now = DateTime(2026, 12, 1, 10);
      final asked = <String>[];
      final client = MockClient((r) async {
        asked.add(r.url.origin);
        if (r.url.origin == vm) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        return http.Response('ok', 200);
      });
      final endpoints = ApiEndpoints(
        [vm, render],
        primaryTimeout: const Duration(milliseconds: 50),
        clock: () => now,
        probeClient: client,
      );
      expect(
        await outcome(endpoints.get(client, (b) => Uri.parse(b))),
        isA<TimeoutException>(),
      );
      expect(asked, [vm]);
      now = now.add(const Duration(seconds: 4));
      expect(await outcome(endpoints.get(client, (b) => Uri.parse(b))), 200);
      expect(asked, [vm, vm, render]);

      var refusedNow = DateTime(2026, 12, 1, 10);
      final failing = MockClient((r) async {
        if (r.url.origin == vm) throw http.ClientException('Connection refused');
        return http.Response('ok', 200);
      });
      final refused = ApiEndpoints([vm, render], clock: () => refusedNow, probeClient: failing);
      expect(
        await outcome(refused.get(failing, (b) => Uri.parse(b))),
        isA<http.ClientException>(),
      );
      refusedNow = refusedNow.add(const Duration(seconds: 4));
      expect(await outcome(refused.get(failing, (b) => Uri.parse(b))), 200);
    },
  );

  test('rifiuti veri (accesso, tetti) non passano a Render', () async {
    for (final code in [400, 401, 403, 429, 503]) {
      final asked = <String>[];
      final client = MockClient((r) async {
        asked.add(r.url.origin);
        return http.Response('no', code);
      });
      final endpoints = ApiEndpoints([vm, render], probeClient: client);
      final response = await endpoints.get(client, (b) => Uri.parse(b));
      expect(response.statusCode, code);
      expect(asked, [vm], reason: 'HTTP $code');
    }
  });

  test('nessuno risponde: errore; senza indirizzi: spento', () async {
    var now = DateTime(2026, 12, 1, 10);
    final client = MockClient((_) async => throw http.ClientException('giù'));
    final endpoints = ApiEndpoints([vm, render], clock: () => now, probeClient: client);
    for (var i = 0; i < 2; i++) {
      await expectLater(
        endpoints.get(client, (b) => Uri.parse(b)),
        throwsA(isA<http.ClientException>()),
      );
      now = now.add(const Duration(seconds: 4));
    }
    expect(ApiEndpoints(['', '']).isEnabled, isFalse);
    // Entrambi 500: al secondo errore della VM si restituisce quello di
    // Render, l'ultimo server.
    var both500Now = DateTime(2026, 12, 1, 10);
    final down = MockClient((_) async => http.Response('x', 500));
    final both500 = ApiEndpoints([vm, render], clock: () => both500Now, probeClient: down);
    expect(
      await outcome(both500.get(down, (b) => Uri.parse(b))),
      isA<http.ClientException>(),
    );
    both500Now = both500Now.add(const Duration(seconds: 4));
    expect(await outcome(both500.get(down, (b) => Uri.parse(b))), 500);
  });

  test('Due colpi: un errore isolato della VM non porta a Render', () async {
    var now = DateTime(2026, 12, 6, 10);
    final asked = <String>[];
    var vmDown = true;
    final client = MockClient((r) async {
      asked.add(r.url.origin);
      if (r.url.origin == vm && vmDown) {
        throw http.ClientException('Connection reset');
      }
      return http.Response('ok', 200);
    });
    final endpoints = ApiEndpoints([vm, render], clock: () => now, probeClient: client);
    Future<Object?> ask() =>
        outcome(endpoints.get(client, (b) => Uri.parse('$b/here/search')));

    // Due richieste insieme che falliscono: un colpo solo.
    final first = await Future.wait([ask(), ask()]);
    expect(first, everyElement(isA<http.ClientException>()));
    expect(asked, [vm, vm]);

    // Nei 3 s dopo il primo colpo nessun server: errore subito.
    asked.clear();
    now = now.add(const Duration(seconds: 2));
    expect(await ask(), isA<StateError>());
    expect(asked, isEmpty);

    // Dopo i 3 s la VM si riprova: risponde, i colpi si azzerano.
    now = now.add(const Duration(seconds: 2));
    vmDown = false;
    expect(await ask(), 200);
    expect(asked, [vm]);

    // Un nuovo errore è di nuovo il primo: niente Render.
    asked.clear();
    vmDown = true;
    now = now.add(const Duration(seconds: 10));
    expect(await ask(), isA<http.ClientException>());
    expect(asked, [vm]);

    // Un secondo errore oltre i 60 s dal primo non è «di fila».
    asked.clear();
    now = now.add(const Duration(seconds: 61));
    expect(await ask(), isA<http.ClientException>());
    expect(asked, [vm]);
    now = now.add(const Duration(seconds: 3));
    expect(await ask(), 200);
    expect(asked, [vm, vm, render], reason: 'questo sì, di fila');
  });

  test('Render già sveglio si usa anche al primo errore della VM', () async {
    var now = DateTime(2026, 12, 6, 10);
    final asked = <String>[];
    var vmDown = true;
    final client = MockClient((r) async {
      asked.add('${r.url.origin}${r.url.path}');
      if (r.url.origin == vm && vmDown) {
        throw http.ClientException('Connection refused');
      }
      return http.Response('{"ok":true}', 200);
    });
    final endpoints = ApiEndpoints(
      [vm, render],
      wakeTimeout: const Duration(seconds: 5),
      clock: () => now,
      probeClient: client,
    );
    Future<Object?> ask() =>
        outcome(endpoints.get(client, (b) => Uri.parse('$b/here/search')));

    // Due errori di fila: Render si sveglia e risponde.
    expect(await ask(), isA<http.ClientException>());
    now = now.add(const Duration(seconds: 3));
    expect(await ask(), 200);
    // VM di nuovo su dopo la pausa e la preferenza.
    vmDown = false;
    now = now.add(const Duration(minutes: 6));
    expect(await ask(), 200);
    vmDown = true;

    // Render ha risposto 6 minuti fa: è sveglio, nessun risveglio da fare.
    asked.clear();
    now = now.add(const Duration(seconds: 10));
    expect(await ask(), 200);
    expect(asked, ['$vm/here/search', '$render/here/search']);
    // E nei 3 s di conferma si va dritti a lui.
    asked.clear();
    now = now.add(const Duration(seconds: 1));
    expect(await ask(), 200);
    expect(asked, ['$render/here/search']);
  });

  test('Render che risponde 503 non diventa il server preferito', () async {
    var now = DateTime(2026, 12, 6, 10);
    final asked = <String>[];
    final client = MockClient((r) async {
      asked.add(r.url.origin);
      if (r.url.origin == vm) return http.Response('Bad Gateway', 502);
      return http.Response('Riserva in attesa', 503);
    });
    final endpoints = ApiEndpoints([vm, render], clock: () => now, probeClient: client);
    Future<Object?> ask() =>
        outcome(endpoints.get(client, (b) => Uri.parse(b)));

    expect(await ask(), isA<http.ClientException>());
    now = now.add(const Duration(seconds: 4));
    expect(await ask(), 503);
    expect(asked, [vm, vm, render]);
    expect(endpoints.order, [vm, render], reason: 'nessuna preferenza');
    // Finita la pausa della VM, la richiesta riparte dalla VM.
    asked.clear();
    now = now.add(const Duration(seconds: 61));
    await ask();
    expect(asked.first, vm);
  });

  test(
    'Render preferito che risponde 503 a VM tornata: la stessa richiesta va alla VM',
    () async {
      var now = DateTime(2026, 12, 6, 10);
      final asked = <String>[];
      var vmDown = true;
      var renderWaiting = false;
      final client = MockClient((r) async {
        asked.add(r.url.origin);
        if (r.url.origin == vm) {
          return vmDown
              ? http.Response('Bad Gateway', 502)
              : http.Response('ok', 200);
        }
        return renderWaiting
            ? http.Response('Riserva in attesa', 503)
            : http.Response('ok', 200);
      });
      final endpoints = ApiEndpoints([vm, render], clock: () => now, probeClient: client);
      Future<Object?> ask() =>
          outcome(endpoints.get(client, (b) => Uri.parse(b)));

      // VM giù due volte: Render risponde e diventa il preferito.
      await ask();
      now = now.add(const Duration(seconds: 4));
      expect(await ask(), 200);
      expect(endpoints.order, [render, vm]);

      // Dopo la pausa (60 s) la VM torna e la staffetta di Render va in
      // attesa: Render risponde 503 e la stessa richiesta prova la VM.
      now = now.add(const Duration(seconds: 90));
      vmDown = false;
      renderWaiting = true;
      asked.clear();
      expect(await ask(), 200);
      expect(asked, [render, vm]);
      expect(endpoints.order, [vm, render]);
      asked.clear();
      expect(await ask(), 200);
      expect(asked, [vm]);
    },
  );

  test(
    'VM in pausa: per 60 s si va dritti alla riserva, poi si riprova la VM',
    () async {
      var now = DateTime(2026, 12, 6, 10);
      final asked = <String>[];
      var vmDown = true;
      // Render risponde 500: nessuna preferenza e nessuna fine della pausa
      // (che un suo 503 darebbe), così si vede solo la pausa della VM.
      final client = MockClient((r) async {
        asked.add(r.url.origin);
        if (r.url.origin == vm) {
          if (vmDown) throw http.ClientException('Connection refused');
          return http.Response('ok', 200);
        }
        return http.Response('Errore', 500);
      });
      final endpoints = ApiEndpoints([vm, render], clock: () => now, probeClient: client);
      Future<Object?> ask() =>
          outcome(endpoints.get(client, (b) => Uri.parse(b)));

      expect(await ask(), isA<http.ClientException>());
      now = now.add(const Duration(seconds: 4));
      expect(await ask(), 500);
      expect(asked, [vm, vm, render]);

      // Nei 60 s dopo il secondo errore la VM non si prova.
      asked.clear();
      now = now.add(const Duration(seconds: 30));
      expect(await ask(), 500);
      now = now.add(const Duration(seconds: 29));
      vmDown = false;
      expect(await ask(), 500);
      expect(asked, [render, render]);

      // Poi si riprova e, se risponde, si torna lì.
      asked.clear();
      now = now.add(const Duration(seconds: 2));
      expect(await ask(), 200);
      expect(asked, [vm]);
    },
  );

  test(
    'Render che risponde 503 con la VM in pausa: la pausa finisce e la richiesta dopo riprova la VM',
    () async {
      var now = DateTime(2026, 12, 6, 10);
      final asked = <String>[];
      var vmDown = true;
      final client = MockClient((r) async {
        asked.add(r.url.origin);
        if (r.url.origin == vm) {
          if (vmDown) throw http.ClientException('Connection refused');
          return http.Response('ok', 200);
        }
        return http.Response('Riserva in attesa', 503);
      });
      final endpoints = ApiEndpoints(
        [vm, render],
        clock: () => now,
        probeClient: client,
      );
      Future<Object?> ask() =>
          outcome(endpoints.get(client, (b) => Uri.parse(b)));

      // Due errori della VM: pausa. Nella stessa richiesta la VM è stata
      // provata, quindi il 503 di Render non toglie la pausa.
      expect(await ask(), isA<http.ClientException>());
      now = now.add(const Duration(seconds: 4));
      expect(await ask(), 503);

      // VM in pausa e telefono di nuovo in rete: Render, che vede la VM su,
      // risponde 503. La pausa finisce.
      asked.clear();
      vmDown = false;
      now = now.add(const Duration(seconds: 10));
      expect(await ask(), 503);
      expect(asked, [render]);

      // La richiesta dopo (ancora dentro i 60 s) riprova la VM.
      asked.clear();
      now = now.add(const Duration(seconds: 1));
      expect(await ask(), 200);
      expect(asked, [vm]);
    },
  );

  test(
    'Prova e risvegli usano il client proprio, non quello della richiesta',
    () async {
      final asked = <String>[];
      final probed = <String>[];
      // Il client della richiesta (quello di una schermata) dà solo errori,
      // come dopo un dispose; quello della prova raggiunge la VM.
      final client = MockClient((r) async {
        asked.add('${r.url.origin}${r.url.path}');
        throw http.ClientException('Client is already closed');
      });
      final probe = MockClient((r) async {
        probed.add('${r.url.origin}${r.url.path}');
        return http.Response('{"ok":true}', 200);
      });
      final endpoints = ApiEndpoints(
        [vm, render],
        confirm: const Duration(milliseconds: 50),
        primaryTimeout: const Duration(milliseconds: 200),
        wakeTimeout: const Duration(seconds: 5),
        probeClient: probe,
      );
      expect(
        await outcome(endpoints.get(client, (b) => Uri.parse('$b/here/route'))),
        isA<http.ClientException>(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      // La prova è passata dal client proprio e la VM risponde: niente
      // pausa, niente risveglio di Render.
      expect(probed, ['$vm/health']);
      expect(asked, ['$vm/here/route']);
      expect(endpoints.order, [vm, render]);
    },
  );

  test('Senza riserve utilizzabili l\'errore arriva subito', () async {
    var now = DateTime(2026, 12, 6, 10);
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      throw http.ClientException('Connection refused');
    });
    final endpoints = ApiEndpoints([vm], clock: () => now, probeClient: client);
    Future<Object?> ask() =>
        outcome(endpoints.get(client, (b) => Uri.parse(b)));

    expect(await ask(), isA<http.ClientException>());
    expect(calls, 1);
    // Nei 3 s di conferma: errore senza nessuna richiesta.
    now = now.add(const Duration(seconds: 1));
    expect(await ask(), isA<StateError>());
    expect(calls, 1);
    // Secondo errore: pausa della VM.
    now = now.add(const Duration(seconds: 3));
    expect(await ask(), isA<http.ClientException>());
    expect(calls, 2);
    // VM in pausa e nessuna riserva: errore senza nessuna richiesta.
    now = now.add(const Duration(seconds: 10));
    expect(await ask(), isA<StateError>());
    expect(calls, 2);
    // Finita la pausa si riprova.
    now = now.add(const Duration(seconds: 60));
    expect(await ask(), isA<http.ClientException>());
    expect(calls, 3);
  });

  test('Con la VM che risponde Render non si sveglia mai', () async {
    final asked = <String>[];
    final client = MockClient((r) async {
      asked.add('${r.url.origin}${r.url.path}');
      return http.Response('ok', 200);
    });
    final endpoints = ApiEndpoints(
      [vm, render],
      wakeTimeout: const Duration(seconds: 5),
      probeClient: client,
    );
    for (var i = 0; i < 3; i++) {
      await endpoints.get(client, (b) => Uri.parse('$b/here/route'));
    }
    expect(asked, List.filled(3, '$vm/here/route'));
  });

  test('Primo errore della VM: la richiesta non sveglia Render', () async {
    final asked = <String>[];
    final client = MockClient((r) async {
      asked.add('${r.url.origin}${r.url.path}');
      if (r.url.origin == vm) throw http.ClientException('Connection reset');
      return http.Response('{"ok":true}', 200);
    });
    final endpoints = ApiEndpoints(
      [vm, render],
      wakeTimeout: const Duration(seconds: 5),
      probeClient: client,
    );
    expect(
      await outcome(endpoints.get(client, (b) => Uri.parse('$b/here/route'))),
      isA<http.ClientException>(),
    );
    expect(asked, ['$vm/here/route']);
  });

  // Nei test che seguono l'orologio è finto: il secondo errore si ottiene
  // con una seconda richiesta 4 s dopo la prima (oltre i 3 s di confirm). La
  // prova in sottofondo (un timer vero di 3 s) si annulla al secondo colpo.

  test(
    'Render forse addormentato: risveglio in sottofondo, la richiesta lo salta subito',
    () async {
      var now = DateTime(2026, 12, 6, 10);
      final wake = Completer<http.Response>();
      final asked = <String>[];
      final client = MockClient((r) async {
        asked.add('${r.url.origin}${r.url.path}');
        if (r.url.origin == vm) throw http.ClientException('Connection refused');
        if (r.url.path == '/health') return wake.future;
        return http.Response('ok', 200);
      });
      final endpoints = ApiEndpoints(
        [vm, render],
        wakeTimeout: const Duration(seconds: 5),
        wakeWait: const Duration(milliseconds: 50),
        clock: () => now,
        probeClient: client,
      );
      Future<Object?> ask() =>
          outcome(endpoints.get(client, (b) => Uri.parse('$b/here/route')));

      expect(await ask(), isA<http.ClientException>());
      asked.clear();
      now = now.add(const Duration(seconds: 4));
      final watch = Stopwatch()..start();
      expect(await ask(), isA<http.ClientException>());
      expect(
        watch.elapsed,
        lessThan(const Duration(seconds: 2)),
        reason: 'si aspetta solo wakeWait, non il risveglio',
      );
      expect(asked, ['$vm/here/route', '$render/health']);

      // Render si sveglia: la richiesta dopo va a Render (VM in pausa).
      wake.complete(http.Response('{"ok":true}', 200));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      asked.clear();
      expect(await ask(), 200);
      expect(asked, ['$render/here/route']);
    },
  );

  test(
    'Render già sveglio: il risveglio risponde entro l\'attesa e la stessa richiesta passa',
    () async {
      var now = DateTime(2026, 12, 6, 10);
      final asked = <String>[];
      final client = MockClient((r) async {
        asked.add('${r.url.origin}${r.url.path}');
        if (r.url.origin == vm) return http.Response('Bad Gateway', 502);
        return http.Response('{"ok":true}', 200);
      });
      final endpoints = ApiEndpoints(
        [vm, render],
        wakeTimeout: const Duration(seconds: 5),
        clock: () => now,
        probeClient: client,
      );
      Future<Object?> ask() =>
          outcome(endpoints.get(client, (b) => Uri.parse('$b/here/route')));

      expect(await ask(), isA<http.ClientException>());
      asked.clear();
      now = now.add(const Duration(seconds: 4));
      expect(await ask(), 200);
      expect(asked, [
        '$vm/here/route',
        '$render/health',
        '$render/here/route',
      ]);
    },
  );

  test('Un solo risveglio alla volta', () async {
    var now = DateTime(2026, 12, 6, 10);
    final wake = Completer<http.Response>();
    var health = 0;
    var served = 0;
    final client = MockClient((r) async {
      if (r.url.origin == vm) throw http.ClientException('Connection refused');
      if (r.url.path == '/health') {
        health++;
        return wake.future;
      }
      served++;
      return http.Response('ok', 200);
    });
    final endpoints = ApiEndpoints(
      [vm, render],
      wakeTimeout: const Duration(seconds: 5),
      wakeWait: const Duration(milliseconds: 300),
      clock: () => now,
      probeClient: client,
    );
    Future<Object?> ask() =>
        outcome(endpoints.get(client, (b) => Uri.parse('$b/here/search')));

    expect(await ask(), isA<http.ClientException>());
    expect(health, 0, reason: 'primo colpo: nessun risveglio');
    now = now.add(const Duration(seconds: 4));

    // Tre richieste insieme: un solo risveglio, tutte saltano Render.
    final results = await Future.wait([ask(), ask(), ask()]);
    expect(results, everyElement(isA<http.ClientException>()));
    expect(health, 1);

    // Attesa finita, risveglio ancora in corso: si salta subito, senza
    // un secondo risveglio. La VM è in pausa e Render saltato: nessun server
    // da provare, l'errore arriva subito.
    final watch = Stopwatch()..start();
    expect(await ask(), isA<StateError>());
    expect(watch.elapsed, lessThan(const Duration(milliseconds: 200)));
    expect(health, 1);
    expect(served, 0);

    // Risveglio riuscito: si serve da Render senza altri risvegli.
    wake.complete(http.Response('{"ok":true}', 200));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(await ask(), 200);
    expect(health, 1);
    expect(served, 1);
  });

  test('Risveglio fallito: la richiesta dopo ne avvia un altro', () async {
    var now = DateTime(2026, 12, 6, 10);
    var health = 0;
    var renderAwake = false;
    final client = MockClient((r) async {
      if (r.url.origin == vm) throw http.ClientException('Connection refused');
      if (r.url.path == '/health') {
        health++;
        if (!renderAwake) throw http.ClientException('Connection reset');
      }
      return http.Response('{"ok":true}', 200);
    });
    final endpoints = ApiEndpoints(
      [vm, render],
      wakeTimeout: const Duration(seconds: 5),
      wakeWait: const Duration(milliseconds: 200),
      clock: () => now,
      probeClient: client,
    );
    Future<Object?> ask() =>
        outcome(endpoints.get(client, (b) => Uri.parse('$b/here/search')));

    expect(await ask(), isA<http.ClientException>());
    expect(health, 0);
    now = now.add(const Duration(seconds: 4));
    expect(await ask(), isA<http.ClientException>());
    expect(health, 1);
    // VM in pausa: la richiesta va solo a Render, che si prova a svegliare
    // di nuovo; fallito anche questo, nessun server da provare.
    expect(await ask(), isA<StateError>());
    expect(health, 2, reason: 'il risveglio fallito non resta in corso');
    renderAwake = true;
    expect(await ask(), 200);
    expect(health, 3);
  });

  test('Sveglia per 10 minuti, rinnovata da ogni risposta riuscita', () async {
    var now = DateTime(2026, 12, 6, 10);
    var health = 0;
    final client = MockClient((r) async {
      if (r.url.origin == vm) throw http.ClientException('Connection refused');
      if (r.url.path == '/health') health++;
      return http.Response('{"ok":true}', 200);
    });
    final endpoints = ApiEndpoints(
      [vm, render],
      wakeTimeout: const Duration(seconds: 5),
      clock: () => now,
      probeClient: client,
    );
    Future<Object?> ask() =>
        outcome(endpoints.get(client, (b) => Uri.parse('$b/here/search')));

    expect(await ask(), isA<http.ClientException>());
    now = now.add(const Duration(seconds: 4));
    expect(await ask(), 200);
    expect(health, 1);
    // Render sveglio: al primo errore della VM si va da lui, senza risveglio.
    now = now.add(const Duration(minutes: 9));
    expect(await ask(), 200);
    expect(health, 1, reason: 'ancora sveglio: nessun risveglio');
    // La risposta dei 9 minuti ha rinnovato la sveglia fino ai 19.
    now = now.add(const Duration(minutes: 9));
    expect(await ask(), 200);
    expect(health, 1);
    // 11 minuti senza risposte: forse addormentato. Al primo errore della VM
    // niente Render; al secondo il risveglio.
    now = now.add(const Duration(minutes: 11));
    expect(await ask(), isA<http.ClientException>());
    expect(health, 1);
    now = now.add(const Duration(seconds: 4));
    expect(await ask(), 200);
    expect(health, 2);
  });

  // Prova della VM in sottofondo dopo il primo colpo: confirm e
  // primaryTimeout brevi, timer veri.

  test(
    'Prova in sottofondo che fallisce: VM in pausa e Render in risveglio senza altre richieste',
    () async {
      final wake = Completer<http.Response>();
      final asked = <String>[];
      final client = MockClient((r) async {
        asked.add('${r.url.origin}${r.url.path}');
        if (r.url.origin == vm) {
          // Pagina di errore del proxy con 200: per la prova la VM è giù.
          if (r.url.path == '/health') {
            return http.Response('<html>Bad gateway</html>', 200);
          }
          throw http.ClientException('Connection refused');
        }
        if (r.url.path == '/health') return wake.future;
        return http.Response('{"ok":true}', 200);
      });
      final endpoints = ApiEndpoints(
        [vm, render],
        confirm: const Duration(milliseconds: 50),
        primaryTimeout: const Duration(milliseconds: 200),
        wakeTimeout: const Duration(seconds: 5),
        wakeWait: const Duration(milliseconds: 50),
        probeClient: client,
      );
      Future<Object?> ask() =>
          outcome(endpoints.get(client, (b) => Uri.parse('$b/here/search')));

      expect(await ask(), isA<http.ClientException>());
      expect(asked, ['$vm/here/search']);

      // Nessuna richiesta dell'utente: dopo confirm la prova della VM
      // fallisce, la VM va in pausa e Render comincia a svegliarsi.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(asked, ['$vm/here/search', '$vm/health', '$render/health']);

      // Quando l'utente torna Render è sveglio e la VM in pausa: dritto a lui.
      wake.complete(http.Response('{"ok":true}', 200));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      asked.clear();
      expect(await ask(), 200);
      expect(asked, ['$render/here/search']);
    },
  );

  test(
    'Prova in sottofondo che riesce: colpi azzerati e Render mai contattato',
    () async {
      final asked = <String>[];
      final client = MockClient((r) async {
        asked.add('${r.url.origin}${r.url.path}');
        if (r.url.origin == vm && r.url.path == '/health') {
          return http.Response('{"ok":true,"server":"vm"}', 200);
        }
        if (r.url.origin == vm) throw http.ClientException('Connection reset');
        return http.Response('{"ok":true}', 200);
      });
      final endpoints = ApiEndpoints(
        [vm, render],
        confirm: const Duration(milliseconds: 50),
        primaryTimeout: const Duration(milliseconds: 200),
        wakeTimeout: const Duration(seconds: 5),
        probeClient: client,
      );
      Future<Object?> ask() =>
          outcome(endpoints.get(client, (b) => Uri.parse('$b/here/search')));

      expect(await ask(), isA<http.ClientException>());
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(asked, ['$vm/here/search', '$vm/health']);

      // Colpi azzerati: il prossimo errore è di nuovo il primo, niente Render
      // (con il colpo ancora valido sarebbe il secondo e andrebbe a Render).
      expect(await ask(), isA<http.ClientException>());
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(asked, [
        '$vm/here/search',
        '$vm/health',
        '$vm/here/search',
        '$vm/health',
      ]);
      expect(asked.where((a) => a.startsWith(render)), isEmpty);
    },
  );

  test(
    'Utente che torna dopo 2 minuti con la VM giù: trova Render sveglio e la richiesta va lì',
    () async {
      var now = DateTime(2026, 12, 6, 10);
      final asked = <String>[];
      final client = MockClient((r) async {
        asked.add('${r.url.origin}${r.url.path}');
        if (r.url.origin == vm) throw http.ClientException('Connection refused');
        return http.Response('{"ok":true}', 200);
      });
      final endpoints = ApiEndpoints(
        [vm, render],
        confirm: const Duration(milliseconds: 50),
        primaryTimeout: const Duration(milliseconds: 200),
        wakeTimeout: const Duration(seconds: 5),
        clock: () => now,
        probeClient: client,
      );
      Future<Object?> ask() =>
          outcome(endpoints.get(client, (b) => Uri.parse('$b/here/route')));

      // Un'azione, poi l'utente se ne va: prova fallita, Render svegliato.
      expect(await ask(), isA<http.ClientException>());
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(asked, ['$vm/here/route', '$vm/health', '$render/health']);

      // Due minuti dopo (pausa della VM finita) la VM si riprova e sbaglia:
      // è il primo colpo, ma Render è sveglio e la richiesta va lì.
      now = now.add(const Duration(minutes: 2));
      asked.clear();
      expect(await ask(), 200);
      expect(asked, ['$vm/here/route', '$render/here/route']);
    },
  );

  test(
    'Una richiesta partita prima del primo colpo che fallisce tardi non conta',
    () async {
      var now = DateTime(2026, 12, 6, 10);
      final asked = <String>[];
      final slow = Completer<http.Response>();
      var vmCalls = 0;
      var vmUp = false;
      final client = MockClient((r) async {
        asked.add(r.url.origin);
        if (r.url.origin == vm) {
          vmCalls++;
          if (vmCalls == 1) return slow.future;
          if (vmUp) return http.Response('ok', 200);
          throw http.ClientException('Connection refused');
        }
        return http.Response('Riserva in attesa', 503);
      });
      final endpoints = ApiEndpoints([vm, render], clock: () => now, probeClient: client);
      Future<Object?> ask() =>
          outcome(endpoints.get(client, (b) => Uri.parse(b)));

      // A parte alle 10:00 e resta appesa sulla VM.
      final a = ask();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(vmCalls, 1);
      // B parte alle 10:00:01 e fallisce: primo colpo.
      now = now.add(const Duration(seconds: 1));
      expect(await ask(), isA<http.ClientException>());
      // A fallisce alle 10:00:05, dopo i 3 s di conferma: era partita prima
      // del colpo, non conta come secondo.
      now = now.add(const Duration(seconds: 4));
      slow.completeError(http.ClientException('Connection timed out'));
      expect(await a, isA<http.ClientException>());
      expect(asked, [vm, vm], reason: 'Render non provato');

      // La VM non è in pausa: la richiesta dopo va alla VM, che risponde.
      vmUp = true;
      asked.clear();
      expect(await ask(), 200);
      expect(asked, [vm]);
    },
  );

  test('Istanza condivisa per gli indirizzi predefiniti', () {
    expect(
      identical(
        ApiEndpoints.forUrls(kApiUrl, kApiBackupUrl),
        ApiEndpoints.shared,
      ),
      isTrue,
    );
    expect(ApiEndpoints.shared.isEnabled, kApiUrl.isNotEmpty);
    expect(ApiEndpoints.shared.wakeTimeout, ApiEndpoints.defaultWakeTimeout);
    // Altri indirizzi (i test): istanza nuova, senza risveglio.
    final other = ApiEndpoints.forUrls(vm, render);
    expect(identical(other, ApiEndpoints.shared), isFalse);
    expect(identical(other, ApiEndpoints.forUrls(vm, render)), isFalse);
    expect(other.urls, [vm, render]);
    expect(other.wakeTimeout, isNull);
    expect(ApiEndpoints.forUrls('', render).isEnabled, isFalse);
    // Tempi predefiniti: 3 s di conferma, 60 s di pausa e di risveglio,
    // 1,5 s di attesa, 10 minuti di sveglia.
    expect(ApiEndpoints.defaultConfirm, const Duration(seconds: 3));
    expect(ApiEndpoints.defaultPrimaryRetry, const Duration(seconds: 60));
    expect(ApiEndpoints.defaultWakeTimeout, const Duration(seconds: 60));
    expect(ApiEndpoints.defaultWakeWait, const Duration(milliseconds: 1500));
    expect(ApiEndpoints.defaultAwakeFor, const Duration(minutes: 10));
  });
  test('post manda metodo, corpo e intestazioni', () async {
    http.Request? seen;
    final client = MockClient((r) async {
      seen = r;
      return http.Response('{"ok":true}', 200);
    });
    final endpoints = ApiEndpoints([vm, render], probeClient: client);
    final response = await endpoints.post(
      client,
      (b) => Uri.parse('$b/ors/wheelchair'),
      headers: {'Authorization': 'Bearer t', 'Content-Type': 'application/json'},
      body: '{"coordinates":[]}',
    );
    expect(response.statusCode, 200);
    expect(seen!.method, 'POST');
    expect(seen!.url.toString(), '$vm/ors/wheelchair');
    expect(seen!.body, '{"coordinates":[]}');
    expect(seen!.headers['Authorization'], 'Bearer t');
    expect(seen!.headers['Content-Type'], startsWith('application/json'));
  });

  test('post: 502 della VM al secondo colpo va a Render, come get', () async {
    var now = DateTime(2026, 12, 1, 10);
    final asked = <String>[];
    final client = MockClient((r) async {
      asked.add('${r.method} ${r.url.origin}');
      if (r.url.origin == vm) return http.Response('Bad Gateway', 502);
      return http.Response('ok', 200);
    });
    final endpoints = ApiEndpoints([vm, render], clock: () => now, probeClient: client);
    Future<Object?> ask() => outcome(
      endpoints.post(client, (b) => Uri.parse('$b/ors/wheelchair'), body: '{}'),
    );
    expect(await ask(), isA<http.ClientException>());
    expect(asked, ['POST $vm']);
    asked.clear();
    now = now.add(const Duration(seconds: 4));
    expect(await ask(), 200);
    expect(asked, ['POST $vm', 'POST $render']);
    // Poi Render resta il preferito.
    asked.clear();
    expect(await ask(), 200);
    expect(asked, ['POST $render']);
  });

  test('post: i rifiuti veri non passano a Render', () async {
    for (final code in [400, 401, 404, 429, 503]) {
      final asked = <String>[];
      final client = MockClient((r) async {
        asked.add(r.url.origin);
        return http.Response('no', code);
      });
      final endpoints = ApiEndpoints([vm, render], probeClient: client);
      final response = await endpoints.post(client, (b) => Uri.parse(b), body: '{}');
      expect(response.statusCode, code);
      expect(asked, [vm], reason: 'HTTP $code');
    }
  });

  test('post: il 503 della riserva non diventa il server preferito', () async {
    var now = DateTime(2026, 12, 1, 10);
    final asked = <String>[];
    var vmDown = true;
    final client = MockClient((r) async {
      asked.add(r.url.origin);
      if (r.url.origin == vm) {
        return vmDown ? http.Response('x', 502) : http.Response('ok', 200);
      }
      return http.Response('Riserva in attesa', 503);
    });
    final endpoints = ApiEndpoints([vm, render], clock: () => now, probeClient: client);
    Future<Object?> ask() =>
        outcome(endpoints.post(client, (b) => Uri.parse('$b/ors/wheelchair'), body: '{}'));
    await ask();
    now = now.add(const Duration(seconds: 4));
    expect(await ask(), 503);
    expect(endpoints.order, [vm, render], reason: 'nessuna preferenza');
    // La VM è tornata: Render risponde 503 (per lei la VM è su), la pausa
    // finisce e la richiesta dopo riprova subito la VM.
    vmDown = false;
    asked.clear();
    expect(await ask(), 503);
    asked.clear();
    expect(await ask(), 200);
    expect(asked, [vm]);
  });

  test('post: primaryTimeout della chiamata vale solo per quella richiesta', () async {
    var now = DateTime(2026, 12, 1, 10);
    final delay = <String, Duration>{vm: const Duration(milliseconds: 120)};
    final asked = <String>[];
    final client = MockClient((r) async {
      asked.add(r.url.origin);
      final d = delay[r.url.origin];
      if (d != null) await Future<void>.delayed(d);
      return http.Response('ok', 200);
    });
    final endpoints = ApiEndpoints(
      [vm, render],
      primaryTimeout: const Duration(milliseconds: 40),
      clock: () => now,
      probeClient: client,
    );
    // Con il tempo dell'istanza (40 ms) la VM lenta va in tempo scaduto...
    expect(
      await outcome(endpoints.post(client, (b) => Uri.parse(b), body: '{}')),
      isA<TimeoutException>(),
    );
    // ...con 1 s per questa chiamata aspetta e risponde.
    now = now.add(const Duration(minutes: 10));
    final other = ApiEndpoints([vm, render], primaryTimeout: const Duration(milliseconds: 40), clock: () => now, probeClient: client);
    final response = await other.post(
      client,
      (b) => Uri.parse(b),
      body: '{}',
      primaryTimeout: const Duration(seconds: 1),
    );
    expect(response.statusCode, 200);
    expect(other.primaryTimeout, const Duration(milliseconds: 40));
  });

  test('post senza indirizzi: errore subito', () async {
    final client = MockClient((_) async => http.Response('ok', 200));
    await expectLater(
      ApiEndpoints(const <String>[]).post(client, (b) => Uri.parse(b)),
      throwsStateError,
    );
  });
}
