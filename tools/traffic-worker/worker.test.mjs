// Test del Worker del traffico: node --test tools/traffic-worker/worker.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';

import { resetKeyCache } from './auth.mjs';
import { encodeFlexible } from './here.mjs';
import { Contatori, DEFAULTS, limitsFrom } from './limits.mjs';
import { PROJECT, jwksResponse, token } from './test-tokens.mjs';
import worker, { MAX_POINTS, allowedOrigin, distanceToLine, parseOrsBody, parsePoints, summarize } from './worker.mjs';

const ORIGINS = 'https://lorenzomp7.github.io, http://localhost:8080';
const tomtom = {
  flowSegmentData: {
    frc: 'FRC2',
    currentSpeed: 18,
    freeFlowSpeed: 50,
    confidence: 0.95,
    roadClosure: false,
    coordinates: {
      coordinate: [
        { latitude: 45.5400, longitude: 10.2190 },
        { latitude: 45.5400, longitude: 10.2210 },
      ],
    },
  },
};

test('legge i punti, scarta quelli non validi e ne tiene al massimo 18', () => {
  assert.deepEqual(parsePoints('45.54,10.22|x,1|95,10|45.123456,10.987654'), [
    { lat: 45.54, lon: 10.22 },
    { lat: 45.12346, lon: 10.98765 },
  ]);
  const many = Array.from({ length: 30 }, () => '45.5,10.2').join('|');
  assert.equal(parsePoints(many).length, MAX_POINTS);
  assert.deepEqual(parsePoints(null), []);
});

test('misura la distanza dalla strada', () => {
  const coords = tomtom.flowSegmentData.coordinates.coordinate;
  assert.ok(distanceToLine(45.5400, 10.2200, coords) < 1);
  // Circa 11 m più a nord.
  const d = distanceToLine(45.5401, 10.2200, coords);
  assert.ok(d > 10 && d < 12, `distanza ${d}`);
  assert.equal(distanceToLine(45.54, 10.22, []), Infinity);
});

test('riduce la risposta di TomTom', () => {
  assert.deepEqual(summarize(45.54, 10.22, tomtom), {
    lat: 45.54,
    lon: 10.22,
    frc: 2,
    currentSpeed: 18,
    freeFlowSpeed: 50,
    confidence: 0.95,
    roadClosure: false,
    distance: 0,
  });
  assert.equal(summarize(45.54, 10.22, {}), null);
});

test('accetta solo i siti ammessi', () => {
  assert.equal(allowedOrigin('https://lorenzomp7.github.io', ORIGINS), 'https://lorenzomp7.github.io');
  assert.equal(allowedOrigin('https://altro.example', ORIGINS), null);
  assert.equal(allowedOrigin(null, ORIGINS), null);
});

function memoryStorage() {
  const data = new Map();
  return {
    data,
    async get(key) {
      return data.get(key);
    },
    async put(key, value) {
      if (typeof key === 'object') for (const [k, v] of Object.entries(key)) data.set(k, v);
      else data.set(key, value);
    },
    async list({ prefix }) {
      return new Map([...data].filter(([k]) => k.startsWith(prefix)));
    },
    async delete(keys) {
      for (const k of [].concat(keys)) data.delete(k);
    },
  };
}

/** Contatori in memoria, come li dà server.mjs. */
function contatori() {
  const object = new Contatori({ storage: memoryStorage() });
  return {
    object,
    idFromName: (name) => name,
    get: () => ({ fetch: (url, init) => object.fetch(new Request(url, init)) }),
  };
}

function baseEnv(extra = {}) {
  return {
    TOMTOM_KEY: 'chiave-segreta',
    HERE_API_KEY: 'chiave-here-segreta',
    ALLOWED_ORIGINS: ORIGINS,
    FIREBASE_PROJECT_ID: PROJECT,
    CONTATORI: contatori(),
    ...extra,
  };
}

async function ask(path, env, { auth, origin = 'https://lorenzomp7.github.io', method = 'GET', body } = {}) {
  const headers = { Origin: origin };
  if (auth) headers.Authorization = `Bearer ${auth}`;
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  return worker.fetch(
    new Request(`https://traffico.example.workers.dev${path}`, { method, headers, body }),
    env,
    {},
  );
}

