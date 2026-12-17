// Test delle foto delle segnalazioni: node --test tools/traffic-worker/foto.test.mjs
// Firestore e le chiavi di Google sono finti; nessuna foto vera (JPEG di prova
// fatti a mano), nessuna chiave.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

import { resetKeyCache } from './auth.mjs';
import { documentsUrl } from './firestore.mjs';
import { REPORT_CACHE_MS, handleFoto, jpegInfo, maxFotoBytes, resetFotoCache } from './foto.mjs';
import { Contatori } from './limits.mjs';
import { PROJECT, jwksResponse, token } from './test-tokens.mjs';
import worker from './worker.mjs';

const ORIGIN = 'https://lorenzomp7.github.io';

/** Un JPEG di prova: solo le intestazioni (SOI, SOF0, SOS), più [padding] byte. */
function jpeg(larghezza = 1280, altezza = 853, padding = 0) {
  return Buffer.concat([
    Buffer.from([0xff, 0xd8]),
    Buffer.from([0xff, 0xc0, 0x00, 0x11, 0x08, altezza >> 8, altezza & 0xff, larghezza >> 8, larghezza & 0xff]),
    Buffer.from([0x03, 0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01]),
    Buffer.from([0xff, 0xda, 0x00, 0x02]),
    Buffer.alloc(padding, 1),
    Buffer.from([0xff, 0xd9]),
  ]);
}

test('jpegInfo legge larghezza e altezza dal SOF', () => {
  assert.deepEqual(jpegInfo(jpeg(1280, 853)), { larghezza: 1280, altezza: 853 });
  assert.deepEqual(jpegInfo(jpeg(300, 200)), { larghezza: 300, altezza: 200 });
  // Con un segmento APP0 davanti.
  const app0 = Buffer.concat([
    Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x04, 0x00, 0x00]),
    jpeg(640, 480).subarray(2),
  ]);
  assert.deepEqual(jpegInfo(app0), { larghezza: 640, altezza: 480 });
});

test('jpegInfo dà null per ciò che non è un JPEG', () => {
  assert.equal(jpegInfo(Buffer.from('non sono una foto')), null);
  assert.equal(jpegInfo(Buffer.alloc(0)), null);
  assert.equal(jpegInfo(Buffer.from([0x89, 0x50, 0x4e, 0x47])), null);
  // Dati dell'immagine prima di un SOF.
  assert.equal(jpegInfo(Buffer.from([0xff, 0xd8, 0xff, 0xda, 0x00, 0x02, 0x00, 0x00])), null);
  // Troncato.
  assert.equal(jpegInfo(Buffer.from([0xff, 0xd8, 0xff, 0xc0, 0x00, 0x11, 0x08])), null);
});

const toValue = (v) => {
  if (typeof v === 'boolean') return { booleanValue: v };
  if (typeof v === 'string') return { stringValue: v };
  if (typeof v === 'number') return { integerValue: String(v) };
  return { mapValue: { fields: Object.fromEntries(Object.entries(v).map(([k, x]) => [k, toValue(x)])) } };
};

