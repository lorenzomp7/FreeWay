import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/photo_api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const vm = 'https://vm.example';

/// Foto di prova: pochi byte, nessuna foto vera.
final bytes = Uint8List.fromList([0xFF, 0xD8, 1, 2, 3, 0xFF, 0xD9]);

http.Response text(String body, int status) =>
    http.Response.bytes(utf8.encode(body), status);

PhotoApi api(
  MockClientHandler handler, {
  Future<String?> Function()? token,
  String baseUrl = vm,
}) => PhotoApi(
  baseUrl: baseUrl,
  client: MockClient(handler),
  token: token ?? () async => 'gettone',
);

void main() {
  group('upload', () {
    test('manda la foto alla VM con il token e il tipo JPEG', () async {
      late http.BaseRequest seen;
      late Uint8List sentBody;
      final photos = api((request) async {
        seen = request;
        sentBody = request.bodyBytes;
        return http.Response('{}', 201);
      });
      expect(await photos.upload('abc123', bytes), isNull);
      expect(seen.method, 'POST');
      expect(seen.url, Uri.parse('$vm/api/foto/abc123'));
      expect(seen.headers['Authorization'], 'Bearer gettone');
      expect(seen.headers['Content-Type'], 'image/jpeg');
      expect(sentBody, bytes);
    });

    test('con 429 il motivo è il testo del server', () async {
      final photos = api(
        (_) async => text('Hai già inviato 10 foto oggi: riprova domani', 429),
      );
      expect(
        await photos.upload('abc', bytes),
        'Hai già inviato 10 foto oggi: riprova domani',
      );
    });

    test('con 503 senza testo il motivo è «foto non disponibili ora»', () async {
      final photos = api((_) async => text('', 503));
      expect(await photos.upload('abc', bytes), 'foto non disponibili ora');
      final withText = api((_) async => text('Spazio per le foto esaurito', 503));
      expect(await withText.upload('abc', bytes), 'Spazio per le foto esaurito');
    });

    test('senza token non parte nessuna richiesta', () async {
      var requests = 0;
      final photos = api((_) async {
        requests++;
        return http.Response('', 201);
      }, token: () async => null);
      expect(await photos.upload('abc', bytes), isNotNull);
      expect(requests, 0);
    });

    test('senza indirizzo del server non parte nessuna richiesta', () async {
      var requests = 0;
      final photos = api((_) async {
        requests++;
        return http.Response('', 201);
      }, baseUrl: '');
      expect(await photos.upload('abc', bytes), 'foto non disponibili ora');
      expect(requests, 0);
    });

    test('solo la VM: mai la riserva, anche se risponde 500', () async {
      final hosts = <String>[];
      final photos = api((request) async {
        hosts.add(request.url.host);
        return text('', 500);
      });
      expect(await photos.upload('abc', bytes), isNotNull);
      expect(hosts, ['vm.example']);
    });

    test('un errore di rete dà un motivo, non un\'eccezione', () async {
      final photos = api((_) async => throw http.ClientException('rete'));
      expect(await photos.upload('abc', bytes), isNotNull);
    });
  });

  group('download', () {
    test('legge la foto con il token, se c\'è', () async {
      late http.BaseRequest seen;
      final photos = api((request) async {
        seen = request;
        return http.Response.bytes(bytes, 200);
      });
      expect(await photos.download('abc'), bytes);
      expect(seen.method, 'GET');
      expect(seen.url, Uri.parse('$vm/api/foto/abc'));
      expect(seen.headers['Authorization'], 'Bearer gettone');
    });

    test('senza token la richiesta parte senza Authorization', () async {
      late http.BaseRequest seen;
      final photos = api((request) async {
        seen = request;
        return http.Response.bytes(bytes, 200);
      }, token: () async => null);
      expect(await photos.download('abc'), bytes);
      expect(seen.headers.containsKey('Authorization'), isFalse);
    });

    test('solo la VM: mai la riserva, anche se risponde 500', () async {
      final hosts = <String>[];
      final photos = api((request) async {
        hosts.add(request.url.host);
        return text('', 500);
      });
      expect(await photos.download('abc'), isNull);
      expect(hosts, ['vm.example']);
    });

    test('senza indirizzo del server non parte nessuna richiesta', () async {
      var requests = 0;
      final photos = api((_) async {
        requests++;
        return http.Response.bytes(bytes, 200);
      }, baseUrl: '');
      expect(await photos.download('abc'), isNull);
      expect(requests, 0);
    });

    test('503, 404 o errore di rete danno null', () async {
      expect(await api((_) async => text('', 503)).download('abc'), isNull);
      expect(await api((_) async => text('', 404)).download('abc'), isNull);
      expect(
        await api((_) async => throw http.ClientException('rete')).download('abc'),
        isNull,
      );
    });
  });

  group('delete', () {
    test('cancella il file sulla VM con il token', () async {
      late http.BaseRequest seen;
      final photos = api((request) async {
        seen = request;
        return http.Response('', 204);
      });
      expect(await photos.delete('abc'), isTrue);
      expect(seen.method, 'DELETE');
      expect(seen.url, Uri.parse('$vm/api/foto/abc'));
      expect(seen.headers['Authorization'], 'Bearer gettone');
    });

    test('foto ancora in uso o server non raggiungibile: false', () async {
      expect(await api((_) async => text('', 409)).delete('abc'), isFalse);
      expect(await api((_) async => text('', 503)).delete('abc'), isFalse);
      expect(
        await api((_) async => throw http.ClientException('rete')).delete('abc'),
        isFalse,
      );
    });

    test('senza token non parte nessuna richiesta', () async {
      var requests = 0;
      final photos = api((_) async {
        requests++;
        return http.Response('', 204);
      }, token: () async => null);
      expect(await photos.delete('abc'), isFalse);
      expect(requests, 0);
    });
  });
}
