// Test del Worker del traffico: node --test tools/traffic-worker/worker.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';

import { APPROVAL_TTL_MS, checkApproval, resetApprovalCache } from './approval.mjs';
import { resetKeyCache } from './auth.mjs';
import { encodeFlexible } from './here.mjs';
import { Contatori } from './limits.mjs';
import { PROJECT, firestoreResponse, jwksResponse, token } from './test-tokens.mjs';
import worker, { MAX_POINTS, allowedOrigin, distanceToLine, parsePoints, summarize } from './worker.mjs';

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

async function ask(path, env, { auth, origin = 'https://lorenzomp7.github.io', method = 'GET' } = {}) {
  const headers = { Origin: origin };
  if (auth) headers.Authorization = `Bearer ${auth}`;
  return worker.fetch(new Request(`https://traffico.example.workers.dev${path}`, { method, headers }), env, {});
}

/** Richieste a Firestore (punto 95) fatte dal fetch finto. */
const firestoreAsked = [];

/** fetch finto: chiavi di Google, Firestore, TomTom e HERE; segna gli indirizzi chiesti. */
function fakeFetch(asked, hereBody = {}, firestore = {}) {
  globalThis.fetch = async (url, init) => {
    const keys = jwksResponse(url);
    if (keys) return keys;
    const fs = firestoreResponse(url, firestore);
    if (fs) {
      firestoreAsked.push({ url: String(url), auth: init?.headers?.Authorization });
      return fs;
    }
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
  assert.equal(response.headers.get('Access-Control-Allow-Headers'), 'Authorization');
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
  resetApprovalCache();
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
  globalThis.fetch = async (url) => jwksResponse(url) ?? firestoreResponse(url) ?? new Response('errore', { status: 500 });
  const bad = await ask('/here/search?q=piazza&at=45.54,10.22', env, { auth });
  assert.equal(bad.status, 503);
  assert.equal(await bad.text(), 'HERE non disponibile (500)');
  globalThis.fetch = async (url) => {
    const keys = jwksResponse(url) ?? firestoreResponse(url);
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

// --- Punto 95: approvazione ---

const HERE_PATH = '/here/search?q=piazza&at=45.54,10.22';
const SEARCH_BODY = { items: [] };

/** Richiesta con un utente di prova e lo stato che Firestore dichiara per lui. */
async function askAs(uid, firestore, path = '/?points=45.54,10.22', extraEnv = {}) {
  resetApprovalCache();
  const asked = [];
  firestoreAsked.length = 0;
  fakeFetch(asked, SEARCH_BODY, firestore);
  const response = await ask(path, baseEnv(extraEnv), { auth: await token({ sub: uid }) });
  return { response, asked };
}

test('senza documento utenti: 403 «In attesa di approvazione», senza HERE né TomTom', async () => {
  resetKeyCache();
  for (const path of ['/?points=45.54,10.22', HERE_PATH]) {
    const { response, asked } = await askAs('nuovo', { utenti: {} }, path);
    assert.equal(response.status, 403, path);
    assert.equal(await response.text(), 'In attesa di approvazione');
    assert.equal(response.headers.get('Access-Control-Allow-Origin'), 'https://lorenzomp7.github.io');
    assert.deepEqual(asked, [], 'né HERE né TomTom');
  }
});

test('«in attesa» e «rifiutato» ricevono 403; «approvato» 200', async () => {
  resetKeyCache();
  for (const stato of ['in_attesa', 'rifiutato']) {
    const { response, asked } = await askAs('persona', { utenti: { persona: stato } });
    assert.equal(response.status, 403, stato);
    assert.equal(await response.text(), 'In attesa di approvazione');
    assert.deepEqual(asked, []);
  }
  const ok = await askAs('persona', { utenti: { persona: 'approvato' } });
  assert.equal(ok.response.status, 200);
  assert.equal(ok.asked.length, 1);
});

test('un amministratore senza documento utenti passa', async () => {
  resetKeyCache();
  const { response } = await askAs('capo', { utenti: {}, amministratori: ['capo'] });
  assert.equal(response.status, 200);
  assert.ok(firestoreAsked[0].url.endsWith('/utenti/capo'));
  assert.ok(firestoreAsked[1].url.endsWith('/amministratori/capo'));
});

test('Firestore si legge con il token dell\'utente, senza chiavi nell\'indirizzo', async () => {
  resetKeyCache();
  const auth = await token({ sub: 'persona' });
  resetApprovalCache();
  fakeFetch([], SEARCH_BODY, { utenti: { persona: 'approvato' } });
  firestoreAsked.length = 0;
  assert.equal((await ask('/?points=45.54,10.22', baseEnv(), { auth })).status, 200);
  assert.equal(firestoreAsked.length, 1);
  assert.equal(firestoreAsked[0].auth, `Bearer ${auth}`);
  assert.ok(!firestoreAsked[0].url.includes('key='));
});

test('l\'esito resta in memoria 10 minuti', async () => {
  resetApprovalCache();
  let calls = 0;
  const fetchFn = async (url) => {
    calls++;
    return firestoreResponse(url, { utenti: { u: 'approvato' } });
  };
  const t0 = 1_000_000;
  assert.equal(await checkApproval('u', 'tok', PROJECT, { fetchFn, now: t0 }), true);
  assert.equal(await checkApproval('u', 'tok', PROJECT, { fetchFn, now: t0 + APPROVAL_TTL_MS - 1 }), true);
  assert.equal(calls, 1);
  assert.equal(await checkApproval('u', 'tok', PROJECT, { fetchFn, now: t0 + APPROVAL_TTL_MS + 1000 }), true);
  assert.equal(calls, 2);
  // Anche chi non è approvato resta in memoria: nessuna nuova lettura.
  assert.equal(await checkApproval('v', 'tok', PROJECT, { fetchFn, now: t0 }), false);
  const before = calls;
  assert.equal(await checkApproval('v', 'tok', PROJECT, { fetchFn, now: t0 + 1000 }), false);
  assert.equal(calls, before);
});

test('Firestore che sbaglia o non risponde: 503, e non si memorizza', async () => {
  resetKeyCache();
  for (const failure of [
    () => new Response('errore', { status: 500 }),
    () => new Response('vietato', { status: 403 }),
    () => { throw new TypeError('fetch failed'); },
  ]) {
    resetApprovalCache();
    const asked = [];
    globalThis.fetch = async (url) => {
      const keys = jwksResponse(url);
      if (keys) return keys;
      if (String(url).startsWith('https://firestore.googleapis.com/')) return failure();
      asked.push(String(url));
      return new Response('{}', { status: 200 });
    };
    const auth = await token({ sub: 'persona' });
    const r = await ask('/?points=45.54,10.22', baseEnv(), { auth });
    assert.equal(r.status, 503);
    assert.equal(await r.text(), 'Accesso non verificabile');
    assert.deepEqual(asked, []);
    // Tornato Firestore, passa subito: l'errore non era in memoria.
    fakeFetch([], SEARCH_BODY, { utenti: { persona: 'approvato' } });
    assert.equal((await ask('/?points=45.54,10.22', baseEnv(), { auth })).status, 200);
  }
});

test('staffetta in attesa: 503 senza leggere Firestore', async () => {
  resetKeyCache();
  resetApprovalCache();
  const asked = [];
  fakeFetch(asked, {}, { utenti: {} });
  firestoreAsked.length = 0;
  const r = await ask('/?points=45.54,10.22', baseEnv({ STAFFETTA: staffetta(false) }), { auth: await token({ sub: 'x' }) });
  assert.equal(r.status, 503);
  assert.equal(await r.text(), 'Riserva in attesa: il server principale risponde');
  assert.deepEqual(firestoreAsked, []);
});

// --- QA punto 95: casi limite di approval.mjs ---

import { APPROVAL_MAX_ENTRIES } from './approval.mjs';

test('QA 95: amministratore con la lettura di amministratori/ che fallisce: 503, non in memoria', async () => {
  resetApprovalCache();
  let calls = 0;
  const failing = async (url) => {
    calls++;
    if (String(url).includes('/amministratori/')) return new Response('errore', { status: 500 });
    return firestoreResponse(url, { utenti: {} });
  };
  await assert.rejects(checkApproval('u', 't', PROJECT, { fetchFn: failing, now: 1 }), (e) => e.status === 503);
  await assert.rejects(checkApproval('u', 't', PROJECT, { fetchFn: failing, now: 2 }), (e) => e.status === 503);
  assert.equal(calls, 4, 'ogni tentativo rilegge: l\'errore non è stato memorizzato');
});

test('QA 95: risposta di Firestore che non è JSON: 503', async () => {
  resetApprovalCache();
  const broken = async () => new Response('<html>', { status: 200 });
  await assert.rejects(checkApproval('u', 't', PROJECT, { fetchFn: broken, now: 1 }), (e) => e.status === 503 && e.message === 'Accesso non verificabile');
});

test('QA 95: «in attesa» in memoria non blocca per sempre: dopo 10 minuti l\'approvazione si vede', async () => {
  resetApprovalCache();
  const state = { utenti: { u: 'in_attesa' } };
  const fetchFn = async (url) => firestoreResponse(url, state);
  const t0 = 5_000_000;
  assert.equal(await checkApproval('u', 't', PROJECT, { fetchFn, now: t0 }), false);
  state.utenti.u = 'approvato';
  assert.equal(await checkApproval('u', 't', PROJECT, { fetchFn, now: t0 + 1000 }), false, 'ancora in memoria');
  assert.equal(await checkApproval('u', 't', PROJECT, { fetchFn, now: t0 + APPROVAL_TTL_MS + 1 }), true);
});

test('QA 95: l\'uid con caratteri speciali è codificato nell\'indirizzo', async () => {
  resetApprovalCache();
  const urls = [];
  const fetchFn = async (url) => {
    urls.push(String(url));
    return new Response('{}', { status: 404 });
  };
  assert.equal(await checkApproval('a/b?c', 't', PROJECT, { fetchFn, now: 1 }), false);
  assert.ok(urls[0].endsWith('/utenti/a%2Fb%3Fc'), urls[0]);
  assert.ok(urls[1].endsWith('/amministratori/a%2Fb%3Fc'), urls[1]);
});

test('QA 95: la memoria non supera il massimo e le voci più vecchie escono', async () => {
  resetApprovalCache();
  let calls = 0;
  const fetchFn = async (url) => {
    calls++;
    return firestoreResponse(url, { utenti: null });
  };
  for (let i = 0; i <= APPROVAL_MAX_ENTRIES; i++) {
    await checkApproval(`u${i}`, 't', PROJECT, { fetchFn, now: 10 });
  }
  assert.equal(calls, APPROVAL_MAX_ENTRIES + 1);
  await checkApproval(`u${APPROVAL_MAX_ENTRIES}`, 't', PROJECT, { fetchFn, now: 11 });
  assert.equal(calls, APPROVAL_MAX_ENTRIES + 1, 'la più recente è ancora in memoria');
  await checkApproval('u0', 't', PROJECT, { fetchFn, now: 11 });
  assert.equal(calls, APPROVAL_MAX_ENTRIES + 2, 'la più vecchia è uscita');
});

test('QA 95: lo stesso utente non approvato non fa leggere Firestore a ogni richiesta (10 minuti)', async () => {
  resetKeyCache();
  resetApprovalCache();
  const asked = [];
  firestoreAsked.length = 0;
  fakeFetch(asked, SEARCH_BODY, { utenti: { x: 'in_attesa' } });
  const auth = await token({ sub: 'x' });
  for (let i = 0; i < 3; i++) {
    assert.equal((await ask('/?points=45.54,10.22', baseEnv(), { auth })).status, 403);
  }
  assert.equal(firestoreAsked.length, 2, 'una lettura di utenti e una di amministratori, poi memoria');
});
