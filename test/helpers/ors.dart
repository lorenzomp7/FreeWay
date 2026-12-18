import 'package:freeway/services/ors_proxy.dart';
import 'package:http/http.dart' as http;

/// Indirizzo e token del server finto nei test di percorso.
const testOrsBase = 'https://api.test';
const testOrsToken = 'token-di-prova';

/// openrouteservice tramite un server finto: le richieste di percorso vanno a
/// `https://api.test/ors/<profilo>` con il [client] del test, con un account
/// (token di prova).
OrsProxy testOrs(http.Client client, {String? token = testOrsToken}) =>
    OrsProxy(
      baseUrl: testOrsBase,
      backupUrl: '',
      client: client,
      token: () async => token,
    );
