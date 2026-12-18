// Test del server Node (VM Oracle e Render): node --test tools/traffic-worker/*.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { resetKeyCache } from './auth.mjs';
import { FileStorage, MAX_BODY_BYTES, MemoryCache, avviaStaffetta, createServer, workerEnv } from './server.mjs';
import { PROJECT, jwksResponse, token } from './test-tokens.mjs';

const ORIGIN = 'https://lorenzomp7.github.io';

function tempFile() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'freeway-'));
  return path.join(dir, 'contatori.json');
}

/**
 * Avvia il server su una porta libera; chiama HERE finto e chiavi di Google
 * finte. Con VM_HEALTH_URL in [vars] avvia anche la staffetta, come l'avvio
 * diretto di server.mjs; log() restituisce quello che ha scritto.
 */
async function start(vars, file, hereBody = { results: [] }, onFetch = null) {
  const asked = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    const keys = jwksResponse(url);
    if (keys) return keys;
    const u = String(url);
    if (u.startsWith('http://127.0.0.1')) return realFetch(url, init);
    asked.push(u);
    if (onFetch) return onFetch(u, init);
    return new Response(JSON.stringify(hereBody), { status: 200 });
  };
  const allVars = {
    ALLOWED_ORIGINS: ORIGIN,
    FIREBASE_PROJECT_ID: PROJECT,
    HERE_API_KEY: 'chiave-here-segreta',
    SERVER_NAME: 'vm',
    ...vars,
  };
  const lines = [];
  const st = avviaStaffetta(allVars, { log: (line) => lines.push(line) });
  const env = workerEnv(allVars, new FileStorage(file), st?.standby);
  const server = createServer(env);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  return {
    asked,
    base,
    log: () => lines.join('\n'),
    async close() {
      st?.stop();
      await new Promise((resolve) => server.close(resolve));
      globalThis.fetch = realFetch;
    },
    get: (p, headers = {}) => realFetch(`${base}${p}`, { headers: { Origin: ORIGIN, ...headers } }),
    post: (p, body, headers = {}) =>
      realFetch(`${base}${p}`, {
        method: 'POST',
        body,
        headers: { Origin: ORIGIN, 'Content-Type': 'application/json', ...headers },
      }),
  };
}

test('/health risponde senza accesso e senza chiavi', async () => {
  resetKeyCache();
  const s = await start({}, tempFile());
  try {
    const r = await fetch(`${s.base}/health`);
    assert.equal(r.status, 200);
    const body = await r.json();
    assert.deepEqual(body, { ok: true, server: 'vm', here: true, tomtom: false, ors: false, contatori: true, staffetta: null });
    assert.ok(!JSON.stringify(body).includes('chiave-here-segreta'));
  } finally {
    await s.close();
  }
});

test('senza account il server non chiama HERE; con un account sì', async () => {
  resetKeyCache();
  const s = await start({}, tempFile());
  try {
    const path = '/here/incidents?bbox=10.21,45.53,10.23,45.55';
    assert.equal((await s.get(path)).status, 401);
    assert.equal(s.asked.length, 0);
    const ok = await s.get(path, { Authorization: `Bearer ${await token()}` });
    assert.equal(ok.status, 200);
    assert.equal(ok.headers.get('access-control-allow-origin'), ORIGIN);
    assert.deepEqual(await ok.json(), { incidents: [] });
    assert.equal(s.asked.length, 1);
  } finally {
    await s.close();
  }
});

test('i contatori restano sul file dopo un riavvio', async () => {
  resetKeyCache();
  const file = tempFile();
  const auth = { Authorization: `Bearer ${await token({ sub: 'persona' })}` };
  const first = await start({ LIMITE_UTENTE_GIORNO: '2' }, file);
  try {
    assert.equal((await first.get('/here/incidents?bbox=10.21,45.53,10.23,45.55', auth)).status, 200);
    assert.equal((await first.get('/here/incidents?bbox=10.22,45.53,10.23,45.55', auth)).status, 200);
  } finally {
    await first.close();
  }
  const second = await start({ LIMITE_UTENTE_GIORNO: '2' }, file);
  try {
    assert.equal((await second.get('/here/incidents?bbox=10.20,45.53,10.23,45.55', auth)).status, 429);
    assert.equal(second.asked.length, 0);
  } finally {
    await second.close();
  }
});

