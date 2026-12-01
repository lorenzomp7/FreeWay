// HERE per FreeWay: indirizzi delle richieste e risposte ridotte a quello che
// serve all'app. La chiave (HERE_API_KEY) la aggiunge solo il Worker e non
// compare mai nelle risposte.
//
//   percorso pedonale  Routing API v8, transportMode=pedestrian, con le scale
//   cantieri e chiusure Traffic API v7, incidents
//   mezzi pubblici     Public Transit API v8, accessibility=wheelchair
//   ricerca            Geocoding & Search API v7, discover

export const ROUTING_URL = 'https://router.hereapi.com/v8/routes';
export const INCIDENTS_URL = 'https://data.traffic.hereapi.com/v7/incidents';
export const TRANSIT_URL = 'https://transit.router.hereapi.com/v8/routes';
export const SEARCH_URL = 'https://discover.search.hereapi.com/v1/discover';

/** Tappe intermedie al massimo per un percorso. */
export const MAX_VIA = 5;

/** Lato massimo, in gradi, dell'area dei cantieri (circa 20 km). */
export const MAX_BBOX_DEGREES = 0.2;

// --- Flexible Polyline (formato di HERE) -----------------------------------

const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
const DECODING = new Map([...ALPHABET].map((c, i) => [c, i]));

function* varints(encoded) {
  let value = 0;
  let shift = 0;
  for (const char of encoded) {
    const n = DECODING.get(char);
    if (n === undefined) throw new Error('Polyline non valida');
    value += (n & 0x1f) * 2 ** shift;
    if (n & 0x20) {
      shift += 5;
    } else {
      yield value;
      value = 0;
      shift = 0;
    }
  }
  if (shift > 0) throw new Error('Polyline troncata');
}

const unzigzag = (v) => (v % 2 === 1 ? -(v + 1) / 2 : v / 2);

/** [[lat, lng], ...] da una Flexible Polyline; la terza dimensione si scarta. */
export function decodeFlexible(encoded) {
  const it = varints(String(encoded ?? ''));
  const version = it.next();
  if (version.done || version.value !== 1) throw new Error('Versione di polyline non supportata');
  const header = it.next();
  if (header.done) throw new Error('Polyline troncata');
  const precision = header.value & 15;
  const thirdDim = (header.value >> 4) & 7;
  const factor = 10 ** precision;
  const points = [];
  let lat = 0;
  let lng = 0;
  for (;;) {
    const a = it.next();
    if (a.done) break;
    const b = it.next();
    if (b.done) throw new Error('Polyline troncata');
    lat += unzigzag(a.value);
    lng += unzigzag(b.value);
    if (thirdDim) {
      const c = it.next();
      if (c.done) throw new Error('Polyline troncata');
    }
    points.push([round(lat / factor, precision), round(lng / factor, precision)]);
  }
  return points;
}

/** Flexible Polyline da [[lat, lng], ...] (per i test). */
export function encodeFlexible(points, precision = 5) {
  let out = '';
  const put = (v) => {
    let n = v;
    while (n >= 0x20) {
      out += ALPHABET[(n & 0x1f) | 0x20];
      n = Math.floor(n / 32);
    }
    out += ALPHABET[n];
  };
  const zigzag = (v) => (v < 0 ? -2 * v - 1 : 2 * v);
  put(1);
  put(precision);
  const factor = 10 ** precision;
  let lastLat = 0;
  let lastLng = 0;
  for (const [lat, lng] of points) {
    const la = Math.round(lat * factor);
    const ln = Math.round(lng * factor);
    put(zigzag(la - lastLat));
    put(zigzag(ln - lastLng));
    lastLat = la;
    lastLng = ln;
  }
  return out;
}

/** Polyline di Google con precisione 6, come la usa MOTIS (Transitous). */
export function encodeGoogle(points, precision = 6) {
  const factor = 10 ** precision;
  let out = '';
  let lastLat = 0;
  let lastLng = 0;
  const put = (delta) => {
    let v = delta < 0 ? ~(delta * 2) : delta * 2;
    while (v >= 0x20) {
      out += String.fromCharCode((0x20 | (v & 0x1f)) + 63);
      v = Math.floor(v / 32);
    }
    out += String.fromCharCode(v + 63);
  };
  for (const [lat, lng] of points) {
    const la = Math.round(lat * factor);
    const ln = Math.round(lng * factor);
    put(la - lastLat);
    put(ln - lastLng);
    lastLat = la;
    lastLng = ln;
  }
  return out;
}

function round(v, digits) {
  const f = 10 ** digits;
  return Math.round(v * f) / f;
}

// --- Parametri dall'app -----------------------------------------------------

/** "lat,lng" valido, arrotondato a circa un metro; altrimenti null. */
export function parsePoint(text) {
  if (typeof text !== 'string') return null;
  const [lat, lng, extra] = text.split(',').map(Number);
  if (extra !== undefined) return null;
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
  if (lat < -90 || lat > 90 || lng < -180 || lng > 180) return null;
  return [round(lat, 5), round(lng, 5)];
}

