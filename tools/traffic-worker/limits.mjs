// Tetti alle richieste HERE e openrouteservice, per non uscire dalle soglie gratuite.
//
// HERE non permette di impostare un tetto che blocchi le richieste: si
// possono solo ricevere avvisi. Il tetto quindi è qui: un contatore (un solo
// oggetto per server, che serve una richiesta alla volta, quindi i conteggi
// non si sovrappongono; vedi server.mjs) conta, per ogni servizio:
//   - le richieste di ogni persona nel giorno (UTC);
//   - le richieste a HERE (o a openrouteservice) nel mese (UTC), di tutte le persone insieme.
// Arrivati a un tetto il Worker smette di chiamare HERE: l'app usa i servizi
// di sempre (Valhalla, OSRM, Transitous, Photon).

export const SERVICES = ['routing', 'traffic', 'transit', 'search', 'ors'];

/** Valori predefiniti; si cambiano con le variabili LIMITE_* (deploy/compose.yml, render.yaml). */
export const DEFAULTS = {
  perUserDay: 30,
  // openrouteservice (/ors): un calcolo in sedia a rotelle fa 1-4 richieste e in
  // navigazione si ricalcola spesso, quindi la persona ha un tetto più alto.
  orsPerUserDay: 100,
  perMonth: { routing: 4500, traffic: 4400, transit: 2000, search: 25000, ors: 55000 },
};

function num(value, fallback) {
  const n = Number(value);
  return Number.isInteger(n) && n >= 0 ? n : fallback;
}

export function limitsFrom(env = {}) {
  return {
    perUserDay: num(env.LIMITE_UTENTE_GIORNO, DEFAULTS.perUserDay),
    orsPerUserDay: num(env.LIMITE_UTENTE_GIORNO_ORS, DEFAULTS.orsPerUserDay),
    perMonth: {
      routing: num(env.LIMITE_MESE_ROUTING, DEFAULTS.perMonth.routing),
      traffic: num(env.LIMITE_MESE_TRAFFIC, DEFAULTS.perMonth.traffic),
      transit: num(env.LIMITE_MESE_TRANSIT, DEFAULTS.perMonth.transit),
      search: num(env.LIMITE_MESE_SEARCH, DEFAULTS.perMonth.search),
      ors: num(env.LIMITE_MESE_ORS, DEFAULTS.perMonth.ors),
    },
  };
}

export function periods(now) {
  const day = new Date(now).toISOString().slice(0, 10);
  return { day, month: day.slice(0, 7) };
}

/**
 * Conta una richiesta, se entrambi i tetti lo permettono.
 * [storage] è un archivio chiave-valore (get, put, list, delete), come FileStorage di server.mjs.
 * Restituisce { ok: true, user, month } oppure { ok: false, reason }, con
 * reason 'utente' (tetto giornaliero della persona) o 'mese' (tetto mensile).
 */
export async function consume(storage, { user, service, perUserDay, perMonth, now = Date.now() }) {
  const { day, month } = periods(now);
  // Un nuovo giorno: via i conteggi per persona dei giorni passati.
  if ((await storage.get('giorno')) !== day) {
    const old = [...(await storage.list({ prefix: 'u:' })).keys()].filter((k) => !k.startsWith(`u:${day}:`));
    while (old.length > 0) await storage.delete(old.splice(0, 128));
    await storage.put('giorno', day);
  }
  const userKey = `u:${day}:${service}:${user}`;
  const monthKey = `m:${month}:${service}`;
  const used = (await storage.get(userKey)) ?? 0;
  const monthly = (await storage.get(monthKey)) ?? 0;
  if (used >= perUserDay) return { ok: false, reason: 'utente' };
  if (monthly >= perMonth) return { ok: false, reason: 'mese' };
  await storage.put({ [userKey]: used + 1, [monthKey]: monthly + 1 });
  return { ok: true, user: used + 1, month: monthly + 1 };
}

/**
 * I contatori dietro un'interfaccia a richieste:
 * env.CONTATORI.get(env.CONTATORI.idFromName('freeway')).fetch(...).
 * server.mjs le mette in fila una alla volta: due persone che chiedono
 * insieme non superano il tetto.
 */
export class Contatori {
  constructor(state) {
    this.storage = state.storage;
  }

  async fetch(request) {
    const body = await request.json();
    if (!SERVICES.includes(body.service) || typeof body.user !== 'string') {
      return new Response('Richiesta non valida', { status: 400 });
    }
    const result = await consume(this.storage, body);
    return Response.json(result);
  }
}
