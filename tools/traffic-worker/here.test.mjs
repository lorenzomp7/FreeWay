// Test delle risposte HERE ridotte e dei tetti: node --test tools/traffic-worker/
// Le risposte sono scritte sul formato pubblicato da HERE, non prese dal vivo
// (la prova dal vivo è nel workflow «Worker del traffico», a mano).
import test from 'node:test';
import assert from 'node:assert/strict';

import {
  decodeFlexible,
  encodeFlexible,
  encodeGoogle,
  parseBbox,
  parseIncidents,
  parsePoint,
  parseRoutes,
  parseSearch,
  parseTransit,
  routeUrl,
} from './here.mjs';
import { consume, limitsFrom, periods } from './limits.mjs';

test('Flexible Polyline: esempi ufficiali, anche con la terza dimensione', () => {
  const expected = [
    [50.10228, 8.69821],
    [50.10201, 8.69567],
    [50.10063, 8.6915],
    [50.09878, 8.68752],
  ];
  assert.deepEqual(decodeFlexible('BFoz5xJ67i1B1B7PzIhaxL7Y'), expected);
  assert.deepEqual(decodeFlexible('BlBoz5xJ67i1BU1B7PUzIhaUxL7YU'), expected);
  assert.equal(encodeFlexible(expected), 'BFoz5xJ67i1B1B7PzIhaxL7Y');
  assert.throws(() => decodeFlexible('BFoz5xJ67i1B1B7PzIhaxL7'));
  assert.throws(() => decodeFlexible('B!'));
});

test('polyline di Google: esempio ufficiale', () => {
  assert.equal(encodeGoogle([[38.5, -120.2], [40.7, -120.95], [43.252, -126.453]], 5), '_p~iF~ps|U_ulLnnqC_mqNvxq`@');
});

test('controlla punti e aree', () => {
  assert.deepEqual(parsePoint('45.123456,10.987654'), [45.12346, 10.98765]);
  assert.equal(parsePoint('95,10'), null);
  assert.equal(parsePoint('45,10,3'), null);
  assert.equal(parsePoint(null), null);
  assert.deepEqual(parseBbox('10.211,45.531,10.239,45.559'), [10.21, 45.53, 10.24, 45.56]);
  assert.equal(parseBbox('10.2,45.5,10.9,45.6'), null); // troppo grande
  assert.equal(parseBbox('10.3,45.5,10.2,45.6'), null); // ovest oltre est
  assert.equal(parseBbox('a,b,c,d'), null);
});

test('l\'indirizzo del percorso non perde le tappe e mette la chiave in fondo', () => {
  const url = new URL(routeUrl([45.54, 10.22], [45.55, 10.23], [[45.545, 10.225]], 'k'));
  assert.equal(url.searchParams.get('origin'), '45.54,10.22');
  assert.equal(url.searchParams.get('lang'), 'it-IT');
  assert.equal(url.searchParams.get('apiKey'), 'k');
});