/** "ovest,sud,est,nord" valido e non più grande di [MAX_BBOX_DEGREES]. */
export function parseBbox(text) {
  if (typeof text !== 'string') return null;
  const v = text.split(',').map(Number);
  if (v.length !== 4 || v.some((n) => !Number.isFinite(n))) return null;
  const [w, s, e, n] = v;
  if (w >= e || s >= n || s < -90 || n > 90 || w < -180 || e > 180) return null;
  if (e - w > MAX_BBOX_DEGREES || n - s > MAX_BBOX_DEGREES) return null;
  // Due decimali per il lato esterno: aree vicine usano la stessa risposta.
  return [Math.floor(w * 100) / 100, Math.floor(s * 100) / 100, Math.ceil(e * 100) / 100, Math.ceil(n * 100) / 100];
}

const pointText = ([lat, lng]) => `${lat},${lng}`;

// --- Indirizzi delle richieste a HERE --------------------------------------

export function routeUrl(origin, destination, via, key) {
  const q = new URLSearchParams({
    transportMode: 'pedestrian',
    origin: pointText(origin),
    destination: pointText(destination),
    return: 'polyline,summary,actions,instructions',
    spans: 'walkAttributes',
    lang: 'it-IT',
    alternatives: '1',
  });
  for (const p of via) q.append('via', pointText(p));
  q.set('apiKey', key);
  return `${ROUTING_URL}?${q}`;
}

export function incidentsUrl([w, s, e, n], key) {
  const q = new URLSearchParams({
    in: `bbox:${w},${s},${e},${n}`,
    locationReferencing: 'shape',
    apiKey: key,
  });
  return `${INCIDENTS_URL}?${q}`;
}

export function transitUrl(origin, destination, key, departureTime) {
  const q = new URLSearchParams({
    origin: pointText(origin),
    destination: pointText(destination),
    return: 'polyline,travelSummary,intermediate',
    accessibility: 'wheelchair',
    alternatives: '3',
    lang: 'it-IT',
  });
  if (departureTime) q.set('departureTime', departureTime);
  q.set('apiKey', key);
  return `${TRANSIT_URL}?${q}`;
}

export function searchUrl(query, at, key) {
  const q = new URLSearchParams({
    q: query,
    at: pointText(at),
    limit: '6',
    lang: 'it-IT',
    apiKey: key,
  });
  return `${SEARCH_URL}?${q}`;
}

// --- Risposte ridotte per l'app --------------------------------------------

/**
 * Percorsi pedonali: punti, lunghezza (m), durata (s), tratti con scale
 * (indici dei punti) e manovre con l'indice del punto in cui avvengono.
 */
export function parseRoutes(json) {
  const out = [];
  for (const route of json?.routes ?? []) {
    const points = [];
    const stairs = [];
    const actions = [];
    let length = 0;
    let duration = 0;
    for (const section of route.sections ?? []) {
      let sectionPoints;
      try {
        sectionPoints = decodeFlexible(section.polyline);
      } catch {
        continue;
      }
      if (sectionPoints.length < 2) continue;
      // Il primo punto di una sezione ripete l'ultimo della precedente.
      const base = points.length === 0 ? 0 : points.length - 1;
      points.push(...(points.length === 0 ? sectionPoints : sectionPoints.slice(1)));
      length += Number(section.summary?.length) || 0;
      duration += Number(section.summary?.duration) || 0;
      const spans = section.spans ?? [];
      for (let i = 0; i < spans.length; i++) {
        const attrs = spans[i].walkAttributes ?? [];
        if (!attrs.includes('stairs')) continue;
        const from = base + (Number(spans[i].offset) || 0);
        const to = base + (i + 1 < spans.length ? Number(spans[i + 1].offset) || 0 : sectionPoints.length - 1);
        if (to > from) stairs.push([from, to]);
      }
      for (const a of section.actions ?? []) {
        actions.push({
          action: String(a.action ?? ''),
          direction: String(a.direction ?? ''),
          severity: String(a.severity ?? ''),
          instruction: String(a.instruction ?? '').slice(0, 300),
          street: String(a.nextRoad?.name?.[0]?.value ?? a.currentRoad?.name?.[0]?.value ?? '').slice(0, 100),
          offset: base + (Number(a.offset) || 0),
          length: Number(a.length) || 0,
          duration: Number(a.duration) || 0,
        });
      }
    }
    if (points.length >= 2) out.push({ points, length, duration, stairs, actions });
  }
  return { routes: out };
}

const KIND = {
  construction: 'cantiere',
  roadClosure: 'chiusura',
  laneRestriction: 'cantiere',
  plannedEvent: 'evento',
  accident: 'incidente',
  disabledVehicle: 'incidente',
  roadHazard: 'pericolo',
  massTransit: 'altro',
  congestion: 'coda',
  weather: 'meteo',
  other: 'altro',
};

