// Test del server Node (VM Oracle e Render): node --test tools/traffic-worker/*.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

import { resetKeyCache } from './auth.mjs';
import { FileStorage, MemoryCache, createServer, workerEnv } from './server.mjs';
import { PROJECT, jwksResponse, token } from './test-tokens.mjs';

const ORIGIN = 'https://lorenzomp7.github.io';

function tempFile() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'freeway-'));
  return path.join(dir, 'contatori.json');
}

/** Avvia il server su una porta libera; chiama HERE finto e chiavi di Google finte. */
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
  const env = workerEnv(
    {
      ALLOWED_ORIGINS: ORIGIN,
      FIREBASE_PROJECT_ID: PROJECT,
      HERE_API_KEY: 'chiave-here-segreta',
      SERVER_NAME: 'vm',
      ...vars,
    },
    new FileStorage(file),
  );
  const server = createServer(env);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  return {
    asked,
    base,
    async close() {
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
    assert.deepEqual(body, { ok: true, server: 'vm', here: true, tomtom: false, contatori: true });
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