function memoryStorage() {
  const data = new Map();
  return {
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

/**
 * Ambiente di prova: cartella delle foto nuova, contatori in memoria e un
 * Firestore finto con le segnalazioni in [reports] (id -> campi) e gli
 * amministratori in [admins]. calls registra le richieste a Firestore.
 */
function setup(extraEnv = {}) {
  resetKeyCache();
  resetFotoCache();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'freeway-foto-'));
  const reports = new Map();
  const admins = new Set();
  const calls = [];
  const state = { patchStatus: 200, onPatch: null };
  const realFetch = globalThis.fetch;
  const base = documentsUrl(PROJECT);
  globalThis.fetch = async (url, init = {}) => {
    const keys = jwksResponse(url);
    if (keys) return keys;
    const u = String(url);
    calls.push({ url: u, method: init.method ?? 'GET', headers: init.headers ?? {}, body: init.body });
    const report = /\/segnalazioni\/([^/?]+)/.exec(u);
    if (report) {
      const fields = reports.get(report[1]);
      if ((init.method ?? 'GET') === 'PATCH') {
        state.onPatch?.(report[1]);
        if (state.patchStatus !== 200) return new Response('{}', { status: state.patchStatus });
        return new Response('{}', { status: 200 });
      }
      if (state.failGet) throw new Error('rete');
      if (!fields) return new Response('{}', { status: 404 });
      return new Response(JSON.stringify({ fields: Object.fromEntries(Object.entries(fields).map(([k, v]) => [k, toValue(v)])) }));
    }
    const admin = /\/amministratori\/([^/?]+)/.exec(u);
    if (admin && u.startsWith(base)) return new Response('{}', { status: admins.has(admin[1]) ? 200 : 404 });
    throw new Error(`richiesta inattesa: ${u}`);
  };
  const env = {
    ALLOWED_ORIGINS: ORIGIN,
    FIREBASE_PROJECT_ID: PROJECT,
    FOTO_DIR: path.join(dir, 'foto'),
    CONTATORI: (() => {
      const object = new Contatori({ storage: memoryStorage() });
      return { idFromName: (n) => n, get: () => ({ fetch: (url, init) => object.fetch(new Request(url, init)) }) };
    })(),
    ...extraEnv,
  };
  return {
    env,
    dir,
    reports,
    admins,
    calls,
    state,
    restore() {
      globalThis.fetch = realFetch;
      fs.rmSync(dir, { recursive: true, force: true });
    },
  };
}

async function call(env, method, id, { auth, type, body } = {}) {
  const headers = { Origin: ORIGIN };
  if (auth) headers.Authorization = `Bearer ${auth}`;
  if (type) headers['Content-Type'] = type;
  return worker.fetch(new Request(`https://api.example/api/foto/${id}`, { method, headers, body }), env, {});
}

const post = (env, id, auth, body = jpeg(), type = 'image/jpeg') => call(env, 'POST', id, { auth, type, body });
const fileOf = (s, id) => path.join(s.env.FOTO_DIR, `${id}.jpg`);

test('POST: salva il file e attacca la foto con il token della persona', async () => {
  const s = setup();
  try {
    s.reports.set('abc123', { userId: 'utente-1', lat: 1 });
    const auth = await token();
    const response = await post(s.env, 'abc123', auth);
    assert.equal(response.status, 201);
    assert.deepEqual(await response.json(), { file: 'abc123.jpg', larghezza: 1280, altezza: 853 });
    assert.deepEqual(fs.readFileSync(fileOf(s, 'abc123')), jpeg());
    assert.deepEqual(fs.readdirSync(s.env.FOTO_DIR), ['abc123.jpg']);

    const patch = s.calls.find((c) => c.method === 'PATCH');
    assert.ok(patch.url.startsWith(`${documentsUrl(PROJECT)}/segnalazioni/abc123?`));
    assert.ok(patch.url.includes('updateMask.fieldPaths=foto'));
    assert.ok(patch.url.includes('updateMask.fieldPaths=hasPhoto'));
    assert.ok(patch.url.includes('currentDocument.exists=true'));
    assert.equal(patch.headers.Authorization, `Bearer ${auth}`);
    assert.deepEqual(JSON.parse(patch.body), {
      fields: {
        foto: {
          mapValue: {
            fields: {
              file: { stringValue: 'abc123.jpg' },
              larghezza: { integerValue: '1280' },
              altezza: { integerValue: '853' },
            },
          },
        },
        hasPhoto: { booleanValue: true },
      },
    });
    // Nessuna chiave di servizio: solo il token di chi chiede.
    assert.ok(s.calls.every((c) => c.headers.Authorization === undefined || c.headers.Authorization === `Bearer ${auth}`));
  } finally {
    s.restore();
  }
});