test('percorso in due sezioni: punti uniti, scale e manovre al punto giusto', () => {
  const first = encodeFlexible([[45.54, 10.22], [45.541, 10.221], [45.542, 10.222]]);
  const second = encodeFlexible([[45.542, 10.222], [45.543, 10.223], [45.544, 10.224]]);
  const { routes } = parseRoutes({
    routes: [{
      sections: [
        {
          polyline: first,
          summary: { length: 200, duration: 160 },
          spans: [{ offset: 0, walkAttributes: ['stairs'] }, { offset: 1 }],
          actions: [{ action: 'depart', instruction: 'Vai verso nord', offset: 0, length: 100, duration: 80 }],
        },
        {
          polyline: second,
          summary: { length: 210, duration: 170 },
          spans: [{ offset: 0 }, { offset: 1, walkAttributes: ['park', 'stairs'] }],
          actions: [
            { action: 'turn', direction: 'left', severity: 'light', instruction: 'Svolta leggermente a sinistra', offset: 0, nextRoad: { name: [{ value: 'Via Roma', language: 'it' }] } },
            { action: 'arrive', offset: 2 },
          ],
        },
      ],
    }],
  });
  assert.equal(routes.length, 1);
  const r = routes[0];
  assert.equal(r.points.length, 5);
  assert.equal(r.length, 410);
  assert.equal(r.duration, 330);
  assert.deepEqual(r.stairs, [[0, 1], [3, 4]]);
  assert.deepEqual(r.actions.map((a) => a.offset), [0, 2, 4]);
  assert.equal(r.actions[1].direction, 'left');
  assert.equal(r.actions[1].severity, 'light');
  assert.equal(r.actions[1].street, 'Via Roma');
  assert.equal(r.actions[0].street, '');
  // Senza percorsi o con polyline rotta: nessun percorso, nessun errore.
  assert.deepEqual(parseRoutes({}), { routes: [] });
  assert.deepEqual(parseRoutes({ routes: [{ sections: [{ polyline: 'x' }] }] }), { routes: [] });
});

test('cantieri e chiusure: linea senza punti doppi e tipo', () => {
  const { incidents } = parseIncidents({
    results: [
      {
        location: { shape: { links: [
          { points: [{ lat: 45.54, lng: 10.22 }, { lat: 45.541, lng: 10.221 }] },
          { points: [{ lat: 45.541, lng: 10.221 }, { lat: 45.542, lng: 10.222 }] },
        ] } },
        incidentDetails: {
          id: 'abc',
          type: 'construction',
          roadClosed: false,
          description: { value: 'Lavori in corso' },
          startTime: '2026-12-01T08:00:00Z',
          endTime: '2026-12-20T18:00:00Z',
        },
      },
      {
        location: { shape: { links: [{ points: [{ lat: 45.55, lng: 10.23 }] }] } },
        incidentDetails: { id: 'chiusa', type: 'accident', roadClosed: true },
      },
      { location: {}, incidentDetails: { id: 'senza-linea' } },
    ],
  });
  assert.equal(incidents.length, 2);
  assert.equal(incidents[0].kind, 'cantiere');
  assert.equal(incidents[0].points.length, 3);
  assert.equal(incidents[0].description, 'Lavori in corso');
  assert.equal(incidents[1].kind, 'chiusura');
  assert.equal(incidents[1].closed, true);
});

test('mezzi pubblici nel formato di Transitous', () => {
  const walk = encodeFlexible([[45.54, 10.22], [45.5405, 10.2205]]);
  const bus = encodeFlexible([[45.5405, 10.2205], [45.55, 10.23], [45.56, 10.24]]);
  const { itineraries } = parseTransit({
    routes: [{
      sections: [
        {
          type: 'pedestrian',
          departure: { time: '2026-12-01T10:00:00+01:00', place: { type: 'place', location: { lat: 45.54, lng: 10.22 } } },
          arrival: { time: '2026-12-01T10:03:00+01:00', place: { name: 'Stazione FS', location: { lat: 45.5405, lng: 10.2205 } } },
          travelSummary: { length: 80, duration: 180 },
          polyline: walk,
          transport: { mode: 'pedestrian' },
        },
        {
          type: 'transit',
          departure: { time: '2026-12-01T10:05:00+01:00', place: { name: 'Stazione FS', location: { lat: 45.5405, lng: 10.2205 } } },
          arrival: { time: '2026-12-01T10:20:00+01:00', place: { name: 'Ospedale', location: { lat: 45.56, lng: 10.24 } } },
          polyline: bus,
          transport: { mode: 'bus', name: '10', headsign: 'Ospedale' },
          agency: { name: 'Brescia Trasporti' },
          intermediateStops: [{}, {}, {}],
        },
      ],
    }],
  });
  assert.equal(itineraries.length, 1);
  const [it] = itineraries;
  assert.equal(it.duration, 20 * 60);
  assert.equal(it.legs[0].mode, 'WALK');
  assert.equal(it.legs[0].distance, 80);
  assert.equal(it.legs[1].mode, 'BUS');
  assert.equal(it.legs[1].routeShortName, '10');
  assert.equal(it.legs[1].agencyName, 'Brescia Trasporti');
  assert.equal(it.legs[1].wheelchairAccessible, 'ACCESSIBLE');
  assert.equal(it.legs[1].intermediateStops.length, 3);
  assert.equal(it.legs[1].legGeometry.precision, 6);
  assert.equal(it.legs[1].to.name, 'Ospedale');
  assert.deepEqual(parseTransit({}), { itineraries: [] });
});

