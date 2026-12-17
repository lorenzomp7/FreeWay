// Foto delle segnalazioni sulla VM (worker.mjs, rotta /api/foto/<id>).
//
//   POST   /api/foto/<id>   salva la foto (JPEG, al massimo 1 MB) di una propria
//                           segnalazione e la attacca al documento di Firestore
//   GET    /api/foto/<id>   la foto, senza account (nascosta: solo autore e
//                           amministratore)
//   DELETE /api/foto/<id>   cancella il file se la foto non è più in uso
//
// I file stanno in FOTO_DIR (un volume della VM), come <id>.jpg, e occupano al
// massimo FOTO_MAX_GB. Senza FOTO_DIR (Render) ogni richiesta riceve 503. Il
// server non ha chiavi di servizio: scrive su Firestore con il token di chi
// chiede (firestore.mjs), quindi valgono le regole di firestore.rules.

import fs from 'node:fs';
import path from 'node:path';

import { AuthError, bearerToken, googleKeys, verifyIdToken } from './auth.mjs';
import { attachPhoto, getReport, isAdmin } from './firestore.mjs';
import { DEFAULTS } from './limits.mjs';

/** Gli id delle segnalazioni di Firestore. */
export const FOTO_ID = /^[A-Za-z0-9]{1,40}$/;

/** Dimensione massima di una foto. */
export const MAX_FOTO_BYTES = 1_000_000;

/**
 * Millisecondi per cui si ricorda una segnalazione letta da Firestore: poco,
 * perché una foto nascosta o tolta smetta presto di essere servita.
 */
export const REPORT_CACHE_MS = 30 * 1000;

/** Spazio massimo per le foto in byte: FOTO_MAX_GB, se è un numero positivo, altrimenti 5 GB. */
export function maxFotoBytes(env) {
  const gb = Number(env.FOTO_MAX_GB);
  return (Number.isFinite(gb) && gb > 0 ? gb : 5) * 1e9;
}

/** Lato più lungo accettato nei campi larghezza e altezza (come le regole). */
const MAX_SIDE = 10000;

/**
 * Larghezza e altezza di un JPEG ({larghezza, altezza}) lette dal primo
 * marcatore SOFn, o null se [buf] non è un JPEG.
 */
export function jpegInfo(buf) {
  if (!buf || buf.length < 4 || buf[0] !== 0xff || buf[1] !== 0xd8) return null;
  let i = 2;
  while (i + 3 < buf.length) {
    if (buf[i] !== 0xff) return null;
    const marker = buf[i + 1];
    if (marker === 0xff) {
      i++;
      continue;
    }
    if (marker === 0x01 || (marker >= 0xd0 && marker <= 0xd9)) {
      i += 2;
      continue;
    }
    if (marker === 0xda) return null;
    const length = (buf[i + 2] << 8) | buf[i + 3];
    if (length < 2) return null;
    const isSof = marker >= 0xc0 && marker <= 0xcf && marker !== 0xc4 && marker !== 0xc8 && marker !== 0xcc;
    if (isSof) {
      if (i + 9 > buf.length) return null;
      const altezza = (buf[i + 5] << 8) | buf[i + 6];
      const larghezza = (buf[i + 7] << 8) | buf[i + 8];
      if (altezza === 0 || larghezza === 0) return null;
      return { larghezza, altezza };
    }
    i += 2 + length;
  }
  return null;
}

/** Segnalazioni lette da Firestore di recente (solo quelle con foto). */
const reports = new Map();

/** Dimentica le segnalazioni in memoria (per i test). */
export function resetFotoCache() {
  reports.clear();
}

/** Ids con un salvataggio in corso: due POST insieme per la stessa foto non si mescolano. */
const inFlight = new Set();

async function cachedReport(projectId, id, now) {
  const hit = reports.get(id);
  if (hit && hit.expires > now) return hit.data;
  const data = await getReport(projectId, id);
  if (data && data.hasPhoto === true) reports.set(id, { data, expires: now + REPORT_CACHE_MS });
  else reports.delete(id);
  return data;
}