/** fetch finto: chiavi di Google, TomTom e HERE; segna gli indirizzi chiesti. */
function fakeFetch(asked, hereBody = {}) {
  globalThis.fetch = async (url) => {
    const keys = jwksResponse(url);
    if (keys) return keys;
    asked.push(String(url));
    if (String(url).startsWith('https://api.tomtom.com/')) {
      return new Response(JSON.stringify(tomtom), { status: 200 });
    }
    return new Response(JSON.stringify(hereBody), { status: 200 });
  };
}

test('risponde all\'app con un account, senza mai mostrare la chiave', async () => {
  resetKeyCache();
  const asked = [];
  fakeFetch(asked);
  const env = baseEnv();
  const response = await ask('/?points=45.54,10.22|45.55,10.23', env, { auth: await token() });
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('Access-Control-Allow-Origin'), 'https://lorenzomp7.github.io');
  assert.equal(response.headers.get('Access-Control-Allow-Headers'), 'Authorization, Content-Type');
  const body = await response.text();
  assert.ok(!body.includes('chiave-segreta'));
  assert.equal(JSON.parse(body).points.length, 2);
  assert.equal(asked.length, 2);
  assert.ok(asked[0].startsWith('https://api.tomtom.com/traffic/services/4/flowSegmentData/'));

  const stranger = await ask('/?points=45.54,10.22', env, { auth: await token(), origin: 'https://altro.example' });
  assert.equal(stranger.status, 403);

  const noKey = await ask('/?points=45.54,10.22', baseEnv({ TOMTOM_KEY: undefined }), { auth: await token() });
  assert.equal(noKey.status, 503);

  // L'app Android non manda Origin: con un account passa, senza no.
  const android = (auth) =>
    worker.fetch(
      new Request('https://api.example/?points=45.54,10.22', { headers: auth ? { Authorization: `Bearer ${auth}` } : {} }),
      env,
      {},
    );
  const app = await android(await token());
  assert.equal(app.status, 200);
  assert.equal(app.headers.get('Access-Control-Allow-Origin'), null);
  assert.equal((await android(null)).status, 401);
});

test('senza account non risponde e non chiama nessun servizio', async () => {
  resetKeyCache();
  const asked = [];
  fakeFetch(asked);
  const env = baseEnv();
  // Ospite senza account: nessun token.
  assert.equal((await ask('/?points=45.54,10.22', env)).status, 401);
  assert.equal((await ask('/here/route?origin=45.54,10.22&destination=45.55,10.23', env)).status, 401);
  // Vecchio account anonimo.
  const anonymous = await token({ firebase: { sign_in_provider: 'anonymous' } });
  assert.equal((await ask('/?points=45.54,10.22', env, { auth: anonymous })).status, 403);
  // Firmato con un'altra chiave, scaduto, di un altro progetto, senza utente.
  for (const bad of [
    await token({}, { wrongKey: true }),
    await token({ exp: Math.floor(Date.now() / 1000) - 5 }),
    await token({ aud: 'altro-progetto' }),
    await token({ iss: 'https://securetoken.google.com/altro-progetto' }),
    await token({ sub: '' }),
    await token({}, { header: { kid: 'chiave-sconosciuta' } }),
    await token({}, { header: { alg: 'none' } }),
    'non.un.token',
  ]) {
    assert.equal((await ask('/?points=45.54,10.22', env, { auth: bad })).status, 401);
  }
  assert.equal(asked.length, 0);
  // Il preflight CORS non ha token e passa.
  assert.equal((await ask('/', env, { method: 'OPTIONS' })).status, 204);
});

test('HERE: chiede il percorso a piedi e restituisce punti e scale', async () => {
  resetKeyCache();
  const asked = [];
  const polyline = encodeFlexible([[45.54, 10.22], [45.5405, 10.2205], [45.541, 10.221]]);
  fakeFetch(asked, {
    routes: [{ sections: [{
      polyline,
      summary: { length: 150, duration: 120 },
      spans: [{ offset: 0, walkAttributes: [] }, { offset: 1, walkAttributes: ['stairs'] }],
      actions: [{ action: 'depart', instruction: 'Parti', offset: 0 }, { action: 'arrive', offset: 2 }],
    }] }],
  });
  const env = baseEnv();
  const response = await ask('/here/route?origin=45.54,10.22&destination=45.541,10.221&via=45.5405,10.2205', env, {
    auth: await token(),
  });
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.deepEqual(body.routes[0].stairs, [[1, 2]]);
  assert.equal(body.routes[0].points.length, 3);
  assert.equal(asked.length, 1);
  const url = new URL(asked[0]);
  assert.equal(url.origin + url.pathname, 'https://router.hereapi.com/v8/routes');
  assert.equal(url.searchParams.get('transportMode'), 'pedestrian');
  assert.equal(url.searchParams.get('via'), '45.5405,10.2205');
  assert.equal(url.searchParams.get('spans'), 'walkAttributes');
  assert.ok(!JSON.stringify(body).includes('chiave-here-segreta'));

  assert.equal((await ask('/here/route?origin=45.54,10.22', env, { auth: await token() })).status, 400);
  assert.equal((await ask('/here/altro', env, { auth: await token() })).status, 404);
});

