// Casi limite del percorso POST /ors (QA, voce 105): node --test tools/traffic-worker/ors-casi-limite.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';

import { resetKeyCache } from './auth.mjs';
import { Contatori } from './limits.mjs';
import { PROJECT, jwksResponse, token } from './test-tokens.mjs';
import worker from './worker.mjs';

const KEY = 'chiave-ors-segreta';
const BODY = JSON.stringify({ coordinates: [[10.22, 45.54], [10.23, 45.55]] });
const REPLY = '{"type":"FeatureCollection","features":[]}';

function contatori() {
  const data = new Map();
  const storage = {
    async get(k) { return data.get(k); },
    async put(k, v) {
      if (typeof k === 'object') for (const [a, b] of Object.entries(k)) data.set(a, b);
      else data.set(k, v);
    },
    async list({ prefix }) { return new Map([...data].filter(([k]) => k.startsWith(prefix))); },
    async delete(keys) { for (const k of [].concat(keys)) data.delete(k); },
  };
  const object = new Contatori({ storage });
  return { data, idFromName: (n) => n, get: () => ({ fetch: (u, i) => object.fetch(new Request(u, i)) }) };
}

function env(extra = {}) {
  return {
    ORS_API_KEY: KEY,
    ALLOWED_ORIGINS: 'https://lorenzomp7.github.io',
    FIREBASE_PROJECT_ID: PROJECT,
    CONTATORI: contatori(),
    ...extra,
  };
}

function fakeOrs(calls, reply = () => new Response(REPLY, { status: 200 })) {
  globalThis.fetch = async (url, init = {}) => {
    const keys = jwksResponse(url);
    if (keys) return keys;
    calls.push({ url: String(url), body: init.body, headers: init.headers });
    return reply();
  };
}

const post = (path, e, auth, body = BODY, method = 'POST') =>
  worker.fetch(
    new Request(`https://api.example${path}`, {
      method,
      headers: {
        Origin: 'https://lorenzomp7.github.io',
        'Content-Type': 'application/json',
        ...(auth ? { Authorization: `Bearer ${auth}` } : {}),
      },
      body: method === 'GET' ? undefined : body,
    }),
    e,
    {},
  );

test('ORS: token scaduto, di un altro progetto o con alg none: 401, nessuna chiamata, nessun conteggio', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const e = env();
  const now = Math.floor(Date.now() / 1000);
  for (const bad of [
    await token({ exp: now - 5 }),
    await token({ aud: 'altro-progetto' }),
    await token({ sub: '' }),
    await token({}, { header: { alg: 'none' } }),
    await token({}, { header: { kid: 'chiave-sconosciuta' } }),
  ]) {
    assert.equal((await post('/ors/wheelchair', e, bad)).status, 401);
  }
  assert.equal(calls.length, 0);
  assert.equal(e.CONTATORI.data.size, 0);
});

test('ORS: percorsi strani non ammessi (barra finale, segmenti in più, maiuscole, /ors senza profilo) sono 400, mai 404', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const e = env();
  const auth = await token();
  for (const path of [
    '/ors',
    '/ors/',
    '/ors/wheelchair/',
    '/ors/wheelchair/extra',
    '/ors/Wheelchair',
    '/ors/driving-car',
    '/ors/wheelchair%2Fgeojson',
    '/ors/..%2Fhealth',
  ]) {
    const r = await post(path, e, auth);
    assert.equal(r.status, 400, path);
  }
  assert.equal(calls.length, 0);
});

test('POST su indirizzi che non sono /ors: 405 e nessuna chiamata', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const e = env();
  const auth = await token();
  for (const path of ['/', '/here/route', '/here/search', '/here/transit']) {
    assert.equal((await post(path, e, auth)).status, 405, path);
  }
  for (const method of ['PUT', 'DELETE', 'PATCH']) {
    assert.equal((await post('/ors/wheelchair', e, auth, BODY, method)).status, 405, method);
  }
  assert.equal(calls.length, 0);
});

test('ORS: coordinate non valide (1e999, null, stringhe numeriche, oggetti) e altezza/quota extra → 400', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const e = env();
  const auth = await token();
  for (const raw of [
    '{"coordinates":[[10.2,45.5],[1e999,45.5]]}',
    '{"coordinates":[[10.2,45.5],[-1e999,45.5]]}',
    '{"coordinates":[[10.2,45.5],null]}',
    '{"coordinates":[[10.2,45.5],["10.3","45.6"]]}',
    '{"coordinates":[[10.2,45.5],{"lng":10.3,"lat":45.6}]}',
    '{"coordinates":[[10.2,45.5],[10.3,45.6,12]]}',
    '{"coordinates":{"0":[10.2,45.5],"1":[10.3,45.6],"length":2}}',
    '{"coordinates":[]}',
    '',
  ]) {
    assert.equal((await post('/ors/wheelchair', e, auth, raw)).status, 400, raw);
  }
  assert.equal(calls.length, 0);
  assert.equal(e.CONTATORI.data.size, 0);
});

