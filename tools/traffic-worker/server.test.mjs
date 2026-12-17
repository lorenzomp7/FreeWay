// Test del server Node (VM Oracle e Render): node --test tools/traffic-worker/*.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { resetKeyCache } from './auth.mjs';
import { FileStorage, MemoryCache, avviaStaffetta, createServer, workerEnv } from './server.mjs';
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
async function start(vars, file, hereBody = { results: [] }) {
  const asked = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    const keys = jwksResponse(url);
    if (keys) return keys;
    const u = String(url);
    if (u.startsWith('http://127.0.0.1')) return realFetch(url, init);
    asked.push(u);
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
  };
}

test('/health risponde senza accesso e senza chiavi', async () => {
  resetKeyCache();
  const s = await start({}, tempFile());
  try {
    const r = await fetch(`${s.base}/health`);
    assert.equal(r.status, 200);
    const body = await r.json();
    assert.deepEqual(body, { ok: true, server: 'vm', here: true, tomtom: false, contatori: true, staffetta: null });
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
    assert.match(s.log(), /staffetta: il server principale non risponde da \d+ s, la riserva risponde alle richieste HERE e TomTom/);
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

/** Un JPEG di prova minimo (solo SOI, SOF0 e SOS): 64 x 48 pixel. */
const MINI_JPEG = Buffer.from([
  0xff, 0xd8, 0xff, 0xc0, 0x00, 0x11, 0x08, 0x00, 0x30, 0x00, 0x40, 0x03, 0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11,
  0x01, 0xff, 0xda, 0x00, 0x02, 0xff, 0xd9,
]);

test('POST: il corpo arriva al Worker e la foto resta nella cartella', async () => {
  resetKeyCache();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'freeway-foto-'));
  // Firestore finto: la segnalazione è di «persona» (start risponde con questo a ogni richiesta).
  const s = await start(
    { FOTO_DIR: path.join(dir, 'foto') },
    tempFile(),
    { fields: { userId: { stringValue: 'persona' } } },
  );
  try {
    const auth = { Authorization: `Bearer ${await token({ sub: 'persona' })}`, 'Content-Type': 'image/jpeg', Origin: ORIGIN };
    const r = await fetch(`${s.base}/api/foto/abc123`, { method: 'POST', headers: auth, body: MINI_JPEG });
    assert.equal(r.status, 201);
    assert.deepEqual(await r.json(), { file: 'abc123.jpg', larghezza: 64, altezza: 48 });
    assert.deepEqual(fs.readFileSync(path.join(dir, 'foto', 'abc123.jpg')), MINI_JPEG);
    // L'ultima richiesta a Firestore è la scrittura con il token della persona.
    assert.ok(s.asked.some((u) => u.includes('/segnalazioni/abc123?updateMask.fieldPaths=foto')));
  } finally {
    await s.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('POST sopra 1 MB: 413 subito, anche senza account', async () => {
  resetKeyCache();
  const s = await start({ FOTO_DIR: path.join(os.tmpdir(), 'freeway-foto-mai-creata') }, tempFile());
  try {
    const r = await fetch(`${s.base}/api/foto/abc123`, {
      method: 'POST',
      headers: { 'Content-Type': 'image/jpeg', Origin: ORIGIN },
      body: Buffer.alloc(1_000_001, 1),
    });
    assert.equal(r.status, 413);
    assert.equal(await r.text(), 'Foto troppo grande (massimo 1 MB)');
    assert.deepEqual(s.asked, []);
  } finally {
    await s.close();
  }
});

test('CORS: la richiesta preliminare ammette POST e DELETE con Authorization e Content-Type', async () => {
  resetKeyCache();
  const s = await start({}, tempFile());
  try {
    const r = await fetch(`${s.base}/api/foto/abc123`, {
      method: 'OPTIONS',
      headers: { Origin: ORIGIN, 'Access-Control-Request-Method': 'POST' },
    });
    assert.equal(r.status, 204);
    assert.equal(r.headers.get('Access-Control-Allow-Origin'), ORIGIN);
    assert.match(r.headers.get('Access-Control-Allow-Methods'), /POST/);
    assert.match(r.headers.get('Access-Control-Allow-Methods'), /DELETE/);
    assert.equal(r.headers.get('Access-Control-Allow-Headers'), 'Authorization, Content-Type');
  } finally {
    await s.close();
  }
});

test('senza FOTO_DIR (Render) /api/foto risponde 503', async () => {
  resetKeyCache();
  const s = await start({}, tempFile());
  try {
    const r = await s.get('/api/foto/abc123');
    assert.equal(r.status, 503);
    assert.equal(await r.text(), 'Foto non disponibili ora');
  } finally {
    await s.close();
  }
});
