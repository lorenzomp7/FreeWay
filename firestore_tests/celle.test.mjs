// Celle e copia locale (voci 109 e 110), con l'emulatore di Firestore: tre città
// da 500 segnalazioni, sparse su 4 celle ciascuna (125 per cella, meno del
// limite di 300). Si controlla che le query dell'app leggano solo quello che
// serve. I dati sono tutti di prova.
import { initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { readFileSync } from 'node:fs';
import { doc, setDoc, getDocs, onSnapshot, updateDoc, writeBatch, collection, query, where, orderBy, limit, serverTimestamp, Timestamp, arrayUnion } from 'firebase/firestore';
import { geohash, cellBounds, diffCells } from '../tools/migrazione-celle/geohash.mjs';

const CELL_LIMIT = 300;
const env = await initializeTestEnvironment({
  projectId: 'demo-freeway-celle',
  firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8'), host: '127.0.0.1', port: 8089 },
});
let ok = 0, fail = 0;
async function check(name, p) { try { await p; ok++; console.log('PASS', name); } catch (e) { fail++; console.log('FAIL', name, e.message); } }
const assert = (cond, message) => { if (!cond) throw new Error(message); };
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

// --- dati di prova ---
// Numeri pseudo casuali sempre uguali.
let seedValue = 12345;
const random = () => { seedValue = (seedValue * 1664525 + 1013904223) % 4294967296; return seedValue / 4294967296; };

// Le 4 celle di una città: quella del centro e le tre accanto (est, nord, nord-est).
const SIZE = 0.0439453125;
function cityCells(lat, lng) {
  const first = cellBounds(geohash(lat, lng));
  const cells = [];
  for (const [dLat, dLng] of [[0, 0], [0, 1], [1, 0], [1, 1]]) {
    const center = { lat: (first.south + first.north) / 2 + dLat * SIZE, lng: (first.west + first.east) / 2 + dLng * SIZE };
    cells.push(geohash(center.lat, center.lng));
  }
  return cells;
}
const cities = {
  A: cityCells(45.54, 10.22),
  B: cityCells(45.13, 10.03),
  C: cityCells(45.44, 10.99),
};
const SEED_BASE = 1_700_000_000_000;
let counter = 0;
const reportIn = cell => {
  const b = cellBounds(cell);
  const lat = b.south + (0.05 + 0.9 * random()) * (b.north - b.south);
  const lng = b.west + (0.05 + 0.9 * random()) * (b.east - b.west);
  counter++;
  return { lat, lng, type: 'Gradino che rende impossibile il passaggio', category: 'Dislivello e pavimentazione', timestamp: Timestamp.fromMillis(SEED_BASE + counter * 1000), userId: 'prova' + (counter % 7), cella: geohash(lat, lng), stato: 'attiva', aggiornatoIl: Timestamp.fromMillis(SEED_BASE + counter * 1000) };
};

const allCells = Object.values(cities).flat();
await check('le 12 celle di prova sono tutte diverse', (async () => { assert(new Set(allCells).size === 12, allCells.join()); })());

await env.withSecurityRulesDisabled(async c => {
  const db = c.firestore();
  const docs = [];
  for (const cells of Object.values(cities)) {
    for (let i = 0; i < 500; i++) docs.push(reportIn(cells[i % 4]));
  }
  for (let i = 0; i < docs.length; i += 250) {
    const batch = writeBatch(db);
    docs.slice(i, i + 250).forEach((data, j) => batch.set(doc(db, 'segnalazioni/s' + (i + j)), data));
    await batch.commit();
  }
});

const reader = env.unauthenticatedContext().firestore();
const segnalazioni = collection(reader, 'segnalazioni');
// Come ObstacleService: prima apertura (ActiveQuery) e novità (ChangedSince).
const active = cell => query(segnalazioni, where('cella', '==', cell), where('stato', '==', 'attiva'), limit(CELL_LIMIT));
const since = (cell, lastSeen) => query(segnalazioni, where('cella', '==', cell), where('aggiornatoIl', '>', lastSeen), orderBy('aggiornatoIl'), limit(CELL_LIMIT));
const maxSeen = snapshot => snapshot.docs.reduce((best, d) => { const t = d.data().aggiornatoIl; return !best || t.toMillis() > best.toMillis() ? t : best; }, null);

// --- (a) aprire la mappa su una città legge solo le sue segnalazioni ---
const lastSeen = {};
await check('(a) la prima apertura su una città legge solo le sue 500 segnalazioni', (async () => {
  let read = 0;
  for (const cell of cities.A) {
    const snapshot = await getDocs(active(cell));
    assert(snapshot.size === 125, `${cell}: ${snapshot.size} documenti`);
    snapshot.docs.forEach(d => assert(cities.A.includes(d.data().cella) && d.data().cella === cell, 'documento di un\'altra cella'));
    lastSeen[cell] = maxSeen(snapshot);
    read += snapshot.size;
  }
  assert(read === 500, `${read} letti`);
})());
await check('(a) le altre città non vengono lette', (async () => {
  for (const cell of [...cities.B, ...cities.C]) {
    const snapshot = await getDocs(active(cell));
    assert(snapshot.size === 125, `${cell}: ${snapshot.size}`);
  }
})());
await check('(a) una cella senza segnalazioni non legge nulla', (async () => { assert((await getDocs(active('u0000'))).size === 0, 'attesa cella vuota'); })());
await check('(a) la cella di ogni documento è il geohash del suo punto', (async () => {
  const snapshot = await getDocs(active(cities.A[0]));
  snapshot.docs.forEach(d => assert(geohash(d.data().lat, d.data().lng) === d.data().cella, d.id));
})());

// --- (b) spostando la vista si aprono solo le celle nuove ---
await check('(b) spostando la vista si leggono solo le celle aggiunte', (async () => {
  const [a1, a2, a3, a4] = cities.A;
  const before = new Set([a1, a2, a3]);
  const after = new Set([a2, a3, a4]);
  const { add, drop } = diffCells(before, after);
  assert(add.size === 1 && add.has(a4), 'da aprire: ' + [...add]);
  assert(drop.size === 1 && drop.has(a1), 'da chiudere: ' + [...drop]);
  let read = 0;
  for (const cell of add) read += (await getDocs(active(cell))).size;
  assert(read === 125, `${read} letti`);
  const same = diffCells(after, new Set(after));
  assert(same.add.size === 0 && same.drop.size === 0, 'stessa vista: niente da fare');
})());

// --- (c) una segnalazione creata in un'altra città non arriva ---
await check('(c) una segnalazione in un\'altra città non arriva a chi guarda la prima', (async () => {
  let events = 0;
  const unsubscribes = cities.A.map(cell => onSnapshot(since(cell, lastSeen[cell]), snapshot => { events += snapshot.docChanges().length; }));
  await sleep(1500);
  assert(events === 0, `${events} eventi alla partenza`);
  await env.withSecurityRulesDisabled(c => setDoc(doc(c.firestore(), 'segnalazioni/nuova-in-B'), { ...reportIn(cities.B[0]), aggiornatoIl: serverTimestamp() }));
  await sleep(2000);
  assert(events === 0, `${events} eventi per una segnalazione di un'altra città`);
  // Controprova: una nella stessa città arriva.
  await env.withSecurityRulesDisabled(c => setDoc(doc(c.firestore(), 'segnalazioni/nuova-in-A'), { ...reportIn(cities.A[0]), aggiornatoIl: serverTimestamp() }));
  for (let i = 0; i < 50 && events === 0; i++) await sleep(100);
  unsubscribes.forEach(stop => stop());
  assert(events === 1, `${events} eventi per una segnalazione della stessa città`);
})());

// --- (d) la seconda apertura senza cambi legge 0 documenti ---
const second = {};
await check('(d) la seconda apertura, senza cambi, legge 0 documenti', (async () => {
  // La prima apertura di una cella (cities.A[1]): tutte le attive e l'ora vista.
  const first = await getDocs(active(cities.A[1]));
  const seen = maxSeen(first);
  assert(first.size === 125, `${first.size} alla prima apertura`);
  const again = await getDocs(since(cities.A[1], seen));
  assert(again.size === 0, `${again.size} alla seconda apertura`);
  second.cell = cities.A[1];
  second.seen = seen;
})());

// --- (e) rimozione e voto arrivano come novità ---
const owner = env.authenticatedContext('prova3', { firebase: { sign_in_provider: 'password' } }).firestore();
const voter = env.authenticatedContext('votante', { firebase: { sign_in_provider: 'password' } }).firestore();
const pick = async (cell, predicate) => (await getDocs(active(cell))).docs.find(d => predicate(d.data()));
await check('(e) dopo un voto la novità è proprio quel documento', (async () => {
  const target = await pick(second.cell, d => d.userId !== 'votante');
  await updateDoc(doc(voter, 'segnalazioni/' + target.id), { confirmedBy: arrayUnion('votante'), lastConfirmedAt: serverTimestamp(), aggiornatoIl: serverTimestamp() });
  const changed = await getDocs(since(second.cell, second.seen));
  assert(changed.size === 1, `${changed.size} novità`);
  assert(changed.docs[0].id === target.id, 'documento sbagliato');
  assert(changed.docs[0].data().confirmedBy.includes('votante'), 'voto assente');
  assert(changed.docs[0].data().stato === 'attiva', 'stato cambiato');
  second.seen = maxSeen(changed);
  assert((await getDocs(since(second.cell, second.seen))).size === 0, 'dopo averla vista la novità non si rilegge');
})());
await check('(e) dopo una rimozione la novità è quel documento, con stato rimossa', (async () => {
  const target = await pick(second.cell, d => d.userId === 'prova3');
  await updateDoc(doc(owner, 'segnalazioni/' + target.id), { stato: 'rimossa', aggiornatoIl: serverTimestamp() });
  const changed = await getDocs(since(second.cell, second.seen));
  assert(changed.size === 1, `${changed.size} novità`);
  assert(changed.docs[0].id === target.id && changed.docs[0].data().stato === 'rimossa', 'rimozione non vista');
  second.seen = maxSeen(changed);
  // La rimozione non è nelle attive: chi apre la cella la prima volta non la riceve.
  const open = await getDocs(active(second.cell));
  assert(!open.docs.some(d => d.id === target.id), 'una rimossa è tra le attive');
  assert(open.size === 124, `${open.size} attive`);
})());
await check('(e) dopo «Elimina account e dati» la novità è la traccia anonima', (async () => {
  const target = await pick(second.cell, d => d.userId === 'prova4');
  const ownerDb = env.authenticatedContext('prova4', { firebase: { sign_in_provider: 'anonymous' } }).firestore();
  await setDoc(doc(ownerDb, 'segnalazioni/' + target.id), { cella: second.cell, stato: 'rimossa', aggiornatoIl: serverTimestamp() });
  const changed = await getDocs(since(second.cell, second.seen));
  assert(changed.size === 1 && changed.docs[0].id === target.id, `${changed.size} novità`);
  assert(JSON.stringify(Object.keys(changed.docs[0].data()).sort()) === JSON.stringify(['aggiornatoIl', 'cella', 'stato']), 'la traccia ha altri campi');
  assert(changed.docs[0].data().stato === 'rimossa', 'stato');
})());
await check('(e) le segnalazioni più cambiate dopo l\'ora vista arrivano in ordine, al massimo 300', (async () => {
  const snapshot = await getDocs(since(cities.C[0], Timestamp.fromMillis(0)));
  assert(snapshot.size === 125, `${snapshot.size}`);
  const times = snapshot.docs.map(d => d.data().aggiornatoIl.toMillis());
  assert(times.every((t, i) => i === 0 || t >= times[i - 1]), 'non in ordine');
})());

await env.cleanup();
console.log(`\n${ok} passati, ${fail} falliti`);
process.exit(fail ? 1 : 0);