test('HERE: ogni persona ha un tetto al giorno per servizio', async () => {
  resetKeyCache();
  const asked = [];
  fakeFetch(asked, { results: [] });
  const env = baseEnv({ LIMITE_UTENTE_GIORNO: '2' });
  const mine = await token({ sub: 'una-persona' });
  const path = (i) => `/here/incidents?bbox=10.2${i},45.5,10.23,45.55`;
  assert.equal((await ask(path(0), env, { auth: mine })).status, 200);
  assert.equal((await ask(path(1), env, { auth: mine })).status, 200);
  const third = await ask(path(2), env, { auth: mine });
  assert.equal(third.status, 429);
  assert.equal(asked.length, 2);
  // Un'altra persona ha il suo conteggio.
  assert.equal((await ask(path(2), env, { auth: await token({ sub: 'altra' }) })).status, 200);
  // Un altro servizio ha il suo conteggio.
  fakeFetch(asked, { items: [] });
  assert.equal((await ask('/here/search?q=via%20roma&at=45.54,10.22', env, { auth: mine })).status, 200);
});

test('HERE: al tetto del mese smette di chiamare HERE per tutti', async () => {
  resetKeyCache();
  const asked = [];
  fakeFetch(asked, { routes: [] });
  const env = baseEnv({ LIMITE_MESE_TRANSIT: '1' });
  const transit = (lat) => `/here/transit?origin=${lat},10.22&destination=45.6,10.3`;
  assert.equal((await ask(transit(45.54), env, { auth: await token({ sub: 'a' }) })).status, 200);
  const over = await ask(transit(45.55), env, { auth: await token({ sub: 'b' }) });
  assert.equal(over.status, 503);
  assert.equal(asked.length, 1);
  assert.equal(new URL(asked[0]).searchParams.get('accessibility'), 'wheelchair');
});

test('HERE: senza contatori o senza chiave non chiama HERE', async () => {
  resetKeyCache();
  const asked = [];
  fakeFetch(asked, {});
  const path = '/here/search?q=piazza&at=45.54,10.22';
  assert.equal((await ask(path, baseEnv({ CONTATORI: undefined }), { auth: await token() })).status, 503);
  assert.equal((await ask(path, baseEnv({ HERE_API_KEY: undefined }), { auth: await token() })).status, 503);
  assert.equal(asked.length, 0);
});

/** Staffetta finta: solo quello che worker.mjs legge (active e stats). */
function staffetta(active) {
  return { active, stats: () => ({ active, checks: 3, lastCheck: 30, lastOk: active ? null : 30 }) };
}

test('staffetta in attesa: HERE e TomTom rispondono 503 senza contare, senza chiamare e senza token', async () => {
  resetKeyCache();
  const asked = [];
  globalThis.fetch = async (url) => {
    asked.push(String(url));
    return new Response('{}', { status: 200 });
  };
  const env = baseEnv({ STAFFETTA: staffetta(false) });
  const paths = [
    '/?points=45.54,10.22',
    '/here/route?origin=45.54,10.22&destination=45.55,10.23',
    '/here/incidents?bbox=10.21,45.53,10.23,45.55',
    '/here/transit?origin=45.54,10.22&destination=45.6,10.3',
    '/here/search?q=piazza&at=45.54,10.22',
  ];
  for (const p of paths) {
    for (const auth of [undefined, 'non.un.token']) {
      const r = await ask(p, env, { auth });
      assert.equal(r.status, 503, p);
      assert.equal(await r.text(), 'Riserva in attesa: il server principale risponde');
      assert.equal(r.headers.get('Access-Control-Allow-Origin'), 'https://lorenzomp7.github.io');
    }
  }
  assert.deepEqual(asked, [], 'nessuna chiamata: né HERE, né TomTom, né le chiavi di Google');
  assert.equal(env.CONTATORI.object.storage.data.size, 0, 'contatori vuoti');
  // Quello che viene prima resta uguale.
  assert.equal((await ask('/', env, { method: 'OPTIONS' })).status, 204);
  assert.equal((await ask('/', env, { method: 'POST' })).status, 405);
  assert.equal((await ask('/here/altro', env)).status, 404);
  assert.equal((await ask('/', env, { origin: 'https://altro.example' })).status, 403);
});

