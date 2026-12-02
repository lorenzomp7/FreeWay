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
}