test('ricerca: nome, posizione e indirizzo', () => {
  const { places } = parseSearch({
    items: [
      {
        title: 'Piazza della Loggia',
        resultType: 'place',
        position: { lat: 45.5397, lng: 10.2197 },
        address: { label: 'Piazza della Loggia, 25122 Brescia BS, Italia', street: 'Piazza della Loggia', city: 'Brescia', state: 'Lombardia' },
      },
      { title: 'Via Roma 5', position: { lat: 45.5, lng: 10.2 }, address: { street: 'Via Roma', houseNumber: '5', city: 'Brescia' } },
      { title: 'Senza posizione' },
    ],
  });
  assert.equal(places.length, 2);
  assert.equal(places[0].name, 'Piazza della Loggia');
  assert.equal(places[0].city, 'Brescia');
  assert.equal(places[1].street, 'Via Roma 5');
});

function memory() {
  const data = new Map();
  return {
    data,
    get: async (k) => data.get(k),
    put: async (k, v) => {
      if (typeof k === 'object') for (const [a, b] of Object.entries(k)) data.set(a, b);
      else data.set(k, v);
    },
    list: async ({ prefix }) => new Map([...data].filter(([k]) => k.startsWith(prefix))),
    delete: async (keys) => {
      for (const k of [].concat(keys)) data.delete(k);
    },
  };
}

test('tetti: per persona al giorno, per servizio al mese; il giorno dopo si riparte', async () => {
  const storage = memory();
  const day1 = Date.parse('2026-12-01T10:00:00Z');
  const day2 = Date.parse('2026-12-02T00:00:01Z');
  const ask = (user, now, perMonth = 3) =>
    consume(storage, { user, service: 'routing', perUserDay: 2, perMonth, now });
  assert.equal((await ask('a', day1)).ok, true);
  assert.equal((await ask('a', day1)).ok, true);
  assert.deepEqual(await ask('a', day1), { ok: false, reason: 'utente' });
  assert.equal((await ask('b', day1)).ok, true);
  assert.deepEqual(await ask('c', day1), { ok: false, reason: 'mese' });
  // Nuovo giorno: i conteggi per persona del giorno prima spariscono, il mese resta.
  assert.deepEqual(await ask('a', day2, 4), { ok: true, user: 1, month: 4 });
  assert.ok(![...storage.data.keys()].some((k) => k.startsWith('u:2026-12-01')));
  // Nuovo mese: si riparte da zero.
  assert.equal((await ask('c', Date.parse('2027-01-01T00:00:00Z'))).month, 1);
  assert.deepEqual(periods(day1), { day: '2026-12-01', month: '2026-12' });
});

test('tetti dalle variabili, con i predefiniti per i valori non validi', () => {
  const limits = limitsFrom({ LIMITE_UTENTE_GIORNO: '10', LIMITE_MESE_ROUTING: 'tanti' });
  assert.equal(limits.perUserDay, 10);
  assert.equal(limits.perMonth.routing, 4500);
  assert.equal(limits.perMonth.traffic, 4400);
  assert.equal(limits.perMonth.transit, 2000);
  assert.equal(limits.perMonth.search, 25000);
});