/** Somma delle dimensioni dei file in [dir]. */
async function usedBytes(dir) {
  let total = 0;
  for (const name of await fs.promises.readdir(dir)) {
    try {
      total += (await fs.promises.stat(path.join(dir, name))).size;
    } catch {
      // File sparito nel frattempo.
    }
  }
  return total;
}

/** Conta una foto di [uid] ai tetti di limits.mjs; restituisce { ok, reason }. */
async function countPhoto(env, uid) {
  if (!env.CONTATORI) return { ok: false, reason: 'mese' };
  try {
    const stub = env.CONTATORI.get(env.CONTATORI.idFromName('freeway'));
    const response = await stub.fetch('https://contatori.invalid/consume', {
      method: 'POST',
      body: JSON.stringify({
        user: uid,
        service: 'foto',
        perUserDay: DEFAULTS.fotoPerUserDay,
        perMonth: Number.MAX_SAFE_INTEGER,
      }),
    });
    if (!response.ok) return { ok: false, reason: 'mese' };
    return await response.json();
  } catch {
    return { ok: false, reason: 'mese' };
  }
}

/**
 * Risponde a una richiesta di /api/foto/<[id]>. [cors] sono le intestazioni
 * CORS già pronte per l'origine della richiesta (worker.mjs).
 */
export async function handleFoto(request, env, id, cors = {}, now = Date.now()) {
  const reply = (status, message, extra = {}) => new Response(message, { status, headers: { ...cors, ...extra } });
  if (!FOTO_ID.test(id)) return reply(400, 'Identificativo non valido');
  if (!env.FOTO_DIR) return reply(503, 'Foto non disponibili ora');
  if (request.method === 'GET') {
    const replyGet = (status, message, extra = {}) =>
      reply(status, message, { 'X-Content-Type-Options': 'nosniff', ...extra });
    return getFoto(request, env, id, replyGet, now);
  }
  if (request.method !== 'POST' && request.method !== 'DELETE') return reply(405, 'Metodo non ammesso');

  // POST e DELETE: serve un account.
  let uid;
  const idToken = bearerToken(request);
  try {
    if (!idToken) throw new AuthError(401, 'Accesso richiesto');
    ({ uid } = await verifyIdToken(idToken, env.FIREBASE_PROJECT_ID, { keys: await googleKeys() }));
  } catch (e) {
    return e instanceof AuthError ? reply(e.status, e.message) : reply(503, 'Accesso non verificabile');
  }
  return request.method === 'POST'
    ? postFoto(request, env, id, uid, idToken, reply)
    : deleteFoto(env, id, idToken, reply);
}

async function postFoto(request, env, id, uid, idToken, reply) {
  const type = (request.headers.get('Content-Type') ?? '').split(';')[0].trim().toLowerCase();
  const body = Buffer.from(await request.arrayBuffer());
  const info = type === 'image/jpeg' ? jpegInfo(body) : null;
  if (!info) return reply(415, 'Serve una foto JPEG');
  if (body.length > MAX_FOTO_BYTES) return reply(413, 'Foto troppo grande (massimo 1 MB)');
  if (info.larghezza > MAX_SIDE || info.altezza > MAX_SIDE) return reply(415, 'Serve una foto JPEG');

  // L'id si prenota prima di leggere Firestore: due POST insieme non passano
  // entrambi il controllo «ha già una foto».
  if (inFlight.has(id)) return reply(409, 'La segnalazione ha già una foto');
  inFlight.add(id);
  try {
    let report;
    try {
      report = await getReport(env.FIREBASE_PROJECT_ID, id);
    } catch {
      return reply(503, 'Foto non salvata, riprova');
    }
    if (!report) return reply(404, 'Segnalazione non trovata');
    if (report.userId !== uid) return reply(403, 'Solo chi ha fatto la segnalazione può aggiungere la foto');
    if (report.hasPhoto === true || report.foto) return reply(409, 'La segnalazione ha già una foto');

    const dir = env.FOTO_DIR;
    await fs.promises.mkdir(dir, { recursive: true });
    if ((await usedBytes(dir)) + body.length > maxFotoBytes(env)) {
      return reply(503, 'Spazio per le foto esaurito: riprova più avanti');
    }
    const verdict = await countPhoto(env, uid);
    if (!verdict.ok) {
      return verdict.reason === 'utente'
        ? reply(429, `Hai già inviato ${DEFAULTS.fotoPerUserDay} foto oggi: riprova domani`)
        : reply(503, 'Foto non disponibili ora');
    }

    const file = path.join(dir, `${id}.jpg`);
    const tmp = `${file}.tmp`;
    try {
      await fs.promises.writeFile(tmp, body);
      await fs.promises.rename(tmp, file);
    } catch {
      await fs.promises.rm(tmp, { force: true }).catch(() => {});
      return reply(503, 'Foto non salvata, riprova');
    }
    const attached = await attachPhoto(env.FIREBASE_PROJECT_ID, id, idToken, {
      file: `${id}.jpg`,
      larghezza: info.larghezza,
      altezza: info.altezza,
    });
    if (!attached) {
      await removeUnlessAttached(env, id, file);
      return reply(503, 'Foto non salvata, riprova');
    }
    reports.delete(id);
    return reply(201, JSON.stringify({ file: `${id}.jpg`, larghezza: info.larghezza, altezza: info.altezza }), {
      'Content-Type': 'application/json',
    });
  } finally {
    inFlight.delete(id);
  }
}

