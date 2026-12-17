// Servizio intermedio di FreeWay (lo esegue server.mjs): tiene le chiavi di
// TomTom e HERE, che nell'app finirebbero nel codice pubblico del sito.
//
// Risponde solo a chi ha fatto l'accesso con un account (email o Google):
// l'app manda il token di Firebase («Authorization: Bearer ...», vedi
// auth.mjs). L'ospite senza account e i vecchi account anonimi non passano.
//
//   GET /?points=lat,lon|lat,lon|...   traffico TomTom nei punti
//   GET /here/route?origin=&destination=[&via=lat,lng|...]
//                                       percorso pedonale HERE con le scale
//   GET /here/incidents?bbox=o,s,e,n    cantieri e chiusure HERE
//   GET /here/transit?origin=&destination=
//                                       mezzi accessibili HERE (formato MOTIS)
//   GET /here/search?q=&at=lat,lng      ricerca di indirizzi e luoghi HERE
//   POST|GET|DELETE /api/foto/<id>      foto delle segnalazioni (foto.mjs): salvate
//                                       in FOTO_DIR, solo sulla VM (senza: 503)
//   GET /health                         salute del server (senza accesso)
//
// Le richieste a HERE passano dai tetti di limits.mjs: per persona al giorno
// e per servizio al mese, sotto le soglie gratuite.
//
// Variabili (deploy/compose.yml per la VM, render.yaml per Render):
//   TOMTOM_KEY           segreto: chiave API di TomTom
//   HERE_API_KEY         segreto: chiave API di HERE
//   ALLOWED_ORIGINS      siti che possono usarlo, separati da virgole
//   FIREBASE_PROJECT_ID  progetto Firebase dei token accettati
//   FOTO_DIR, FOTO_MAX_GB cartella delle foto e spazio massimo in GB (foto.mjs)
//   LIMITE_*             tetti (vedi limits.mjs)
//   CONTATORI            i contatori dei tetti (server.mjs)
//   STAFFETTA            solo su Render con VM_HEALTH_URL (server.mjs e
//                        standby.mjs): finché il server principale (la VM)
//                        risponde, la riserva non usa HERE né TomTom e
//                        risponde 503 «Riserva in attesa». Senza, come prima.

import { AuthError, bearerToken, googleKeys, verifyIdToken } from './auth.mjs';
import { handleFoto } from './foto.mjs';
import * as here from './here.mjs';
import { Contatori, limitsFrom } from './limits.mjs';

export { Contatori };

const TOMTOM_URL =
  'https://api.tomtom.com/traffic/services/4/flowSegmentData/absolute/15/json';

/** Punti al massimo per richiesta: tiene basso il consumo della quota. */
export const MAX_POINTS = 18;

/** Secondi per cui si riusa la risposta di TomTom per lo stesso punto. */
export const CACHE_SECONDS = 120;

/** Legge "lat,lon|lat,lon"; i punti non validi vengono scartati. */
export function parsePoints(param) {
  if (typeof param !== 'string' || param.length === 0) return [];
  const points = [];
  for (const part of param.split('|').slice(0, MAX_POINTS)) {
    const [lat, lon] = part.split(',').map(Number);
    if (!Number.isFinite(lat) || !Number.isFinite(lon)) continue;
    if (lat < -90 || lat > 90 || lon < -180 || lon > 180) continue;
    // Circa un metro di precisione: basta, e aiuta la cache.
    points.push({ lat: Math.round(lat * 1e5) / 1e5, lon: Math.round(lon * 1e5) / 1e5 });
  }
  return points;
}