test('staffetta attiva: HERE servito e contato come senza staffetta', async () => {
  resetKeyCache();
  const asked = [];
  fakeFetch(asked, { results: [] });
  const env = baseEnv({ STAFFETTA: staffetta(true), LIMITE_UTENTE_GIORNO: '1' });
  const mine = await token({ sub: 'una-persona' });
  assert.equal((await ask('/here/incidents?bbox=10.21,45.53,10.23,45.55', env, { auth: mine })).status, 200);
  assert.equal((await ask('/here/incidents?bbox=10.22,45.53,10.23,45.55', env, { auth: mine })).status, 429);
  assert.equal((await ask('/here/incidents?bbox=10.22,45.53,10.23,45.55', env)).status, 401);
  assert.equal(asked.length, 1);
});

test('/health si legge da qualunque sito (CORS), anche da uno non ammesso', async () => {
  for (const origin of ['https://lorenzomp7.github.io', 'https://altro.example', undefined]) {
    const headers = origin ? { Origin: origin } : {};
    const r = await worker.fetch(new Request('https://api.example/health', { headers }), baseEnv(), {});
    assert.equal(r.status, 200);
    assert.equal(r.headers.get('Access-Control-Allow-Origin'), '*');
    assert.equal(r.headers.get('Access-Control-Allow-Credentials'), null);
    assert.equal((await r.json()).ok, true);
  }
});

test('HERE che sbaglia: 503 (rifiuto vero), mai 502 come un server giù', async () => {
  resetKeyCache();
  const auth = await token();
  const env = baseEnv();
  globalThis.fetch = async (url) => jwksResponse(url) ?? new Response('errore', { status: 500 });
  const bad = await ask('/here/search?q=piazza&at=45.54,10.22', env, { auth });
  assert.equal(bad.status, 503);
  assert.equal(await bad.text(), 'HERE non disponibile (500)');
  globalThis.fetch = async (url) => {
    const keys = jwksResponse(url);
    if (keys) return keys;
    throw new TypeError('fetch failed');
  };
  const down = await ask('/here/search?q=loggia&at=45.54,10.22', env, { auth });
  assert.equal(down.status, 503);
  assert.equal(await down.text(), 'HERE non disponibile');
});

test('/health mostra la staffetta', async () => {
  const health = async (env) => (await worker.fetch(new Request('https://api.example/health'), env, {})).json();
  assert.equal((await health(baseEnv())).staffetta, null);
  assert.deepEqual((await health(baseEnv({ STAFFETTA: staffetta(false) }))).staffetta, {
    active: false,
    checks: 3,
    lastCheck: 30,
    lastOk: 30,
  });
  assert.equal((await health(baseEnv({ STAFFETTA: staffetta(true) }))).staffetta.active, true);
});

// --- openrouteservice (POST /ors/{profilo}) ---------------------------------

const ORS_KEY = 'chiave-ors-segreta';
const ORS_BODY = JSON.stringify({
  coordinates: [[10.22, 45.54], [10.23, 45.55]],
  options: { avoid_polygons: { type: 'MultiPolygon', coordinates: [] } },
});
const ORS_REPLY = '{"type":"FeatureCollection","features":[{"properties":{"summary":{"distance":1200}}}]}';

function orsEnv(extra = {}) {
  return baseEnv({ ORS_API_KEY: ORS_KEY, ...extra });
}

/**
 * fetch finto: chiavi di Google e openrouteservice. [reply] è la risposta
 * (funzione, Response o stato); [calls] raccoglie le richieste a ORS.
 */
function fakeOrs(calls, reply = () => new Response(ORS_REPLY, { status: 200, headers: { 'Content-Type': 'application/geo+json;charset=UTF-8' } })) {
  globalThis.fetch = async (url, init = {}) => {
    const keys = jwksResponse(url);
    if (keys) return keys;
    calls.push({ url: String(url), method: init.method, headers: { ...init.headers }, body: init.body, signal: init.signal });
    return reply(String(url), init);
  };
}