/** Cantieri, chiusure e altri eventi con la loro linea. */
export function parseIncidents(json) {
  const out = [];
  for (const r of json?.results ?? []) {
    const d = r.incidentDetails ?? {};
    const line = [];
    for (const link of r.location?.shape?.links ?? []) {
      for (const p of link.points ?? []) {
        const lat = Number(p.lat);
        const lng = Number(p.lng);
        if (!Number.isFinite(lat) || !Number.isFinite(lng)) continue;
        const last = line[line.length - 1];
        if (!last || last[0] !== lat || last[1] !== lng) line.push([lat, lng]);
      }
    }
    if (line.length === 0) continue;
    const closed = d.roadClosed === true;
    out.push({
      id: String(d.id ?? out.length),
      kind: closed ? 'chiusura' : KIND[d.type] ?? 'altro',
      closed,
      description: String(d.description?.value ?? d.summary?.value ?? '').slice(0, 200),
      start: d.startTime ?? null,
      end: d.endTime ?? null,
      points: line,
    });
  }
  return { incidents: out };
}

const MODE = {
  pedestrian: 'WALK',
  bus: 'BUS',
  privateBus: 'BUS',
  busRapid: 'BUS',
  lightRail: 'TRAM',
  monorail: 'TRAM',
  subway: 'SUBWAY',
  highSpeedTrain: 'HIGHSPEED_RAIL',
  intercityTrain: 'LONG_DISTANCE',
  interRegionalTrain: 'REGIONAL_FAST_RAIL',
  regionalTrain: 'REGIONAL_RAIL',
  cityTrain: 'SUBURBAN',
  ferry: 'FERRY',
  inclined: 'FUNICULAR',
  aerial: 'AERIAL_LIFT',
};

function placeOf(end) {
  const p = end?.place ?? {};
  const lat = Number(p.location?.lat ?? p.originalLocation?.lat);
  const lng = Number(p.location?.lng ?? p.originalLocation?.lng);
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
  return { name: String(p.name ?? '').trim(), lat, lon: lng };
}

/**
 * Viaggi con i mezzi nello stesso formato della risposta `/plan` di MOTIS
 * (Transitous), così l'app li legge con lo stesso codice. Con
 * accessibility=wheelchair HERE restituisce solo mezzi e stazioni
 * accessibili: ogni mezzo è segnato ACCESSIBLE.
 */
export function parseTransit(json) {
  const itineraries = [];
  for (const route of json?.routes ?? []) {
    const legs = [];
    for (const section of route.sections ?? []) {
      const from = placeOf(section.departure);
      const to = placeOf(section.arrival);
      const startTime = section.departure?.time;
      const endTime = section.arrival?.time;
      if (!from || !to || !startTime || !endTime) continue;
      let points = [];
      try {
        points = decodeFlexible(section.polyline);
      } catch {
        points = [];
      }
      if (points.length < 2) points = [[from.lat, from.lon], [to.lat, to.lon]];
      const walk = section.type === 'pedestrian' || section.transport?.mode === 'pedestrian';
      const transport = section.transport ?? {};
      legs.push({
        mode: walk ? 'WALK' : MODE[transport.mode] ?? 'OTHER',
        from,
        to,
        startTime,
        endTime,
        distance: Number(section.travelSummary?.length) || 0,
        legGeometry: { points: encodeGoogle(points), precision: 6 },
        ...(walk
          ? {}
          : {
              routeShortName: String(transport.shortName ?? transport.name ?? '').trim(),
              headsign: String(transport.headsign ?? '').trim(),
              agencyName: String(section.agency?.name ?? '').trim(),
              wheelchairAccessible: 'ACCESSIBLE',
              intermediateStops: (section.intermediateStops ?? []).map(() => ({})),
            }),
      });
    }
    if (legs.length === 0) continue;
    const startTime = legs[0].startTime;
    const endTime = legs[legs.length - 1].endTime;
    const duration = (Date.parse(endTime) - Date.parse(startTime)) / 1000;
    itineraries.push({
      startTime,
      endTime,
      ...(Number.isFinite(duration) ? { duration } : {}),
      legs,
    });
  }
  return { itineraries };
}

/** Luoghi trovati: nome, posizione e indirizzo. */
export function parseSearch(json) {
  const out = [];
  for (const item of json?.items ?? []) {
    const lat = Number(item.position?.lat);
    const lng = Number(item.position?.lng);
    if (!Number.isFinite(lat) || !Number.isFinite(lng)) continue;
    const a = item.address ?? {};
    const street = [a.street, a.houseNumber].filter(Boolean).join(' ');
    out.push({
      name: String(item.title ?? a.label ?? '').trim(),
      lat,
      lon: lng,
      street: street || null,
      city: a.city ?? null,
      state: a.state ?? a.countryName ?? null,
      type: String(item.resultType ?? ''),
    });
  }
  return { places: out.filter((p) => p.name) };
}