test('richieste insieme non superano il tetto del mese', async () => {
  resetKeyCache();
  const s = await start({ LIMITE_MESE_TRAFFIC: '3' }, tempFile());
  try {
    const paths = Array.from({ length: 8 }, (_, i) => `/here/incidents?bbox=10.${10 + i},45.53,10.${11 + i},45.55`);
    const tokens = await Promise.all(paths.map((_, i) => token({ sub: `persona-${i}` })));
    const codes = await Promise.all(
      paths.map((p, i) => s.get(p, { Authorization: `Bearer ${tokens[i]}` }).then((r) => r.status)),
    );
    assert.equal(codes.filter((c) => c === 200).length, 3);
    assert.equal(codes.filter((c) => c === 503).length, 5);
    assert.equal(s.asked.length, 3);
  } finally {
    await s.close();
  }
});

test('memoria delle risposte: rispetta max-age e il numero di voci', async () => {
  let now = 0;
  const cache = new MemoryCache(2, () => now);
  const res = (text, age) => new Response(text, { headers: { 'Cache-Control': `max-age=${age}` } });
  await cache.put('https://x/a', res('a', 10));
  assert.equal(await (await cache.match('https://x/a')).text(), 'a');
  now = 11_000;
  assert.equal(await cache.match('https://x/a'), undefined);
  await cache.put('https://x/b', res('b', 10));
  await cache.put('https://x/c', res('c', 10));
  await cache.put('https://x/d', res('d', 10));
  assert.equal(await cache.match('https://x/b'), undefined);
  assert.ok(await cache.match('https://x/d'));
  await cache.put('https://x/e', res('e', 0));
  assert.equal(await cache.match('https://x/e'), undefined);
});

test('archivio su file: put, list, delete e file rovinato', async () => {
  const file = tempFile();
  const storage = new FileStorage(file);
  await storage.put({ 'u:a': 1, 'u:b': 2, 'm:x': 3 });
  await storage.delete(['u:a']);
  assert.deepEqual([...(await new FileStorage(file).list({ prefix: 'u:' })).keys()], ['u:b']);
  fs.writeFileSync(file, '{rotto');
  assert.equal(await new FileStorage(file).get('m:x'), undefined);
});