const orsPost = (profile, env, auth, body = ORS_BODY, opts = {}) =>
  ask(`/ors/${profile}`, env, { auth, method: 'POST', body, ...opts });

test('ORS: senza token 401 e nessuna chiamata a openrouteservice', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const env = orsEnv();
  assert.equal((await orsPost('wheelchair', env, undefined)).status, 401);
  assert.equal((await orsPost('wheelchair', env, 'non.un.token')).status, 401);
  assert.equal((await orsPost('wheelchair', env, await token({}, { wrongKey: true }))).status, 401);
  assert.equal(calls.length, 0);
  assert.equal(env.CONTATORI.object.storage.data.size, 0);
});

test('ORS: account anonimo 403, nessuna chiamata', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const anonymous = await token({ firebase: { sign_in_provider: 'anonymous' } });
  const r = await orsPost('wheelchair', orsEnv(), anonymous);
  assert.equal(r.status, 403);
  assert.equal(calls.length, 0);
});

test('ORS: con token la risposta di openrouteservice arriva invariata', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const r = await orsPost('wheelchair', orsEnv(), await token());
  assert.equal(r.status, 200);
  assert.equal(await r.text(), ORS_REPLY);
  assert.equal(r.headers.get('Content-Type'), 'application/geo+json;charset=UTF-8');
  assert.equal(r.headers.get('Access-Control-Allow-Origin'), 'https://lorenzomp7.github.io');
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, 'https://api.openrouteservice.org/v2/directions/wheelchair/geojson');
  assert.equal(calls[0].method, 'POST');
  assert.equal(calls[0].headers.Authorization, ORS_KEY);
  assert.equal(calls[0].headers['Content-Type'], 'application/json');
  assert.equal(calls[0].body, ORS_BODY, 'corpo inoltrato identico');
  assert.ok(![...r.headers].some(([k, v]) => `${k}${v}`.includes(ORS_KEY)));
});

test('ORS: foot-walking inoltrato al profilo giusto', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const r = await orsPost('foot-walking', orsEnv(), await token());
  assert.equal(r.status, 200);
  assert.equal(calls[0].url, 'https://api.openrouteservice.org/v2/directions/foot-walking/geojson');
});

test('ORS: oltre il tetto giornaliero per persona 429, ORS non chiamato', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const env = orsEnv({ LIMITE_UTENTE_GIORNO_ORS: '2' });
  const mine = await token({ sub: 'una-persona' });
  assert.equal((await orsPost('wheelchair', env, mine)).status, 200);
  assert.equal((await orsPost('wheelchair', env, mine)).status, 200);
  const third = await orsPost('wheelchair', env, mine);
  assert.equal(third.status, 429);
  assert.equal(await third.text(), 'Richieste di oggi finite: riprova domani');
  assert.equal(calls.length, 2);
  // Un'altra persona ha il suo conteggio.
  assert.equal((await orsPost('wheelchair', env, await token({ sub: 'altra' }))).status, 200);
});

test('ORS: tetto mensile raggiunto 503, ORS non chiamato', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const env = orsEnv({ LIMITE_MESE_ORS: '1' });
  assert.equal((await orsPost('wheelchair', env, await token({ sub: 'a' }))).status, 200);
  const over = await orsPost('wheelchair', env, await token({ sub: 'b' }));
  assert.equal(over.status, 503);
  assert.equal(await over.text(), 'Tetto mensile raggiunto');
  assert.equal(calls.length, 1);
});

test('ORS: il tetto giornaliero di ORS è 100, quello di HERE resta 30', async () => {
  resetKeyCache();
  assert.equal(limitsFrom({}).orsPerUserDay, 100);
  assert.equal(limitsFrom({}).perUserDay, 30);
});

test('ORS: i tetti di ORS e di HERE sono separati', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const env = orsEnv({ LIMITE_UTENTE_GIORNO: '1', LIMITE_MESE_ROUTING: '1' });
  const mine = await token({ sub: 'una-persona' });
  // HERE routing esaurito (per persona e per mese).
  globalThis.fetch = async (url) => jwksResponse(url) ?? new Response('{"routes":[]}', { status: 200 });
  assert.equal((await ask('/here/route?origin=45.54,10.22&destination=45.55,10.23', env, { auth: mine })).status, 200);
  assert.equal((await ask('/here/route?origin=45.54,10.22&destination=45.56,10.23', env, { auth: mine })).status, 429);
  // ORS passa lo stesso.
  fakeOrs(calls);
  assert.equal((await orsPost('wheelchair', env, mine)).status, 200);
  assert.equal(calls.length, 1);
});