test('ORS: una risposta 3xx di openrouteservice diventa 503 (non si seguono né si passano i reindirizzamenti)', async () => {
  resetKeyCache();
  const auth = await token();
  for (const status of [301, 302, 307]) {
    fakeOrs([], () => new Response('spostato', { status, headers: { Location: `https://altro.example/?k=${KEY}` } }));
    const r = await post('/ors/wheelchair', env(), auth);
    assert.equal(r.status, 503, String(status));
    assert.equal(r.headers.get('location'), null);
  }
});

test('ORS: 4xx veri diversi da 401/403/429 passano invariati (408, 413, 422), con la loro intestazione di contenuto', async () => {
  resetKeyCache();
  const auth = await token();
  for (const status of [400, 404, 408, 413, 422]) {
    fakeOrs([], () => new Response('{"error":{"code":2099}}', { status, headers: { 'Content-Type': 'application/json' } }));
    const r = await post('/ors/wheelchair', env(), auth);
    assert.equal(r.status, status);
    assert.equal(await r.text(), '{"error":{"code":2099}}');
  }
});

test('ORS: risposta 200 senza Content-Type e corpo vuoto non rompe il server', async () => {
  resetKeyCache();
  fakeOrs([], () => new Response(null, { status: 200 }));
  const r = await post('/ors/wheelchair', env(), await token());
  assert.equal(r.status, 200);
  assert.equal(await r.text(), '');
});

test('ORS: due richieste uguali chiamano due volte openrouteservice (nessuna memoria delle risposte)', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const e = env();
  const auth = await token();
  await post('/ors/wheelchair', e, auth);
  await post('/ors/wheelchair', e, auth);
  assert.equal(calls.length, 2);
});

test('ORS: il tetto giornaliero regge con richieste in parallelo e conta persone diverse a parte', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const e = env({ LIMITE_UTENTE_GIORNO_ORS: '3', LIMITE_MESE_ORS: '1000' });
  const a = await token({ sub: 'utente-a' });
  const b = await token({ sub: 'utente-b' });
  const results = await Promise.all(Array.from({ length: 10 }, () => post('/ors/wheelchair', e, a)));
  const ok = results.filter((r) => r.status === 200).length;
  const limited = results.filter((r) => r.status === 429).length;
  assert.equal(ok, 3);
  assert.equal(limited, 7);
  assert.equal(calls.length, 3, 'oltre il tetto openrouteservice non si chiama');
  // Un'altra persona ha il suo tetto.
  assert.equal((await post('/ors/foot-walking', e, b)).status, 200);
});

test('ORS: il tetto mensile regge con richieste in parallelo da persone diverse', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const e = env({ LIMITE_MESE_ORS: '4', LIMITE_UTENTE_GIORNO_ORS: '100' });
  const tokens = await Promise.all(Array.from({ length: 8 }, (_, i) => token({ sub: `utente-${i}` })));
  const results = await Promise.all(tokens.map((t) => post('/ors/wheelchair', e, t)));
  assert.equal(results.filter((r) => r.status === 200).length, 4);
  assert.equal(results.filter((r) => r.status === 503).length, 4);
  assert.equal(calls.length, 4);
});

test('ORS: il corpo inoltrato è quello originale, con la chiave solo nell\'intestazione Authorization', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const spaced = '{ "coordinates" : [ [10.22,45.54] , [10.23,45.55] ], "unità": "è" }';
  const r = await post('/ors/wheelchair', env(), await token(), spaced);
  assert.equal(r.status, 200);
  assert.equal(calls[0].body, spaced);
  assert.equal(calls[0].headers.Authorization, KEY);
  assert.ok(!calls[0].body.includes(KEY));
  assert.ok(!calls[0].url.includes(KEY));
  assert.ok(![...r.headers.values()].some((v) => v.includes(KEY)));
});

test('ORS: la risposta a un sito non ammesso non tocca openrouteservice neanche con token valido', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const r = await worker.fetch(
    new Request('https://api.example/ors/wheelchair', {
      method: 'POST',
      headers: { Origin: 'https://sito-cattivo.example', Authorization: `Bearer ${await token()}`, 'Content-Type': 'application/json' },
      body: BODY,
    }),
    env(),
    {},
  );
  assert.equal(r.status, 403);
  assert.equal(calls.length, 0);
});
