// Migrazione delle segnalazioni esistenti (tools/migrazione-celle/migra.mjs) con
// l'emulatore: documenti senza cella, stato e aggiornatoIl. I dati sono tutti
// di prova. FIRESTORE_EMULATOR_HOST lo imposta `firebase emulators:exec`.
import { initializeApp } from 'firebase-admin/app';
import { getFirestore, FieldValue, FieldPath, Timestamp } from 'firebase-admin/firestore';
import { migra, campiMancanti } from '../tools/migrazione-celle/migra.mjs';
import { geohash } from '../tools/migrazione-celle/geohash.mjs';

const db = getFirestore(initializeApp({ projectId: 'demo-freeway-migrazione' }));
const opzioni = { FieldValue, FieldPath };
let ok = 0, fail = 0;
async function check(name, p) { try { await p; ok++; console.log('PASS', name); } catch (e) { fail++; console.log('FAIL', name, e.message); } }
const assert = (cond, message) => { if (!cond) throw new Error(message); };

const antico = Timestamp.fromMillis(1_700_000_000_000);
const punto = i => ({ lat: 45 + (i % 100) / 100, lng: 10 + (Math.floor(i / 100) % 100) / 100 });
const legacy = i => ({ ...punto(i), type: 'Gradino che rende impossibile il passaggio', timestamp: antico, userId: 'prova' + (i % 5) });

// 950 segnalazioni come erano prima (senza i tre campi), 30 già a posto, 10 con
// la cella ma senza aggiornatoIl, 5 rimosse prima dello stato (con stato ma senza cella), e una traccia anonima.
const scritture = [];
for (let i = 0; i < 950; i++) scritture.push([`legacy${String(i).padStart(4, '0')}`, legacy(i)]);
for (let i = 0; i < 30; i++) scritture.push([`pronta${i}`, { ...legacy(i), cella: geohash(punto(i).lat, punto(i).lng), stato: 'attiva', aggiornatoIl: antico }]);
for (let i = 0; i < 10; i++) scritture.push([`senzaora${i}`, { ...legacy(i), cella: geohash(punto(i).lat, punto(i).lng), stato: 'attiva' }]);
for (let i = 0; i < 5; i++) scritture.push([`rimossa${i}`, { ...legacy(i), stato: 'rimossa' }]);
scritture.push(['traccia0', { cella: 'u0p70', stato: 'rimossa', aggiornatoIl: antico }]);
for (let i = 0; i < scritture.length; i += 400) {
  const batch = db.batch();
  for (const [id, data] of scritture.slice(i, i + 400)) batch.set(db.collection('segnalazioni').doc(id), data);
  await batch.commit();
}

await check('campiMancanti: a posto = niente da scrivere', (async () => {
  assert(campiMancanti({ cella: 'u0p70', stato: 'attiva', aggiornatoIl: antico }, FieldValue) === null, 'doveva essere null');
  assert(campiMancanti({ lat: 1, lng: 1 }, FieldValue).stato === 'attiva', 'stato attiva');
  assert(campiMancanti({ lat: 1, lng: 1, stato: 'rimossa' }, FieldValue).stato === undefined, 'lo stato rimossa non si cambia');
  assert(campiMancanti({ type: 'x' }, FieldValue) === undefined, 'senza posizione non si migra');
})());

let primaEsecuzione = 0;
await check('la migrazione aggiorna solo i documenti che mancano di qualcosa, a lotti', (async () => {
  primaEsecuzione = await migra(db, { ...opzioni, lotto: 400 });
  assert(primaEsecuzione === 950 + 10 + 5, `${primaEsecuzione} aggiornati`);
})());
await check('tutti i documenti hanno cella, stato e aggiornatoIl', (async () => {
  const snapshot = await db.collection('segnalazioni').get();
  assert(snapshot.size === scritture.length, `${snapshot.size} documenti`);
  for (const d of snapshot.docs) {
    const data = d.data();
    assert(typeof data.cella === 'string' && /^[0-9b-hjkmnp-z]{5}$/.test(data.cella), `${d.id}: cella ${data.cella}`);
    assert(data.stato === 'attiva' || data.stato === 'rimossa', `${d.id}: stato ${data.stato}`);
    assert(data.aggiornatoIl instanceof Timestamp, `${d.id}: aggiornatoIl`);
  }
})());
await check('la cella è quella del punto, lo stato rimossa resta, le altre diventano attive', (async () => {
  const a = (await db.collection('segnalazioni').doc('legacy0007').get()).data();
  assert(a.cella === geohash(a.lat, a.lng) && a.stato === 'attiva', 'legacy0007');
  const r = (await db.collection('segnalazioni').doc('rimossa2').get()).data();
  assert(r.stato === 'rimossa' && r.cella === geohash(r.lat, r.lng), 'rimossa2');
})());
await check('i documenti già a posto non si toccano', (async () => {
  const p = (await db.collection('segnalazioni').doc('pronta3').get()).data();
  assert(p.aggiornatoIl.toMillis() === antico.toMillis(), 'aggiornatoIl cambiato');
  const t = (await db.collection('segnalazioni').doc('traccia0').get()).data();
  assert(JSON.stringify(Object.keys(t).sort()) === JSON.stringify(['aggiornatoIl', 'cella', 'stato']) && t.aggiornatoIl.toMillis() === antico.toMillis(), 'traccia cambiata');
})());
await check('aggiornatoIl dei migrati è l\'ora del server, più nuova di quella di prima', (async () => {
  const a = (await db.collection('segnalazioni').doc('legacy0100').get()).data();
  assert(a.aggiornatoIl.toMillis() > antico.toMillis(), 'aggiornatoIl non aggiornato');
  const s = (await db.collection('segnalazioni').doc('senzaora4').get()).data();
  assert(s.aggiornatoIl.toMillis() > antico.toMillis(), 'senza ora non aggiornato');
})());
await check('una seconda esecuzione non aggiorna nulla', (async () => {
  const seconda = await migra(db, { ...opzioni, lotto: 400 });
  assert(seconda === 0, `${seconda} aggiornati`);
})());
await check('un documento nuovo creato dopo si migra alla ripetizione', (async () => {
  await db.collection('segnalazioni').doc('legacy9999').set(legacy(3));
  assert((await migra(db, { ...opzioni, lotto: 400 })) === 1, 'doveva aggiornarne uno');
})());

console.log(`\n${ok} passati, ${fail} falliti`);
process.exit(fail ? 1 : 0);