test('ORS: senza ORS_API_KEY 503 «Chiave openrouteservice mancante»', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const r = await orsPost('wheelchair', baseEnv(), await token());
  assert.equal(r.status, 503);
  assert.equal(await r.text(), 'Chiave openrouteservice mancante');
  assert.equal(calls.length, 0);
});

test('ORS: profilo non ammesso 400 (mai 404); GET 405', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const env = orsEnv();
  const auth = await token();
  for (const p of ['driving-car', 'cycling-regular', '', 'wheelchair/x', 'Wheelchair']) {
    const r = await ask(`/ors/${p}`, env, { auth, method: 'POST', body: ORS_BODY });
    assert.equal(r.status, 400, p);
    assert.equal(await r.text(), 'Parametri non validi');
  }
  assert.equal((await ask('/ors/wheelchair', env, { auth })).status, 405);
  assert.equal((await ask('/ors/wheelchair', env, { auth, method: 'DELETE' })).status, 405);
  assert.equal((await ask('/', env, { auth, method: 'POST', body: '{}' })).status, 405);
  assert.equal((await ask('/here/search', env, { auth, method: 'POST', body: '{}' })).status, 405);
  assert.equal(calls.length, 0);
});

test('ORS: corpo non valido 400', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const env = orsEnv();
  const auth = await token();
  const pts = (n) => Array.from({ length: n }, (_, i) => [10.2 + i / 100, 45.5]);
  const bad = [
    'non json',
    '[]',
    'null',
    '"testo"',
    '{}',
    JSON.stringify({ coordinates: 'x' }),
    JSON.stringify({ coordinates: pts(1) }),
    JSON.stringify({ coordinates: pts(8) }),
    JSON.stringify({ coordinates: [[10.2, 45.5], [10.3]] }),
    JSON.stringify({ coordinates: [[10.2, 45.5], ['a', 'b']] }),
    JSON.stringify({ coordinates: [[10.2, 45.5], [181, 45.5]] }),
    JSON.stringify({ coordinates: [[10.2, 45.5], [10.2, 91]] }),
    JSON.stringify({ coordinates: pts(2), extra: 'x'.repeat(64 * 1024) }),
  ];
  for (const body of bad) {
    const r = await orsPost('wheelchair', env, auth, body);
    assert.equal(r.status, 400, body.slice(0, 40));
    assert.equal(await r.text(), 'Parametri non validi');
  }
  assert.equal(calls.length, 0);
  assert.equal(env.CONTATORI.object.storage.data.size, 0, 'una richiesta non valida non si conta');
  // Da 2 a 7 punti vanno bene.
  for (const n of [2, 7]) {
    assert.equal((await orsPost('wheelchair', env, auth, JSON.stringify({ coordinates: pts(n) }))).status, 200);
  }
  assert.deepEqual(parseOrsBody('{"coordinates":[[1,2],[3,4]]}'), { coordinates: [[1, 2], [3, 4]] });
  assert.equal(parseOrsBody('x'), null);
});

test('ORS: 404 «nessun percorso» e 400 con codice 2010 passano invariati', async () => {
  resetKeyCache();
  const auth = await token();
  for (const [status, text] of [
    [404, '{"error":{"code":2009,"message":"Route could not be found"}}'],
    [400, '{"error":{"code":2010,"message":"Could not find routable point"}}'],
    [400, '{"error":{"code":2004,"message":"Request parameters exceed the server configuration limits"}}'],
  ]) {
    fakeOrs([], () => new Response(text, { status, headers: { 'Content-Type': 'application/json' } }));
    const r = await orsPost('wheelchair', orsEnv(), auth);
    assert.equal(r.status, status);
    assert.equal(await r.text(), text);
    assert.equal(r.headers.get('Content-Type'), 'application/json');
  }
});

