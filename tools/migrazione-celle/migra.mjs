// Migrazione delle segnalazioni esistenti alle celle (voci 109 e 110 del Piano).
//
// A ogni segnalazione che non ha `cella` (geohash di 5 caratteri del punto),
// `stato` o `aggiornatoIl` scrive i campi che mancano: `cella` da lat/lng,
// `stato: 'attiva'` se manca e `aggiornatoIl` all'ora del server (così i
// telefoni con una copia se ne accorgono). Si può rilanciare quando si vuole:
// le segnalazioni già a posto non si toccano.
//
// Uso (vedi README.md):
//   node tools/migrazione-celle/migra.mjs --project <id del progetto Firebase>
import { pathToFileURL } from 'node:url';
import { geohash } from './geohash.mjs';

/** Segnalazioni lette e scritte per volta (un batch ne accetta 500). */
export const LOTTO = 400;

/** I campi da scrivere in [data], o null se la segnalazione è già a posto. */
export function campiMancanti(data, FieldValue) {
  if (data.cella !== undefined && data.stato !== undefined && data.aggiornatoIl !== undefined) return null;
  const campi = { aggiornatoIl: FieldValue.serverTimestamp() };
  if (typeof data.cella !== 'string') {
    if (typeof data.lat !== 'number' || typeof data.lng !== 'number') return undefined;
    campi.cella = geohash(data.lat, data.lng);
  }
  if (data.stato === undefined) campi.stato = 'attiva';
  return campi;
}

/**
 * Scorre `segnalazioni` per id, a pagine di [lotto], e scrive in un batch per
 * pagina i campi che mancano. Restituisce il numero di segnalazioni aggiornate.
 * [FieldValue] e [FieldPath] sono quelli di firebase-admin (se mancano si
 * caricano da lì).
 */
export async function migra(db, { lotto = LOTTO, FieldValue, FieldPath, log = () => {} } = {}) {
  if (!FieldValue || !FieldPath) ({ FieldValue, FieldPath } = await import('firebase-admin/firestore'));
  let aggiornate = 0;
  let saltate = 0;
  let ultimo = null;
  for (;;) {
    let pagina = db.collection('segnalazioni').orderBy(FieldPath.documentId()).limit(lotto);
    if (ultimo) pagina = pagina.startAfter(ultimo);
    const snapshot = await pagina.get();
    if (snapshot.empty) break;
    const batch = db.batch();
    let inBatch = 0;
    for (const documento of snapshot.docs) {
      const campi = campiMancanti(documento.data(), FieldValue);
      if (campi === undefined) {
        saltate++;
        log(`Saltata ${documento.id}: senza posizione`);
      } else if (campi !== null) {
        batch.update(documento.ref, campi);
        inBatch++;
      }
    }
    if (inBatch > 0) await batch.commit();
    aggiornate += inBatch;
    log(`${aggiornate} segnalazioni aggiornate`);
    ultimo = snapshot.docs[snapshot.docs.length - 1];
    if (snapshot.size < lotto) break;
  }
  if (saltate > 0) log(`${saltate} segnalazioni senza posizione non si possono migrare`);
  return aggiornate;
}

async function main() {
  const argomenti = process.argv.slice(2);
  const i = argomenti.indexOf('--project');
  const progetto = i >= 0 ? argomenti[i + 1] : undefined;
  if (!progetto) {
    console.error('Uso: node tools/migrazione-celle/migra.mjs --project <id del progetto Firebase>');
    process.exit(2);
  }
  if (!process.env.GOOGLE_APPLICATION_CREDENTIALS && !process.env.FIRESTORE_EMULATOR_HOST) {
    console.error('Imposta GOOGLE_APPLICATION_CREDENTIALS con il file della chiave amministratore (non va messo nel repository).');
    process.exit(2);
  }
  const { initializeApp } = await import('firebase-admin/app');
  const { getFirestore } = await import('firebase-admin/firestore');
  const db = getFirestore(initializeApp({ projectId: progetto }));
  const aggiornate = await migra(db, { log: messaggio => console.log(messaggio) });
  console.log(`Fatto: ${aggiornate} segnalazioni aggiornate.`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch(errore => { console.error(errore); process.exit(1); });
}