test('POST: CORS ammette POST, DELETE e Content-Type', async () => {
  const s = setup();
  try {
    s.reports.set('abc', { userId: 'utente-1' });
    const response = await post(s.env, 'abc', await token());
    assert.equal(response.headers.get('Access-Control-Allow-Origin'), ORIGIN);
    assert.equal(response.headers.get('Access-Control-Allow-Methods'), 'GET, POST, DELETE, OPTIONS');
    assert.equal(response.headers.get('Access-Control-Allow-Headers'), 'Authorization, Content-Type');
  } finally {
    s.restore();
  }
});

test('POST: senza account 401, ospite 403, identificativo sbagliato 400', async () => {
  const s = setup();
  try {
    s.reports.set('abc', { userId: 'utente-1' });
    assert.equal((await post(s.env, 'abc', null)).status, 401);
    const guest = await token({ firebase: { sign_in_provider: 'anonymous' } });
    assert.equal((await post(s.env, 'abc', guest)).status, 403);
    assert.equal((await post(s.env, 'a%2Fb', await token())).status, 400);
    assert.equal((await post(s.env, 'a'.repeat(41), await token())).status, 400);
    assert.ok(!fs.existsSync(s.env.FOTO_DIR) || fs.readdirSync(s.env.FOTO_DIR).length === 0);
  } finally {
    s.restore();
  }
});

test('POST: non è la tua segnalazione 403, già con foto 409, assente 404', async () => {
  const s = setup();
  try {
    const auth = await token();
    s.reports.set('altrui', { userId: 'altra-persona' });
    s.reports.set('conFoto', { userId: 'utente-1', hasPhoto: true, foto: { file: 'conFoto.jpg' } });
    const other = await post(s.env, 'altrui', auth);
    assert.equal(other.status, 403);
    assert.equal(await other.text(), 'Solo chi ha fatto la segnalazione può aggiungere la foto');
    const twice = await post(s.env, 'conFoto', auth);
    assert.equal(twice.status, 409);
    assert.equal(await twice.text(), 'La segnalazione ha già una foto');
    assert.equal((await post(s.env, 'assente', auth)).status, 404);
    assert.ok(!s.calls.some((c) => c.method === 'PATCH'));
  } finally {
    s.restore();
  }
});

test('POST: foto sopra 1 MB 413, non JPEG 415', async () => {
  const s = setup();
  try {
    s.reports.set('abc', { userId: 'utente-1' });
    const auth = await token();
    const big = await post(s.env, 'abc', auth, jpeg(1280, 853, 1_000_000));
    assert.equal(big.status, 413);
    assert.equal(await big.text(), 'Foto troppo grande (massimo 1 MB)');
    const justFits = jpeg(1280, 853, 1_000_000 - jpeg().length);
    assert.equal(justFits.length, 1_000_000);
    const wrongType = await post(s.env, 'abc', auth, jpeg(), 'image/png');
    assert.equal(wrongType.status, 415);
    assert.equal(await wrongType.text(), 'Serve una foto JPEG');
    assert.equal((await post(s.env, 'abc', auth, Buffer.from('non una foto'))).status, 415);
    // Esattamente 1 MB passa.
    assert.equal((await post(s.env, 'abc', auth, justFits)).status, 201);
  } finally {
    s.restore();
  }
});

test('POST: la decima foto del giorno passa, l\'undicesima 429', async () => {
  const s = setup();
  try {
    const auth = await token();
    for (let i = 0; i < 11; i++) s.reports.set(`r${i}`, { userId: 'utente-1' });
    for (let i = 0; i < 10; i++) assert.equal((await post(s.env, `r${i}`, auth)).status, 201, `foto ${i + 1}`);
    const eleventh = await post(s.env, 'r10', auth);
    assert.equal(eleventh.status, 429);
    assert.equal(await eleventh.text(), 'Hai già inviato 10 foto oggi: riprova domani');
    assert.ok(!fs.existsSync(fileOf(s, 'r10')));
  } finally {
    s.restore();
  }
});