/**
 * Dopo una scrittura su Firestore non riuscita cancella [file], ma solo dopo
 * aver riletto la segnalazione: se ha già la foto (la scrittura era arrivata e
 * si è persa la risposta) o se non si riesce a leggerla, il file resta.
 */
async function removeUnlessAttached(env, id, file) {
  try {
    const report = await getReport(env.FIREBASE_PROJECT_ID, id);
    if (report && (report.hasPhoto === true || report.foto)) return;
  } catch {
    return;
  }
  await fs.promises.rm(file, { force: true }).catch(() => {});
}

async function getFoto(request, env, id, reply, now) {
  // Senza il file non serve leggere Firestore.
  try {
    await fs.promises.access(path.join(env.FOTO_DIR, `${id}.jpg`));
  } catch {
    return reply(404, 'Foto non trovata');
  }
  let report;
  try {
    report = await cachedReport(env.FIREBASE_PROJECT_ID, id, now);
  } catch {
    return reply(503, 'Foto non disponibili ora');
  }
  if (!report || report.hasPhoto !== true) return reply(404, 'Foto non trovata');

  const hidden = report.photoHidden === true;
  if (hidden) {
    // Nascosta in attesa di controllo: solo l'autore e l'amministratore.
    let allowed = false;
    const idToken = bearerToken(request);
    if (idToken) {
      try {
        const { uid } = await verifyIdToken(idToken, env.FIREBASE_PROJECT_ID, { keys: await googleKeys() });
        allowed = uid === report.userId || (await isAdmin(env.FIREBASE_PROJECT_ID, uid, idToken));
      } catch {
        allowed = false;
      }
    }
    if (!allowed) return reply(404, 'Foto non trovata');
  }

  let data;
  try {
    data = await fs.promises.readFile(path.join(env.FOTO_DIR, `${id}.jpg`));
  } catch {
    return reply(404, 'Foto non trovata');
  }
  return reply(200, data, {
    'Content-Type': 'image/jpeg',
    'Cache-Control': hidden ? 'private, no-store' : 'public, max-age=31536000, immutable',
  });
}

async function deleteFoto(env, id, idToken, reply) {
  let report;
  try {
    report = await getReport(env.FIREBASE_PROJECT_ID, id, idToken);
  } catch {
    return reply(503, 'Foto non cancellata, riprova');
  }
  // Il file serve ancora finché la segnalazione esiste con la foto attiva.
  if (report && report.hasPhoto === true) return reply(409, 'La foto è ancora in uso');
  try {
    await fs.promises.rm(path.join(env.FOTO_DIR, `${id}.jpg`), { force: true });
  } catch {
    return reply(503, 'Foto non cancellata, riprova');
  }
  reports.delete(id);
  return reply(204, null);
}
