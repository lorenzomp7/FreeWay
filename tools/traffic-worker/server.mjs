// Server Node di FreeWay: esegue worker.mjs (accesso obbligatorio, tetti,
// HERE, TomTom e openrouteservice) sulla VM Oracle (deploy/) e su Render (render.yaml).
//
//   PORT=8787 DATA_DIR=./data HERE_API_KEY=... node server.mjs
//
// worker.mjs è scritto con le interfacce dei Worker (Request, Response,
// caches, Durable Object); qui le si fornisce così:
//   - i contatori dei tetti stanno in un file JSON in
//     DATA_DIR, riscritto a ogni richiesta contata. Un solo processo li usa
//     e le richieste ai contatori passano in fila una alla volta, come in un
//     contatore unico: due persone insieme non superano il tetto;
//   - la memoria delle risposte (caches.default) è in RAM.
// Variabili (deploy/compose.yml per la VM, render.yaml per Render):
// ALLOWED_ORIGINS, FIREBASE_PROJECT_ID, LIMITE_* (limits.mjs), i segreti
// HERE_API_KEY, TOMTOM_KEY e ORS_API_KEY e il nome del server SERVER_NAME ("vm" o
// "render"), mostrato da /health.
//
// Staffetta (standby.mjs), solo su Render: VM_HEALTH_URL è l'indirizzo della
// /health della VM (lo scrive il workflow «Staffetta HERE su Render», mai nella
// repo). Con questa variabile il server è la riserva: controlla la VM subito
// all'avvio e poi ogni STANDBY_CHECK_MS, e risponde con HERE, TomTom e openrouteservice solo
// quando la VM non risponde da STANDBY_DOWN_MS; torna in attesa quando la VM
// risponde di nuovo da STANDBY_UP_MS (ogni controllo dura al massimo
// STANDBY_TIMEOUT_MS). Il controllo è una richiesta in uscita con un timer
// .unref(): non tiene sveglio Render, che si addormenta lo stesso dopo 15 min
// senza richieste in arrivo. Senza VM_HEALTH_URL (la VM) tutto come prima.

import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { Contatori } from './limits.mjs';
import { STANDBY_DEFAULTS, Standby } from './standby.mjs';
import worker from './worker.mjs';

/** Archivio chiave-valore su file (get, put, list, delete), letto da limits.mjs. */
export class FileStorage {
  constructor(file) {
    this.file = file;
    this.data = new Map();
    try {
      for (const [k, v] of Object.entries(JSON.parse(fs.readFileSync(file, 'utf8')))) this.data.set(k, v);
    } catch {
      // Primo avvio o file illeggibile: si riparte da zero.
    }
  }

  #save() {
    fs.mkdirSync(path.dirname(this.file), { recursive: true });
    const tmp = `${this.file}.tmp`;
    fs.writeFileSync(tmp, JSON.stringify(Object.fromEntries(this.data)));
    fs.renameSync(tmp, this.file);
  }

  async get(key) {
    return this.data.get(key);
  }

  async put(key, value) {
    if (typeof key === 'object') for (const [k, v] of Object.entries(key)) this.data.set(k, v);
    else this.data.set(key, value);
    this.#save();
  }

  async list({ prefix = '' } = {}) {
    return new Map([...this.data].filter(([k]) => k.startsWith(prefix)));
  }

  async delete(keys) {
    for (const k of [].concat(keys)) this.data.delete(k);
    this.#save();
  }
}

/** Memoria delle risposte in RAM, rispettando max-age; al massimo [limit] voci. */
export class MemoryCache {
  constructor(limit = 2000, now = () => Date.now()) {
    this.limit = limit;
    this.now = now;
    this.entries = new Map();
  }

  async match(request) {
    const key = typeof request === 'string' ? request : request.url;
    const hit = this.entries.get(key);
    if (!hit) return undefined;
    if (hit.expires <= this.now()) {
      this.entries.delete(key);
      return undefined;
    }
    return new Response(hit.body, { status: hit.status, headers: hit.headers });
  }

  async put(request, response) {
    const key = typeof request === 'string' ? request : request.url;
    const maxAge = Number(/max-age=(\d+)/.exec(response.headers.get('Cache-Control') ?? '')?.[1] ?? 0);
    if (!maxAge) return;
    const body = await response.text();
    this.entries.delete(key);
    this.entries.set(key, {
      body,
      status: response.status,
      headers: [...response.headers],
      expires: this.now() + maxAge * 1000,
    });
    while (this.entries.size > this.limit) this.entries.delete(this.entries.keys().next().value);
  }
}

/**
 * L'ambiente del Worker dalle variabili del processo, con i contatori su
 * [storage] e la staffetta [staffetta] (uno Standby, o null senza staffetta).
 */
export function workerEnv(vars, storage, staffetta = null) {
  const contatori = new Contatori({ storage });
  // Una richiesta ai contatori alla volta: lettura e scrittura non si mescolano.
  let queue = Promise.resolve();
  const inFila = (url, init) => {
    const run = queue.then(() => contatori.fetch(new Request(url, init)));
    queue = run.catch(() => {});
    return run;
  };
  return {
    ...vars,
    CONTATORI: {
      idFromName: (name) => name,
      get: () => ({ fetch: inFila }),
    },
    // Dopo ...vars: una variabile d'ambiente con lo stesso nome non la sostituisce.
    STAFFETTA: staffetta,
  };
}