test('POST: senza FOTO_DIR ogni metodo risponde 503', async () => {
  const s = setup({ FOTO_DIR: undefined });
  try {
    s.reports.set('abc', { userId: 'utente-1', hasPhoto: true });
    const auth = await token();
    for (const method of ['GET', 'POST', 'DELETE']) {
      const response = await call(s.env, method, 'abc', { auth, type: 'image/jpeg', body: method === 'POST' ? jpeg() : undefined });
      assert.equal(response.status, 503, method);
      assert.equal(await response.text(), 'Foto non disponibili ora');
    }
    assert.equal(s.calls.length, 0);
  } finally {
    s.restore();
  }
});

test('POST: spazio esaurito 503', async () => {
  // 3000 byte: la prima foto ci sta, la seconda no.
  const s = setup({ FOTO_MAX_GB: String(3000 / 1e9) });
  try {
    s.reports.set('uno', { userId: 'utente-1' });
    s.reports.set('due', { userId: 'utente-1' });
    const auth = await token();
    assert.equal((await post(s.env, 'uno', auth, jpeg(100, 100, 2000))).status, 201);
    const full = await post(s.env, 'due', auth, jpeg(100, 100, 2000));
    assert.equal(full.status, 503);
    assert.equal(await full.text(), 'Spazio per le foto esaurito: riprova più avanti');
    assert.ok(!fs.existsSync(fileOf(s, 'due')));
  } finally {
    s.restore();
  }
});

test('POST: se Firestore rifiuta la foto il file si cancella e risponde 503', async () => {
  const s = setup();
  try {
    s.reports.set('abc', { userId: 'utente-1' });
    s.state.patchStatus = 403;
    const response = await post(s.env, 'abc', await token());
    assert.equal(response.status, 503);
    assert.equal(await response.text(), 'Foto non salvata, riprova');
    assert.deepEqual(fs.readdirSync(s.env.FOTO_DIR), []);
  } finally {
    s.restore();
  }
});

/** Salva una foto con POST e restituisce l'ambiente pronto per i GET. */
async function withStoredPhoto(s, id, fields) {
  s.reports.set(id, { userId: 'utente-1' });
  assert.equal((await post(s.env, id, await token())).status, 201);
  s.reports.set(id, { userId: 'utente-1', hasPhoto: true, ...fields });
  s.calls.length = 0;
}

test('GET: foto pubblica con cache immutabile, Firestore letto una volta sola', async () => {
  const s = setup();
  try {
    await withStoredPhoto(s, 'abc', {});
    const first = await call(s.env, 'GET', 'abc');
    assert.equal(first.status, 200);
    assert.equal(first.headers.get('Content-Type'), 'image/jpeg');
    assert.equal(first.headers.get('Cache-Control'), 'public, max-age=31536000, immutable');
    assert.deepEqual(Buffer.from(await first.arrayBuffer()), jpeg());
    assert.equal((await call(s.env, 'GET', 'abc')).status, 200);
    assert.equal(s.calls.filter((c) => c.method === 'GET').length, 1);
    // Il GET pubblico non manda alcun token a Firestore.
    assert.ok(s.calls.every((c) => c.headers.Authorization === undefined));
  } finally {
    s.restore();
  }
});

test('GET: file mancante o foto non attiva 404', async () => {
  const s = setup();
  try {
    s.reports.set('senzafile', { userId: 'utente-1', hasPhoto: true });
    assert.equal((await call(s.env, 'GET', 'senzafile')).status, 404);
    s.reports.set('tolta', { userId: 'utente-1', hasPhoto: false });
    assert.equal((await call(s.env, 'GET', 'tolta')).status, 404);
    assert.equal((await call(s.env, 'GET', 'assente')).status, 404);
  } finally {
    s.restore();
  }
});