/** Metri tra un punto e la linea della strada ([{latitude, longitude}]). */
export function distanceToLine(lat, lon, coords) {
  if (!Array.isArray(coords) || coords.length === 0) return Infinity;
  const mPerDegLat = 111320;
  const mPerDegLon = 111320 * Math.cos((lat * Math.PI) / 180);
  const xy = (c) => [(c.longitude - lon) * mPerDegLon, (c.latitude - lat) * mPerDegLat];
  let best = Infinity;
  for (let i = 0; i < coords.length; i++) {
    const [ax, ay] = xy(coords[i]);
    if (i === coords.length - 1 && coords.length > 1) break;
    const [bx, by] = coords.length === 1 ? [ax, ay] : xy(coords[i + 1]);
    const dx = bx - ax;
    const dy = by - ay;
    const len2 = dx * dx + dy * dy;
    const t = len2 === 0 ? 0 : Math.max(0, Math.min(1, -(ax * dx + ay * dy) / len2));
    best = Math.min(best, Math.hypot(ax + t * dx, ay + t * dy));
  }
  return best;
}

/** Riduce la risposta di TomTom a quello che serve all'app. */
export function summarize(lat, lon, json) {
  const data = json && json.flowSegmentData;
  if (!data) return null;
  const frc = Number(String(data.frc ?? '').replace('FRC', ''));
  if (!Number.isFinite(frc)) return null;
  return {
    lat,
    lon,
    frc,
    currentSpeed: Number(data.currentSpeed) || 0,
    freeFlowSpeed: Number(data.freeFlowSpeed) || 0,
    confidence: Number(data.confidence) || 0,
    roadClosure: data.roadClosure === true,
    distance: Math.round(distanceToLine(lat, lon, data.coordinates?.coordinate)),
  };
}

