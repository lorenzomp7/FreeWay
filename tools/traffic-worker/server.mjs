// Server Node di FreeWay: esegue worker.mjs (accesso obbligatorio, tetti,
// HERE e TomTom) sulla VM Oracle (deploy/) e su Render (render.yaml).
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
// HERE_API_KEY e TOMTOM_KEY e il nome del server SERVER_NAME ("vm" o
// "render"), mostrato da /health.

import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { Contatori } from './limits.mjs';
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

/** L'ambiente del Worker dalle variabili del processo, con i contatori su [storage]. */
export function workerEnv(vars, storage) {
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
  };
}

/** Il server HTTP: ogni richiesta passa a worker.mjs. */
export function createServer(env) {
  return http.createServer(async (req, res) => {
    try {
      const headers = new Headers();
      for (const [k, v] of Object.entries(req.headers)) {
        if (typeof v === 'string') headers.set(k, v);
      }
      const request = new Request(new URL(req.url ?? '/', 'http://freeway.local'), {
        method: req.method,
        headers,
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
  const env = workerEnv(process.env, new FileStorage(path.join(dir, 'contatori.json')));
  const port = Number(process.env.PORT ?? 8787);
  createServer(env).listen(port, () => {
    console.log(`FreeWay API (${process.env.SERVER_NAME ?? 'locale'}) sulla porta ${port}`);
  });
  for (const signal of ['SIGTERM', 'SIGINT']) process.on(signal, () => process.exit(0));
}