test('GET: foto nascosta solo per l\'autore e l\'amministratore, mai in cache', async () => {
  const s = setup();
  try {
    await withStoredPhoto(s, 'abc', { photoHidden: true });
    assert.equal((await call(s.env, 'GET', 'abc')).status, 404);
    assert.equal((await call(s.env, 'GET', 'abc', { auth: await token({ sub: 'altra-persona' }) })).status, 404);
    const author = await call(s.env, 'GET', 'abc', { auth: await token() });
    assert.equal(author.status, 200);
    assert.equal(author.headers.get('Cache-Control'), 'private, no-store');
    s.admins.add('amministratore');
    const admin = await call(s.env, 'GET', 'abc', { auth: await token({ sub: 'amministratore' }) });
    assert.equal(admin.status, 200);
    assert.equal(admin.headers.get('Cache-Control'), 'private, no-store');
    // Un ospite (account anonimo) non è né l'autore né un amministratore.
    const guest = await token({ sub: 'ospite', firebase: { sign_in_provider: 'anonymous' } });
    assert.equal((await call(s.env, 'GET', 'abc', { auth: guest })).status, 404);
  } finally {
    s.restore();
  }
});

test('DELETE: il file si cancella solo se la foto non è più in uso', async () => {
  const s = setup();
  try {
    await withStoredPhoto(s, 'abc', {});
    const auth = await token();
    const inUse = await call(s.env, 'DELETE', 'abc', { auth });
    assert.equal(inUse.status, 409);
    assert.ok(fs.existsSync(fileOf(s, 'abc')));

    // L'amministratore ha tolto la foto: hasPhoto false, il file resta finché non si cancella.
    s.reports.set('abc', { userId: 'utente-1', hasPhoto: false, foto: { file: 'abc.jpg' } });
    assert.equal((await call(s.env, 'DELETE', 'abc', { auth })).status, 204);
    assert.ok(!fs.existsSync(fileOf(s, 'abc')));
    // Ripetuto: nessun errore.
    assert.equal((await call(s.env, 'DELETE', 'abc', { auth })).status, 204);
    // Segnalazione che non esiste più.
    assert.equal((await call(s.env, 'DELETE', 'sparita', { auth })).status, 204);
    assert.equal((await call(s.env, 'DELETE', 'abc', {})).status, 401);
  } finally {
    s.restore();
  }
});

test('la segnalazione in memoria dura 30 secondi', async () => {
  assert.equal(REPORT_CACHE_MS, 30_000);
  const s = setup();
  try {
    await withStoredPhoto(s, 'abc', {});
    const get = (now) => handleFoto(new Request('https://api.example/api/foto/abc'), s.env, 'abc', {}, now);
    const t0 = Date.now();
    assert.equal((await get(t0)).status, 200);
    assert.equal((await get(t0 + 29_000)).status, 200);
    assert.equal(s.calls.filter((c) => c.method === 'GET').length, 1);
    assert.equal((await get(t0 + 31_000)).status, 200);
    assert.equal(s.calls.filter((c) => c.method === 'GET').length, 2);
  } finally {
    s.restore();
  }
});

test('GET: le risposte hanno X-Content-Type-Options nosniff', async () => {
  const s = setup();
  try {
    await withStoredPhoto(s, 'abc', {});
    assert.equal((await call(s.env, 'GET', 'abc')).headers.get('X-Content-Type-Options'), 'nosniff');
    assert.equal((await call(s.env, 'GET', 'assente')).headers.get('X-Content-Type-Options'), 'nosniff');
  } finally {
    s.restore();
  }
});

test('GET: senza il file risponde 404 senza leggere Firestore', async () => {
  const s = setup();
  try {
    s.reports.set('senzafile', { userId: 'utente-1', hasPhoto: true });
    const response = await call(s.env, 'GET', 'senzafile');
    assert.equal(response.status, 404);
    assert.equal(s.calls.length, 0);
  } finally {
    s.restore();
  }
});