/** L'origine della richiesta è tra i siti ammessi. */
export function allowedOrigin(origin, allowed) {
  if (!origin) return null;
  const list = String(allowed ?? '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
  return list.includes(origin) ? origin : null;
}

function corsHeaders(origin) {
  // Senza Origin (app Android, sentinella) non servono intestazioni CORS.
  if (!origin) return {};
  return {
    'Access-Control-Allow-Origin': origin,
    'Access-Control-Allow-Methods': 'GET, POST, DELETE, OPTIONS',
    'Access-Control-Allow-Headers': 'Authorization, Content-Type',
    'Access-Control-Max-Age': '86400',
    Vary: 'Origin',
  };
}

function textResponse(status, message, origin) {
  return new Response(message, { status, headers: corsHeaders(origin) });
}

function jsonResponse(body, origin) {
  return new Response(JSON.stringify(body), {
    headers: { ...corsHeaders(origin), 'Content-Type': 'application/json' },
  });
}

async function flowAt(point, env, ctx) {
  const url = `${TOMTOM_URL}?point=${point.lat},${point.lon}&unit=KMPH`;
  const cache = typeof caches === 'undefined' ? null : caches.default;
  const key = new Request(`https://cache.freeway.invalid/flow/${point.lat},${point.lon}`);
  if (cache) {
    const hit = await cache.match(key);
    if (hit) return hit.json();
  }
  const response = await fetch(`${url}&key=${encodeURIComponent(env.TOMTOM_KEY)}`);
  if (!response.ok) return null;
  const summary = summarize(point.lat, point.lon, await response.json());
  if (cache && summary) {
    const stored = new Response(JSON.stringify(summary), {
      headers: { 'Cache-Control': `max-age=${CACHE_SECONDS}`, 'Content-Type': 'application/json' },
    });
    ctx?.waitUntil?.(cache.put(key, stored));
  }
  return summary;
}

// --- HERE -------------------------------------------------------------------

const pointParam = (params, name) => here.parsePoint(params.get(name));

/**
 * Per ogni indirizzo: servizio da contare, secondi di memoria e come
 * costruire la richiesta. build restituisce null con parametri non validi;
 * cacheKey non contiene mai la chiave.
 */
export const HERE_ENDPOINTS = {
  '/here/route': {
    service: 'routing',
    ttl: 600,
    parse: here.parseRoutes,
    build(params) {
      const origin = pointParam(params, 'origin');
      const destination = pointParam(params, 'destination');
      const rawVia = params.get('via');
      const via = rawVia ? rawVia.split('|').map(here.parsePoint) : [];
      if (!origin || !destination || via.length > here.MAX_VIA || via.some((p) => !p)) return null;
      return {
        cacheKey: `route/${origin}/${destination}/${via.join('/')}`,
        url: (key) => here.routeUrl(origin, destination, via, key),
      };
    },
  },
  '/here/incidents': {
    service: 'traffic',
    ttl: 120,
    parse: here.parseIncidents,
    build(params) {
      const bbox = here.parseBbox(params.get('bbox'));
      if (!bbox) return null;
      return { cacheKey: `incidents/${bbox.join(',')}`, url: (key) => here.incidentsUrl(bbox, key) };
    },
  },
  '/here/transit': {
    service: 'transit',
    ttl: 120,
    parse: here.parseTransit,
    build(params) {
      const origin = pointParam(params, 'origin');
      const destination = pointParam(params, 'destination');
      if (!origin || !destination) return null;
      return {
        cacheKey: `transit/${origin}/${destination}`,
        url: (key) => here.transitUrl(origin, destination, key),
      };
    },
  },
  '/here/search': {
    service: 'search',
    ttl: 86400,
    parse: here.parseSearch,
    build(params) {
      const query = (params.get('q') ?? '').trim();
      const at = pointParam(params, 'at');
      if (query.length < 2 || query.length > 100 || !at) return null;
      // La zona conta a circa 10 km, come la memoria della ricerca nell'app.
      const zone = at.map((v) => v.toFixed(1)).join(',');
      return {
        cacheKey: `search/${encodeURIComponent(query.toLowerCase())}/${zone}`,
        url: (key) => here.searchUrl(query, at, key),
      };
    },
  },
};

/** Conta la richiesta; senza contatori HERE resta spento. */
async function countRequest(env, body) {
  if (!env.CONTATORI) return { ok: false, reason: 'mese' };
  try {
    const stub = env.CONTATORI.get(env.CONTATORI.idFromName('freeway'));
    const response = await stub.fetch('https://contatori.invalid/consume', {
      method: 'POST',
      body: JSON.stringify(body),
    });
    if (!response.ok) return { ok: false, reason: 'mese' };
    return await response.json();
  } catch {
    return { ok: false, reason: 'mese' };
  }
}

async function handleHere(endpoint, url, env, ctx, uid, origin) {
  if (!env.HERE_API_KEY) return textResponse(503, 'Chiave HERE mancante', origin);
  const request = endpoint.build(url.searchParams);
  if (!request) return textResponse(400, 'Parametri non validi', origin);

  const cache = typeof caches === 'undefined' ? null : caches.default;
  const cacheKey = new Request(`https://cache.freeway.invalid/here/${request.cacheKey}`);
  if (cache) {
    const hit = await cache.match(cacheKey);
    // Una risposta già in memoria non costa nulla e non si conta.
    if (hit) return jsonResponse(await hit.json(), origin);
  }

  const limits = limitsFrom(env);
  const verdict = await countRequest(env, {
    user: uid,
    service: endpoint.service,
    perUserDay: limits.perUserDay,
    perMonth: limits.perMonth[endpoint.service],
  });
  if (!verdict.ok) {
    return verdict.reason === 'utente'
      ? textResponse(429, 'Richieste di oggi finite: riprova domani', origin)
      : textResponse(503, 'Tetto mensile raggiunto', origin);
  }

  // Errori di HERE: 503, non 502. Per l'app 500, 502 e 504 vogliono dire
  // «server giù» (proxy o container fermi) e la fanno passare alla riserva,
  // che però chiederebbe allo stesso HERE; un 503 è un rifiuto vero e l'app
  // usa i servizi gratuiti di sempre.
  let body;
  try {
    const response = await fetch(request.url(env.HERE_API_KEY));
    if (!response.ok) return textResponse(503, `HERE non disponibile (${response.status})`, origin);
    body = endpoint.parse(await response.json());
  } catch {
    return textResponse(503, 'HERE non disponibile', origin);
  }
  if (cache) {
    const stored = new Response(JSON.stringify(body), {
      headers: { 'Cache-Control': `max-age=${endpoint.ttl}`, 'Content-Type': 'application/json' },
    });
    ctx?.waitUntil?.(cache.put(cacheKey, stored));
  }
  return jsonResponse(body, origin);
}

async function handleTomTom(url, env, ctx, origin) {
  if (!env.TOMTOM_KEY) return textResponse(503, 'Chiave TomTom mancante', origin);
  const points = parsePoints(url.searchParams.get('points'));
  if (points.length === 0) return textResponse(400, 'Nessun punto valido', origin);
  const results = await Promise.all(points.map((p) => flowAt(p, env, ctx).catch(() => null)));
  return jsonResponse({ points: results }, origin);
}

export default {
  async fetch(request, env, ctx) {
    // Salute del server, per la sentinella e per il risveglio di Render
    // dall'app: senza accesso, nessun dato e nessuna chiave, solo quali
    // servizi sono configurati. Leggibile da qualunque sito (CORS «*»): nel
    // browser, senza questa intestazione, il GET /health di risveglio
    // (lib/services/api_endpoints.dart) fallirebbe sempre. Niente credenziali.
    if (new URL(request.url).pathname === '/health') {
      return new Response(
        JSON.stringify({
          ok: true,
          server: env.SERVER_NAME ?? null,
          here: Boolean(env.HERE_API_KEY),
          tomtom: Boolean(env.TOMTOM_KEY),
          contatori: Boolean(env.CONTATORI),
          // Stato della staffetta (stats() di standby.mjs): null sulla VM e
          // ovunque manchi VM_HEALTH_URL. Solo stato e orari, mai l'indirizzo.
          staffetta: env.STAFFETTA ? env.STAFFETTA.stats() : null,
        }),
        {
          headers: {
            'Content-Type': 'application/json',
            'Cache-Control': 'no-store',
            'Access-Control-Allow-Origin': '*',
          },
        },
      );
    }
    // I browser mandano il sito di provenienza: solo quelli ammessi. L'app
    // Android non lo manda: passa, perché sotto serve comunque un account.
    const sentOrigin = request.headers.get('Origin');
    const origin = sentOrigin ? allowedOrigin(sentOrigin, env.ALLOWED_ORIGINS) : '';
    if (sentOrigin && !origin) return new Response('Origine non ammessa', { status: 403 });
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: corsHeaders(origin) });
    }

    // Foto delle segnalazioni: prima della staffetta (la riserva senza disco
    // risponde da sola 503 «Foto non disponibili ora») e del 405 (qui si usano
    // anche POST e DELETE). Il controllo dell'account lo fa foto.mjs: il GET è
    // pubblico.
    const url = new URL(request.url);
    if (url.pathname.startsWith('/api/foto/')) {
      return handleFoto(request, env, url.pathname.slice('/api/foto/'.length), corsHeaders(origin));
    }
    if (request.method !== 'GET') return textResponse(405, 'Metodo non ammesso', origin);

    const endpoint = HERE_ENDPOINTS[url.pathname];
    if (url.pathname !== '/' && !endpoint) return textResponse(404, 'Indirizzo sconosciuto', origin);

    // Staffetta (standby.mjs, solo su Render con VM_HEALTH_URL): finché il
    // server principale risponde, la riserva non usa HERE né TomTom. Sta prima
    // della verifica del token: la richiesta non si conta (i contatori restano
    // fermi), non scarica le chiavi di Google e non chiama nessun servizio, e
    // l'app con un 503 passa subito ai servizi gratuiti. Non dice nulla
    // dell'account di chi chiede, quindi non serve verificarlo prima.
    if (env.STAFFETTA && !env.STAFFETTA.active) {
      return textResponse(503, 'Riserva in attesa: il server principale risponde', origin);
    }

    // Solo chi ha un account: niente ospiti, niente account anonimi.
    let uid;
    try {
      const token = bearerToken(request);
      if (!token) throw new AuthError(401, 'Accesso richiesto');
      ({ uid } = await verifyIdToken(token, env.FIREBASE_PROJECT_ID, { keys: await googleKeys() }));
    } catch (e) {
      const status = e instanceof AuthError ? e.status : 503;
      return textResponse(status, e instanceof AuthError ? e.message : 'Accesso non verificabile', origin);
    }

    if (endpoint) return handleHere(endpoint, url, env, ctx, uid, origin);
    return handleTomTom(url, env, ctx, origin);
  },
};
