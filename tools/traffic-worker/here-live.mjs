// Prova dal vivo dei quattro servizi HERE, a Brescia: 4 richieste in tutto.
//
//   HERE_API_KEY=... node tools/traffic-worker/here-live.mjs
//
// La usa il workflow «Worker del traffico» quando lo si avvia a mano: dice se
// le risposte vere hanno la forma che il Worker si aspetta. La chiave non
// viene mai stampata.
import {
  incidentsUrl,
  parseIncidents,
  parseRoutes,
  parseSearch,
  parseTransit,
  routeUrl,
  searchUrl,
  transitUrl,
} from './here.mjs';

const key = (process.env.HERE_API_KEY ?? '').trim();
if (!key) {
  console.log('HERE_API_KEY non impostata: prova saltata.');
  process.exit(0);
}

const loggia = [45.5397, 10.2197];
const stazione = [45.5326, 10.2125];
const ospedale = [45.5704, 10.2316];

const checks = [
  ['Percorso a piedi', routeUrl(stazione, loggia, [], key), parseRoutes, (b) => {
    const r = b.routes[0];
    return r ? `${b.routes.length} percorsi, il primo ${Math.round(r.length)} m, ${r.points.length} punti, ${r.actions.length} manovre, ${r.stairs.length} tratti con scale` : null;
  }],
  ['Cantieri e chiusure', incidentsUrl([10.18, 45.51, 10.26, 45.57], key), parseIncidents, (b) =>
    `${b.incidents.length} eventi (${[...new Set(b.incidents.map((i) => i.kind))].join(', ') || 'nessuno'})`],
  ['Mezzi accessibili', transitUrl(stazione, ospedale, key), parseTransit, (b) => {
    const it = b.itineraries[0];
    return it ? `${b.itineraries.length} viaggi, il primo con ${it.legs.map((l) => l.mode).join(' > ')}` : null;
  }],
  ['Ricerca', searchUrl('piazza della loggia', loggia, key), parseSearch, (b) =>
    b.places[0] ? `${b.places.length} luoghi, il primo «${b.places[0].name}»` : null],
];

let failed = false;
for (const [name, url, parse, describe] of checks) {
  try {
    const response = await fetch(url);
    if (!response.ok) {
      const text = (await response.text()).slice(0, 300);
      console.log(`✗ ${name}: HTTP ${response.status} ${text}`);
      failed = true;
      continue;
    }
    const summary = describe(parse(await response.json()));
    if (summary) console.log(`✓ ${name}: ${summary}`);
    else console.log(`? ${name}: risposta vuota (nessun risultato o forma diversa da quella attesa)`);
  } catch (e) {
    console.log(`✗ ${name}: ${e.message}`);
    failed = true;
  }
}
process.exit(failed ? 1 : 0);