test('POST: due richieste insieme per la stessa foto, una sola passa', async () => {
  const s = setup();
  try {
    s.reports.set('abc', { userId: 'utente-1' });
    const auth = await token();
    const [a, b] = await Promise.all([post(s.env, 'abc', auth), post(s.env, 'abc', auth)]);
    assert.deepEqual([a.status, b.status].sort(), [201, 409]);
    assert.equal(s.calls.filter((c) => c.method === 'PATCH').length, 1);
    assert.deepEqual(fs.readdirSync(s.env.FOTO_DIR), ['abc.jpg']);
    // Finita la prima, l'id è di nuovo libero (la segnalazione ora ha la foto).
    s.reports.set('abc', { userId: 'utente-1', hasPhoto: true, foto: { file: 'abc.jpg' } });
    assert.equal((await post(s.env, 'abc', auth)).status, 409);
  } finally {
    s.restore();
  }
});

test('POST: attach fallito ma la segnalazione ha già la foto: il file resta', async () => {
  const s = setup();
  try {
    s.reports.set('abc', { userId: 'utente-1' });
    s.state.patchStatus = 503;
    // La scrittura è arrivata a Firestore, ma la risposta si è persa.
    s.state.onPatch = (id) => s.reports.set(id, { userId: 'utente-1', hasPhoto: true, foto: { file: `${id}.jpg` } });
    const response = await post(s.env, 'abc', await token());
    assert.equal(response.status, 503);
    assert.deepEqual(fs.readdirSync(s.env.FOTO_DIR), ['abc.jpg']);
  } finally {
    s.restore();
  }
});

test('POST: attach fallito e riletta senza foto: il file si cancella; se la rilettura non risponde resta', async () => {
  const s = setup();
  try {
    s.reports.set('abc', { userId: 'utente-1' });
    s.state.patchStatus = 503;
    // Dopo il rifiuto la segnalazione non si legge più: meglio un file in più che uno in meno.
    s.state.onPatch = (id) => s.reports.delete(id);
    const response = await post(s.env, 'abc', await token());
    assert.equal(response.status, 503);
    assert.deepEqual(fs.readdirSync(s.env.FOTO_DIR), []);

    // Se la rilettura non risponde non si sa: il file resta.
    s.reports.set('def', { userId: 'utente-1' });
    s.state.onPatch = () => {
      s.state.failGet = true;
    };
    const unknown = await post(s.env, 'def', await token());
    assert.equal(unknown.status, 503);
    assert.deepEqual(fs.readdirSync(s.env.FOTO_DIR), ['def.jpg']);
  } finally {
    s.restore();
  }
});

test('maxFotoBytes: FOTO_MAX_GB non numerico o non positivo vale 5', () => {
  assert.equal(maxFotoBytes({}), 5e9);
  assert.equal(maxFotoBytes({ FOTO_MAX_GB: 'abc' }), 5e9);
  assert.equal(maxFotoBytes({ FOTO_MAX_GB: '0' }), 5e9);
  assert.equal(maxFotoBytes({ FOTO_MAX_GB: '-3' }), 5e9);
  assert.equal(maxFotoBytes({ FOTO_MAX_GB: '' }), 5e9);
  assert.equal(maxFotoBytes({ FOTO_MAX_GB: '2' }), 2e9);
});

test('POST: con FOTO_MAX_GB non valido la foto si salva', async () => {
  for (const value of ['abc', '0', '-1']) {
    const s = setup({ FOTO_MAX_GB: value });
    try {
      s.reports.set('abc', { userId: 'utente-1' });
      assert.equal((await post(s.env, 'abc', await token())).status, 201, value);
    } finally {
      s.restore();
    }
  }
});
