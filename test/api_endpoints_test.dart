import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/api_endpoints.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const vm = 'https://freeway.vm.example';
const render = 'https://freeway.render.example';

void main() {
  test('indirizzi predefiniti: VM solo da TRAFFIC_URL, Render di FreeWay', () {
    // l'IP della VM non è scritto nell'app: lo dà il build con TRAFFIC_URL
    expect(kApiUrl, const String.fromEnvironment('TRAFFIC_URL'));
    expect(kApiBackupUrl, startsWith('https://freeway-api'));
    expect(kApiBackupUrl, endsWith('.onrender.com'));
  });

  test('con la VM che risponde Render non si chiama', () async {
    final asked = <String>[];
    final endpoints = ApiEndpoints([vm, render]);
    final client = MockClient((r) async {
      asked.add(r.url.origin);
      return http.Response('ok', 200);
    });
    final response = await endpoints.get(client, (b) => Uri.parse('$b/health'));
    expect(response.statusCode, 200);
    expect(asked, [vm]);
  });

  test('VM giù: la stessa richiesta va a Render, che resta per 5 minuti', () async {
    var now = DateTime(2026, 12, 1, 10);
    final asked = <String>[];
    var vmDown = true;
    final endpoints = ApiEndpoints([vm, render], clock: () => now);
    final client = MockClient((r) async {
      asked.add(r.url.origin);
      if (r.url.origin == vm && vmDown) return http.Response('Bad Gateway', 502);
      return http.Response('ok', 200);
    });
    Future<int> ask() async =>
        (await endpoints.get(client, (b) => Uri.parse('$b/here/route'))).statusCode;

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
  });

  test('errore di rete o tempo scaduto: si prova Render', () async {
    final asked = <String>[];
    final endpoints = ApiEndpoints(
      [vm, render],
      primaryTimeout: const Duration(milliseconds: 50),
    );
    final client = MockClient((r) async {
      asked.add(r.url.origin);
      if (r.url.origin == vm) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      return http.Response('ok', 200);
    });
    expect(
      (await endpoints.get(client, (b) => Uri.parse(b))).statusCode,
      200,
    );
    expect(asked, [vm, render]);

    final refused = ApiEndpoints([vm, render]);
    final failing = MockClient((r) async {
      if (r.url.origin == vm) throw http.ClientException('Connection refused');
      return http.Response('ok', 200);
    });
    expect((await refused.get(failing, (b) => Uri.parse(b))).statusCode, 200);
  });

  test('rifiuti veri (accesso, tetti) non passano a Render', () async {
    for (final code in [400, 401, 403, 429, 503]) {
      final asked = <String>[];
      final endpoints = ApiEndpoints([vm, render]);
      final client = MockClient((r) async {
        asked.add(r.url.origin);
        return http.Response('no', code);
      });
      final response = await endpoints.get(client, (b) => Uri.parse(b));
      expect(response.statusCode, code);
      expect(asked, [vm], reason: 'HTTP $code');
    }
  });

  test('nessuno risponde: errore; senza indirizzi: spento', () async {
    final endpoints = ApiEndpoints([vm, render]);
    final client = MockClient((_) async => throw http.ClientException('giù'));
    await expectLater(
      endpoints.get(client, (b) => Uri.parse(b)),
      throwsA(isA<http.ClientException>()),
    );
    expect(ApiEndpoints(['', '']).isEnabled, isFalse);
    final both500 = MockClient((_) async => http.Response('x', 500));
    expect(
      (await ApiEndpoints([vm, render]).get(both500, (b) => Uri.parse(b)))
          .statusCode,
      500,
    );
  });

  test('Render che risponde 503 non diventa il server preferito', () async {
    final asked = <String>[];
    // Senza pausa della VM: si vede che la richiesta dopo riparte dalla VM.
    final endpoints = ApiEndpoints([vm, render], primaryRetry: Duration.zero);
    final client = MockClient((r) async {
      asked.add(r.url.origin);
      if (r.url.origin == vm) return http.Response('Bad Gateway', 502);
      return http.Response('Riserva in attesa', 503);
    });
    Future<int> ask() async =>
        (await endpoints.get(client, (b) => Uri.parse(b))).statusCode;

    expect(await ask(), 503);
    expect(asked, [vm, render]);
    expect(endpoints.order, [vm, render]);
    asked.clear();
    expect(await ask(), 503);
    expect(asked, [vm, render], reason: 'nessuna preferenza per Render');
  });

  test(
    'VM appena fallita: per 60 s si va dritti alla riserva, poi si riprova la VM',
    () async {
      var now = DateTime(2026, 12, 6, 10);
      final asked = <String>[];
      var vmDown = true;
      final endpoints = ApiEndpoints([vm, render], clock: () => now);
      // Render risponde 503 (staffetta in attesa): nessuna preferenza, così
      // si vede solo la pausa della VM.
      final client = MockClient((r) async {
        asked.add(r.url.origin);
        if (r.url.origin == vm) {
          if (vmDown) throw http.ClientException('Connection refused');
          return http.Response('ok', 200);
        }
        return http.Response('Riserva in attesa', 503);
      });
      Future<int> ask() async =>
          (await endpoints.get(client, (b) => Uri.parse(b))).statusCode;

      expect(await ask(), 503);
      expect(asked, [vm, render]);

      // Nei 60 s dopo la VM non si prova.
      asked.clear();
      now = now.add(const Duration(seconds: 59));
      vmDown = false;
      expect(await ask(), 503);
      expect(asked, [render]);

      // Poi si riprova e, se risponde, si torna lì.
      asked.clear();
      now = now.add(const Duration(seconds: 2));
      expect(await ask(), 200);
      expect(asked, [vm]);

      // Anche un 502 della VM la mette in pausa.
      asked.clear();
      final bad = MockClient((r) async {
        asked.add(r.url.origin);
        return http.Response('Bad Gateway', r.url.origin == vm ? 502 : 503);
      });
      expect((await endpoints.get(bad, (b) => Uri.parse(b))).statusCode, 503);
      now = now.add(const Duration(seconds: 30));
      expect((await endpoints.get(bad, (b) => Uri.parse(b))).statusCode, 503);
      expect(asked, [vm, render, render]);
    },
  );

  test('Senza riserve utilizzabili l\'errore arriva subito', () async {
    var now = DateTime(2026, 12, 6, 10);
    var calls = 0;
    final endpoints = ApiEndpoints([vm], clock: () => now);
    final client = MockClient((_) async {
      calls++;
      throw http.ClientException('Connection refused');
    });
    await expectLater(
      endpoints.get(client, (b) => Uri.parse(b)),
      throwsA(isA<http.ClientException>()),
    );
    expect(calls, 1);
    // VM in pausa e nessuna riserva: errore senza nessuna richiesta.
    now = now.add(const Duration(seconds: 10));
    await expectLater(
      endpoints.get(client, (b) => Uri.parse(b)),
      throwsA(isA<StateError>()),
    );
    expect(calls, 1);
    // Finita la pausa si riprova.
    now = now.add(const Duration(seconds: 60));
    await expectLater(
      endpoints.get(client, (b) => Uri.parse(b)),
      throwsA(isA<http.ClientException>()),
    );
    expect(calls, 2);
  });

  test('Con la VM che risponde Render non si sveglia mai', () async {
    final asked = <String>[];
    final endpoints = ApiEndpoints(
      [vm, render],
      wakeTimeout: const Duration(seconds: 5),
    );
    final client = MockClient((r) async {
      asked.add('${r.url.origin}${r.url.path}');
      return http.Response('ok', 200);
    });
    for (var i = 0; i < 3; i++) {
      await endpoints.get(client, (b) => Uri.parse('$b/here/route'));
    }
    expect(asked, List.filled(3, '$vm/here/route'));
  });

  test(
    'Render forse addormentato: risveglio in sottofondo, la richiesta lo salta subito',
    () async {
      final wake = Completer<http.Response>();
      final asked = <String>[];
      final endpoints = ApiEndpoints(
        [vm, render],
        wakeTimeout: const Duration(seconds: 5),
        wakeWait: const Duration(milliseconds: 50),
      );
      final client = MockClient((r) async {
        asked.add('${r.url.origin}${r.url.path}');
        if (r.url.origin == vm) throw http.ClientException('Connection refused');
        if (r.url.path == '/health') return wake.future;
        return http.Response('ok', 200);
      });

      final watch = Stopwatch()..start();
      await expectLater(
        endpoints.get(client, (b) => Uri.parse('$b/here/route')),
        throwsA(isA<http.ClientException>()),
      );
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
      final response = await endpoints.get(
        client,
        (b) => Uri.parse('$b/here/route'),
      );
      expect(response.statusCode, 200);
      expect(asked, ['$render/here/route']);
    },
  );

  test(
    'Render già sveglio: il risveglio risponde entro l\'attesa e la stessa richiesta passa',
    () async {
      final asked = <String>[];
      final endpoints = ApiEndpoints(
        [vm, render],
        wakeTimeout: const Duration(seconds: 5),
      );
      final client = MockClient((r) async {
        asked.add('${r.url.origin}${r.url.path}');
        if (r.url.origin == vm) return http.Response('Bad Gateway', 502);
        return http.Response('{"ok":true}', 200);
      });
      final response = await endpoints.get(
        client,
        (b) => Uri.parse('$b/here/route'),
      );
      expect(response.statusCode, 200);
      expect(asked, [
        '$vm/here/route',
        '$render/health',
        '$render/here/route',
      ]);
    },
  );

  test('Un solo risveglio alla volta', () async {
    final wake = Completer<http.Response>();
    var health = 0;
    var served = 0;
    final endpoints = ApiEndpoints(
      [vm, render],
      wakeTimeout: const Duration(seconds: 5),
      wakeWait: const Duration(milliseconds: 300),
    );
    final client = MockClient((r) async {
      if (r.url.origin == vm) throw http.ClientException('Connection refused');
      if (r.url.path == '/health') {
        health++;
        return wake.future;
      }
      served++;
      return http.Response('ok', 200);
    });
    Future<Object?> ask() => endpoints
        .get(client, (b) => Uri.parse('$b/here/search'))
        .then<Object?>((r) => r.statusCode, onError: (Object e) => e);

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
    var health = 0;
    var renderAwake = false;
    final endpoints = ApiEndpoints(
      [vm, render],
      wakeTimeout: const Duration(seconds: 5),
      wakeWait: const Duration(milliseconds: 200),
    );
    final client = MockClient((r) async {
      if (r.url.origin == vm) throw http.ClientException('Connection refused');
      if (r.url.path == '/health') {
        health++;
        if (!renderAwake) throw http.ClientException('Connection reset');
      }
      return http.Response('{"ok":true}', 200);
    });
    Future<Object?> ask() => endpoints
        .get(client, (b) => Uri.parse('$b/here/search'))
        .then<Object?>((r) => r.statusCode, onError: (Object e) => e);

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
    final endpoints = ApiEndpoints(
      [vm, render],
      wakeTimeout: const Duration(seconds: 5),
      clock: () => now,
    );
    final client = MockClient((r) async {
      if (r.url.origin == vm) throw http.ClientException('Connection refused');
      if (r.url.path == '/health') health++;
      return http.Response('{"ok":true}', 200);
    });
    Future<int> ask() async => (await endpoints.get(
      client,
      (b) => Uri.parse('$b/here/search'),
    )).statusCode;

    expect(await ask(), 200);
    expect(health, 1);
    now = now.add(const Duration(minutes: 9));
    expect(await ask(), 200);
    expect(health, 1, reason: 'ancora sveglio: nessun risveglio');
    // La risposta dei 9 minuti ha rinnovato la sveglia fino ai 19.
    now = now.add(const Duration(minutes: 9));
    expect(await ask(), 200);
    expect(health, 1);
    // 11 minuti senza risposte: forse addormentato, di nuovo il risveglio.
    now = now.add(const Duration(minutes: 11));
    expect(await ask(), 200);
    expect(health, 2);
  });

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
    // Altri indirizzi (i test): istanza nuova, senza risveglio, come prima.
    final other = ApiEndpoints.forUrls(vm, render);
    expect(identical(other, ApiEndpoints.shared), isFalse);
    expect(identical(other, ApiEndpoints.forUrls(vm, render)), isFalse);
    expect(other.urls, [vm, render]);
    expect(other.wakeTimeout, isNull);
    expect(ApiEndpoints.forUrls('', render).isEnabled, isFalse);
    // Tempi predefiniti: 60 s di pausa e di risveglio, 1,5 s di attesa,
    // 10 minuti di sveglia.
    expect(ApiEndpoints.defaultPrimaryRetry, const Duration(seconds: 60));
    expect(ApiEndpoints.defaultWakeTimeout, const Duration(seconds: 60));
    expect(ApiEndpoints.defaultWakeWait, const Duration(milliseconds: 1500));
    expect(ApiEndpoints.defaultAwakeFor, const Duration(minutes: 10));
  });
}