/**
 * Avvia la staffetta se c'è VM_HEALTH_URL; senza restituisce null. Il
 * controllo della VM parte subito e poi ogni checkMs. Restituisce lo Standby
 * (per workerEnv) e stop() per fermare i controlli (usato dai test).
 * L'indirizzo della VM non finisce mai nei log.
 */
export function avviaStaffetta(vars, { log = console.log } = {}) {
  const url = vars.VM_HEALTH_URL?.trim();
  if (!url) return null;
  const standby = new Standby({
    checkMs: vars.STANDBY_CHECK_MS,
    downMs: vars.STANDBY_DOWN_MS,
    upMs: vars.STANDBY_UP_MS,
    timeoutMs: vars.STANDBY_TIMEOUT_MS,
  });
  let running = false;
  const controlla = async () => {
    // Un controllo lento (fino a timeoutMs) non si sovrappone al successivo.
    if (running) return;
    running = true;
    try {
      let ok = false;
      try {
        const r = await fetch(url, {
          signal: AbortSignal.timeout(standby.o.timeoutMs),
          headers: { 'User-Agent': 'FreeWay (server di riserva)' },
        });
        // Su solo se risponde come la /health di worker.mjs: un 200 con una
        // pagina HTML (p.es. un errore del proxy davanti alla VM) è giù.
        let body = null;
        if (r.ok) body = await r.json().catch(() => null);
        else await r.arrayBuffer().catch(() => {});
        ok = body?.ok === true;
      } catch {
        ok = false;
      }
      const act = standby.check(ok, Date.now());
      if (act === 'take') {
        log(
          `staffetta: il server principale non risponde da ${Math.round(standby.o.downMs / 1000)} s, ` +
            'la riserva risponde alle richieste HERE, TomTom e openrouteservice',
        );
      } else if (act === 'release') {
        log('staffetta: il server principale risponde di nuovo, la riserva torna in attesa');
      }
    } finally {
      running = false;
    }
  };
  log('staffetta: server di riserva, HERE, TomTom e openrouteservice solo se il server principale non risponde');
  controlla();
  // STANDBY_CHECK_MS=0 farebbe un controllo dopo l'altro: vale il predefinito.
  const timer = setInterval(controlla, standby.o.checkMs || STANDBY_DEFAULTS.checkMs);
  timer.unref();
  return { standby, stop: () => clearInterval(timer) };
}

/** Corpo massimo di una POST (le richieste di percorso, /ors). */
export const MAX_BODY_BYTES = 1_000_000;

/** Il corpo di [req], o null se supera [MAX_BODY_BYTES] (il resto si scarta). */
function readBody(req) {
  return new Promise((resolve, reject) => {
    if (Number(req.headers['content-length']) > MAX_BODY_BYTES) resolve(null);
    const chunks = [];
    let size = 0;
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > MAX_BODY_BYTES) {
        chunks.length = 0;
        resolve(null);
      } else {
        chunks.push(chunk);
      }
    });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

/** Il server HTTP: ogni richiesta passa a worker.mjs. */
export function createServer(env) {
  return http.createServer(async (req, res) => {
    try {
      const headers = new Headers();
      for (const [k, v] of Object.entries(req.headers)) {
        if (typeof v === 'string') headers.set(k, v);
      }
      // Il corpo si legge solo nelle POST (i percorsi ORS): oltre 1 MB si
      // risponde 413 subito, senza tenere in memoria il resto.
      let body;
      if (req.method === 'POST') {
        body = await readBody(req);
        if (!body) {
          res.writeHead(413, { 'Content-Type': 'text/plain', Connection: 'close' });
          res.end('Richiesta troppo grande (massimo 1 MB)');
          // Il resto del corpo si scarta, senza tenerlo in memoria.
          req.resume();
          return;
        }
      }
      const request = new Request(new URL(req.url ?? '/', 'http://freeway.local'), {
        method: req.method,
        headers,
        body,
      });
      const pending = [];
      const response = await worker.fetch(request, env, { waitUntil: (p) => pending.push(p) });
      res.writeHead(response.status, Object.fromEntries(response.headers));
      res.end(Buffer.from(await response.arrayBuffer()));
      await Promise.allSettled(pending);
    } catch {
      if (!res.headersSent) res.writeHead(500, { 'Content-Type': 'text/plain' });
      res.end('Errore interno');
    }
  });
}

// Avvio diretto: node server.mjs
if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  globalThis.caches = { default: new MemoryCache() };
  const dir = process.env.DATA_DIR ?? path.join(path.dirname(fileURLToPath(import.meta.url)), 'data');
  const staffetta = avviaStaffetta(process.env);
  const env = workerEnv(process.env, new FileStorage(path.join(dir, 'contatori.json')), staffetta?.standby ?? null);
  const port = Number(process.env.PORT ?? 8787);
  createServer(env).listen(port, () => {
    console.log(`FreeWay API (${process.env.SERVER_NAME ?? 'locale'}) sulla porta ${port}`);
  });
  for (const signal of ['SIGTERM', 'SIGINT']) process.on(signal, () => process.exit(0));
}