/** Aspetta che check() sia vero, riprovando ogni 20 ms per al massimo [ms]. */
async function waitFor(check, what, ms = 5000) {
  const end = Date.now() + ms;
  for (;;) {
    if (await check()) return;
    if (Date.now() > end) throw new Error(`tempo scaduto: ${what}`);
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
}

/**
 * VM finta: risponde a ogni richiesta con [state.code] e [state.body]
 * (code 0 = chiude la connessione senza rispondere). hits conta i controlli.
 */
async function fakeVm() {
  const state = { code: 200, body: JSON.stringify({ ok: true, server: 'vm' }), type: 'application/json', hits: 0 };
  const srv = http.createServer((req, res) => {
    state.hits++;
    if (state.code === 0) return req.socket.destroy();
    res.writeHead(state.code, { 'Content-Type': state.type });
    res.end(state.body);
  });
  await new Promise((resolve) => srv.listen(0, '127.0.0.1', resolve));
  return {
    state,
    url: `http://127.0.0.1:${srv.address().port}/health`,
    close: () => new Promise((resolve) => srv.close(resolve)),
  };
}

const STAFFETTA_VELOCE = {
  SERVER_NAME: 'render',
  STANDBY_CHECK_MS: '50',
  STANDBY_DOWN_MS: '200',
  STANDBY_UP_MS: '200',
  STANDBY_TIMEOUT_MS: '300',
};

test('staffetta su Render: VM su → HERE 503 senza contare; VM giù da downMs → HERE servito; VM di nuovo su → di nuovo 503', async () => {
  resetKeyCache();
  const vm = await fakeVm();
  const file = tempFile();
  const s = await start({ ...STAFFETTA_VELOCE, VM_HEALTH_URL: vm.url }, file);
  const health = async () => (await fetch(`${s.base}/health`)).json();
  const auth = { Authorization: `Bearer ${await token()}` };
  const path = '/here/incidents?bbox=10.21,45.53,10.23,45.55';
  try {
    await waitFor(() => vm.state.hits >= 3, 'controlli della VM');
    let h = await health();
    assert.equal(h.server, 'render');
    assert.equal(h.staffetta.active, false);
    assert.ok(h.staffetta.checks >= 3);
    assert.equal(typeof h.staffetta.lastOk, 'number');

    const waiting = await s.get(path, auth);
    assert.equal(waiting.status, 503);
    assert.equal(await waiting.text(), 'Riserva in attesa: il server principale risponde');
    assert.equal(waiting.headers.get('access-control-allow-origin'), ORIGIN);
    assert.equal(s.asked.length, 0, 'HERE non chiamato');
    assert.ok(!fs.existsSync(file), 'contatori non toccati: il file non esiste nemmeno');

    vm.state.code = 0; // VM giù
    await waitFor(async () => (await health()).staffetta.active, 'riserva attiva');
    h = await health();
    assert.equal(h.staffetta.takes, 1);
    assert.match(s.log(), /staffetta: il server principale non risponde da \d+ s, la riserva risponde alle richieste HERE, TomTom e openrouteservice/);
    const served = await s.get(path, auth);
    assert.equal(served.status, 200);
    assert.deepEqual(await served.json(), { incidents: [] });
    assert.equal(s.asked.length, 1);
    assert.ok(fs.existsSync(file), 'con la riserva attiva la richiesta si conta');

    vm.state.code = 200; // VM di nuovo su
    await waitFor(async () => !(await health()).staffetta.active, 'riserva di nuovo in attesa');
    h = await health();
    assert.equal(h.staffetta.releases, 1);
    assert.match(s.log(), /staffetta: il server principale risponde di nuovo, la riserva torna in attesa/);
    assert.equal((await s.get('/here/incidents?bbox=10.20,45.53,10.23,45.55', auth)).status, 503);
    assert.equal(s.asked.length, 1);

    assert.match(s.log(), /^staffetta: server di riserva/);
    assert.ok(!s.log().includes(vm.url) && !s.log().includes('127.0.0.1'), 'mai l\'indirizzo della VM nei log');
    assert.ok(!JSON.stringify(h).includes('127.0.0.1'), 'né in /health');
  } finally {
    await s.close();
    await vm.close();
  }
});

test('VM che risponde 200 senza JSON valido conta come giù', async () => {
  resetKeyCache();
  const vm = await fakeVm();
  vm.state.body = '<html>Bad gateway</html>';
  vm.state.type = 'text/html';
  const s = await start({ ...STAFFETTA_VELOCE, VM_HEALTH_URL: vm.url }, tempFile());
  try {
    await waitFor(async () => (await (await fetch(`${s.base}/health`)).json()).staffetta.active, 'riserva attiva');
    const h = await (await fetch(`${s.base}/health`)).json();
    assert.equal(h.staffetta.lastOk, null, 'nessun controllo riuscito');
    // Anche un JSON senza ok: true non basta.
    vm.state.body = JSON.stringify({ ok: false });
    vm.state.type = 'application/json';
    const checks = h.staffetta.checks;
    await waitFor(() => vm.state.hits > checks + 2, 'altri controlli');
    assert.equal((await (await fetch(`${s.base}/health`)).json()).staffetta.lastOk, null);
  } finally {
    await s.close();
    await vm.close();
  }
});

test('senza VM_HEALTH_URL nessuna staffetta e nessun controllo', async () => {
  const lines = [];
  assert.equal(avviaStaffetta({ VM_HEALTH_URL: '  ' }, { log: (l) => lines.push(l) }), null);
  assert.equal(avviaStaffetta({}, { log: (l) => lines.push(l) }), null);
  assert.deepEqual(lines, []);
  const env = workerEnv({ STAFFETTA: 'dalla variabile' }, new FileStorage(tempFile()));
  assert.equal(env.STAFFETTA, null, 'una variabile d\'ambiente STAFFETTA non accende niente');
});

test('il Dockerfile copia tutti i moduli che server.mjs importa', () => {
  const dir = path.dirname(fileURLToPath(import.meta.url));
  const copy = /^COPY (.+) \.\/$/m.exec(fs.readFileSync(path.join(dir, 'Dockerfile'), 'utf8'));
  assert.ok(copy, 'riga COPY del Dockerfile');
  const copied = new Set(copy[1].trim().split(/\s+/));
  // Visita gli import relativi a partire da server.mjs (anche quelli indiretti).
  const needed = new Set();
  const visit = (file) => {
    if (needed.has(file)) return;
    needed.add(file);
    const text = fs.readFileSync(path.join(dir, file), 'utf8');
    for (const m of text.matchAll(/^\s*(?:import|export)\b[^'"]*?from\s+['"]\.\/([^'"]+)['"]/gm)) visit(m[1]);
  };
  visit('server.mjs');
  assert.ok(needed.has('standby.mjs') && needed.has('worker.mjs') && needed.has('auth.mjs'));
  for (const f of needed) assert.ok(copied.has(f), `${f} manca nella riga COPY del Dockerfile`);
  for (const f of copied) {
    assert.ok(!f.endsWith('.test.mjs') && f !== 'test-tokens.mjs', `${f} non serve nell'immagine`);
  }
});

// --- openrouteservice (POST /ors) -------------------------------------------

const ORS_REPLY = '{"type":"FeatureCollection","features":[]}';
const ORS_POST = JSON.stringify({ coordinates: [[10.22, 45.54], [10.23, 45.55]] });

test('POST /ors con il corpo arriva al Worker attraverso il server HTTP', async () => {
  resetKeyCache();
  const forwarded = [];
  const s = await start({ ORS_API_KEY: 'chiave-ors-segreta' }, tempFile(), {}, (url, init) => {
    forwarded.push({ url, body: init.body, auth: init.headers.Authorization });
    return new Response(ORS_REPLY, { status: 200, headers: { 'Content-Type': 'application/geo+json' } });
  });
  try {
    assert.equal((await s.post('/ors/wheelchair', ORS_POST)).status, 401);
    assert.equal(forwarded.length, 0);
    const r = await s.post('/ors/wheelchair', ORS_POST, { Authorization: `Bearer ${await token()}` });
    assert.equal(r.status, 200);
    assert.equal(await r.text(), ORS_REPLY);
    assert.equal(r.headers.get('content-type'), 'application/geo+json');
    assert.deepEqual(forwarded, [
      {
        url: 'https://api.openrouteservice.org/v2/directions/wheelchair/geojson',
        body: ORS_POST,
        auth: 'chiave-ors-segreta',
      },
    ]);
    const health = await (await fetch(`${s.base}/health`)).json();
    assert.equal(health.ors, true);
  } finally {
    await s.close();
  }
});

test('corpo oltre 1 MB: 413 senza tenerlo in memoria', async () => {
  resetKeyCache();
  const s = await start({ ORS_API_KEY: 'chiave-ors-segreta' }, tempFile());
  try {
    const big = JSON.stringify({ coordinates: [[10, 45], [10.1, 45.1]], extra: 'x'.repeat(MAX_BODY_BYTES + 10) });
    let r;
    try {
      r = await s.post('/ors/wheelchair', big, { Authorization: `Bearer ${await token()}` });
    } catch {
      r = null; // il server può chiudere la connessione prima della fine dell'invio
    }
    if (r) {
      assert.equal(r.status, 413);
      assert.equal(await r.text(), 'Richiesta troppo grande (massimo 1 MB)');
    }
    assert.equal(s.asked.length, 0);
    // Tra 64 KB e 1 MB passa il server e lo ferma il Worker (400).
    const mid = JSON.stringify({ coordinates: [[10, 45], [10.1, 45.1]], extra: 'x'.repeat(100_000) });
    assert.equal((await s.post('/ors/wheelchair', mid, { Authorization: `Bearer ${await token()}` })).status, 400);
    assert.equal(s.asked.length, 0);
  } finally {
    await s.close();
  }
});

test('i contatori di ORS restano sul file dopo un riavvio', async () => {
  resetKeyCache();
  const file = tempFile();
  const auth = { Authorization: `Bearer ${await token({ sub: 'persona' })}` };
  const vars = { ORS_API_KEY: 'chiave-ors-segreta', LIMITE_UTENTE_GIORNO_ORS: '2' };
  const ok = () => new Response(ORS_REPLY, { status: 200 });
  const first = await start(vars, file, {}, ok);
  try {
    assert.equal((await first.post('/ors/wheelchair', ORS_POST, auth)).status, 200);
    assert.equal((await first.post('/ors/foot-walking', ORS_POST, auth)).status, 200);
  } finally {
    await first.close();
  }
  const second = await start(vars, file, {}, ok);
  try {
    assert.equal((await second.post('/ors/wheelchair', ORS_POST, auth)).status, 429);
    assert.equal(second.asked.length, 0);
  } finally {
    await second.close();
  }
});

// --- QA voce 105: casi limite del server HTTP --------------------------------

test('corpo oltre 1 MB senza Content-Length (chunked): niente memoria piena, il server resta vivo', async () => {
  resetKeyCache();
  const s = await start({ ORS_API_KEY: 'chiave-ors-segreta' }, tempFile());
  try {
    const status = await new Promise((resolve) => {
      const url = new URL(`${s.base}/ors/wheelchair`);
      const req = http.request(
        { host: url.hostname, port: url.port, path: url.pathname, method: 'POST', headers: { Origin: ORIGIN, 'Content-Type': 'application/json' } },
        (res) => {
          res.resume();
          resolve(res.statusCode);
        },
      );
      req.on('error', () => resolve('chiusa'));
      const chunk = Buffer.alloc(256 * 1024, 120);
      for (let i = 0; i < 6; i++) req.write(chunk); // 1,5 MB
      req.end();
    });
    assert.ok(status === 413 || status === 'chiusa', `stato ${status}`);
    assert.equal(s.asked.length, 0);
    // Dopo il rifiuto il server risponde ancora.
    assert.equal((await fetch(`${s.base}/health`)).status, 200);
    const ok = await s.post('/ors/wheelchair', ORS_POST, { Authorization: `Bearer ${await token()}` });
    assert.equal(ok.status, 200);
  } finally {
    await s.close();
  }
});

test('POST /ors in parallelo attraverso il server HTTP: il tetto per persona non si supera', async () => {
  resetKeyCache();
  const s = await start({ ORS_API_KEY: 'chiave-ors-segreta', LIMITE_UTENTE_GIORNO_ORS: '2' }, tempFile(), {}, () =>
    new Response(ORS_REPLY, { status: 200 }),
  );
  try {
    const auth = { Authorization: `Bearer ${await token()}` };
    const risposte = await Promise.all(Array.from({ length: 8 }, () => s.post('/ors/wheelchair', ORS_POST, auth)));
    const stati = risposte.map((r) => r.status).sort();
    assert.deepEqual(stati, [200, 200, 429, 429, 429, 429, 429, 429]);
    assert.equal(s.asked.filter((u) => u.includes('openrouteservice')).length, 2);
  } finally {
    await s.close();
  }
});

test('POST su un indirizzo di HERE attraverso il server: 405, il corpo non arriva a nessun servizio', async () => {
  resetKeyCache();
  const s = await start({ ORS_API_KEY: 'chiave-ors-segreta' }, tempFile());
  try {
    const r = await s.post('/here/search?q=x', ORS_POST, { Authorization: `Bearer ${await token()}` });
    assert.equal(r.status, 405);
    assert.equal(s.asked.length, 0);
  } finally {
    await s.close();
  }
});