test('ORS: errori, rete e tempo scaduto diventano 503, mai 502/504 e mai la chiave', async () => {
  resetKeyCache();
  const auth = await token();
  for (const status of [401, 403, 429, 500, 502, 504]) {
    fakeOrs([], () => new Response(`errore con ${ORS_KEY}`, { status }));
    const r = await orsPost('wheelchair', orsEnv(), auth);
    assert.equal(r.status, 503, `ORS ${status}`);
    const text = await r.text();
    assert.equal(text, `openrouteservice non disponibile (${status})`);
    assert.ok(!text.includes(ORS_KEY));
  }
  for (const error of [new TypeError(`fetch failed ${ORS_KEY}`), new DOMException('timeout', 'TimeoutError')]) {
    fakeOrs([], () => {
      throw error;
    });
    const r = await orsPost('wheelchair', orsEnv(), auth);
    assert.equal(r.status, 503);
    const text = await r.text();
    assert.equal(text, 'openrouteservice non disponibile');
    assert.ok(!text.includes(ORS_KEY));
  }
  // La richiesta a ORS ha un tempo massimo.
  const calls = [];
  fakeOrs(calls);
  await orsPost('wheelchair', orsEnv(), auth);
  assert.ok(calls[0].signal instanceof AbortSignal);
});

test('ORS: staffetta in attesa 503 senza token, senza contare, senza chiamare', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const env = orsEnv({ STAFFETTA: staffetta(false) });
  for (const auth of [undefined, 'non.un.token', await token()]) {
    const r = await orsPost('wheelchair', env, auth);
    assert.equal(r.status, 503);
    assert.equal(await r.text(), 'Riserva in attesa: il server principale risponde');
    assert.equal(r.headers.get('Access-Control-Allow-Origin'), 'https://lorenzomp7.github.io');
  }
  assert.deepEqual(calls, []);
  assert.equal(env.CONTATORI.object.storage.data.size, 0);
});

test('ORS: staffetta attiva, servito e contato', async () => {
  resetKeyCache();
  const calls = [];
  fakeOrs(calls);
  const env = orsEnv({ STAFFETTA: staffetta(true), LIMITE_UTENTE_GIORNO_ORS: '1' });
  const mine = await token({ sub: 'una-persona' });
  assert.equal((await orsPost('wheelchair', env, mine)).status, 200);
  assert.equal((await orsPost('wheelchair', env, mine)).status, 429);
  assert.equal((await orsPost('wheelchair', env, undefined)).status, 401);
  assert.equal(calls.length, 1);
});

test('ORS: il preflight OPTIONS permette POST e Content-Type; un sito non ammesso 403', async () => {
  const env = orsEnv();
  const r = await ask('/ors/wheelchair', env, { method: 'OPTIONS' });
  assert.equal(r.status, 204);
  assert.equal(r.headers.get('Access-Control-Allow-Origin'), 'https://lorenzomp7.github.io');
  assert.match(r.headers.get('Access-Control-Allow-Methods'), /\bPOST\b/);
  assert.match(r.headers.get('Access-Control-Allow-Headers'), /Authorization/);
  assert.match(r.headers.get('Access-Control-Allow-Headers'), /Content-Type/);
  const calls = [];
  fakeOrs(calls);
  const strange = await orsPost('wheelchair', env, await token(), ORS_BODY, { origin: 'https://altro.example' });
  assert.equal(strange.status, 403);
  assert.equal((await ask('/ors/wheelchair', env, { method: 'OPTIONS', origin: 'https://altro.example' })).status, 403);
  assert.equal(calls.length, 0);
});

test('/health mostra ors true o false, senza la chiave', async () => {
  const health = async (env) => (await worker.fetch(new Request('https://api.example/health'), env, {})).json();
  const on = await health(orsEnv());
  assert.equal(on.ors, true);
  assert.ok(!JSON.stringify(on).includes(ORS_KEY));
  assert.equal((await health(baseEnv())).ors, false);
});

test('limitsFrom legge i tetti di ORS; valori non validi, predefiniti', () => {
  const l = limitsFrom({ LIMITE_MESE_ORS: '2500', LIMITE_UTENTE_GIORNO_ORS: '7' });
  assert.equal(l.perMonth.ors, 2500);
  assert.equal(l.orsPerUserDay, 7);
  const d = limitsFrom({ LIMITE_MESE_ORS: 'x', LIMITE_UTENTE_GIORNO_ORS: '-1' });
  assert.equal(d.perMonth.ors, DEFAULTS.perMonth.ors);
  assert.equal(d.orsPerUserDay, DEFAULTS.orsPerUserDay);
  assert.equal(DEFAULTS.perMonth.ors, 55000);
});
