import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/ors_proxy.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const vm = 'https://freeway.vm.example';
const render = 'https://freeway.render.example';
const body = '{"coordinates":[[10.22,45.54],[10.23,45.55]]}';

void main() {
  OrsProxy proxy(
    http.Client client, {
    String baseUrl = vm,
    String? token = 'token-di-prova',
  }) => OrsProxy(
    baseUrl: baseUrl,
    backupUrl: render,
    client: client,
    token: () async => token,
  );

  test('ospite (token null): nessuna richiesta, null', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response('{}', 200);
    });
    final ors = proxy(client, token: null);
    expect(ors.isEnabled, isTrue);
    expect(await ors.available(), isFalse);
    expect(await ors.directions('wheelchair', body), isNull);
    expect(calls, 0);
  });

  test('senza server (baseUrl vuoto): isEnabled false, nessuna richiesta', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response('{}', 200);
    });
    final ors = proxy(client, baseUrl: '');
    expect(ors.isEnabled, isFalse);
    expect(await ors.available(), isFalse);
    expect(await ors.directions('wheelchair', body), isNull);
    expect(calls, 0);
  });

  test('con un account: POST al server con Bearer, JSON e corpo identico', () async {
    http.Request? seen;
    final client = MockClient((r) async {
      seen = r;
      return http.Response('{"type":"FeatureCollection"}', 200);
    });
    final ors = proxy(client);
    expect(await ors.available(), isTrue);
    final response = await ors.directions('wheelchair', body);
    expect(response!.statusCode, 200);
    expect(response.body, '{"type":"FeatureCollection"}');
    expect(seen!.method, 'POST');
    expect(seen!.url.toString(), '$vm/ors/wheelchair');
    expect(seen!.headers['Authorization'], 'Bearer token-di-prova');
    expect(seen!.headers['Content-Type'], startsWith('application/json'));
    expect(seen!.headers['Accept'], contains('application/geo+json'));
    expect(utf8.decode(seen!.bodyBytes), body);
  });

  test('foot-walking', () async {
    http.Request? seen;
    final client = MockClient((r) async {
      seen = r;
      return http.Response('{}', 200);
    });
    await proxy(client).directions('foot-walking', body);
    expect(seen!.url.path, '/ors/foot-walking');
  });

  test('i rifiuti del server tornano così come sono (stato e corpo)', () async {
    final client = MockClient(
      (_) async => http.Response('{"error":{"code":2009}}', 404),
    );
    final response = await proxy(client).directions('wheelchair', body);
    expect(response!.statusCode, 404);
    expect(response.body, contains('2009'));
  });

  test('rete giù su VM e Render: null, nessuna eccezione', () async {
    final client = MockClient((_) async => throw http.ClientException('giù'));
    final ors = proxy(client);
    expect(await ors.directions('wheelchair', body), isNull);
    expect(await ors.directions('wheelchair', body), isNull);
  });

  test('token che lancia: null', () async {
    final client = MockClient((_) async => http.Response('{}', 200));
    final ors = OrsProxy(
      baseUrl: vm,
      backupUrl: render,
      client: client,
      token: () async => throw StateError('no'),
    );
    expect(await ors.available(), isFalse);
    expect(await ors.directions('wheelchair', body), isNull);
  });
}
