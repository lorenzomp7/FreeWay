import { initializeTestEnvironment, assertSucceeds, assertFails } from '@firebase/rules-unit-testing';
import { readFileSync } from 'node:fs';
import { doc, setDoc, getDoc, deleteDoc, collection, getDocs, updateDoc, serverTimestamp, Timestamp, arrayUnion, arrayRemove, deleteField, writeBatch, query, where } from 'firebase/firestore';

const env = await initializeTestEnvironment({
  projectId: 'demo-freeway',
  firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8'), host: '127.0.0.1', port: 8089 },
});
const ctx = (uid, provider) => env.authenticatedContext(uid, { firebase: { sign_in_provider: provider } }).firestore();
const alice = ctx('alice', 'password');
const guest = ctx('guest1', 'anonymous');
const guest2 = ctx('guest2', 'anonymous');
const anon = env.unauthenticatedContext().firestore();
const report = (uid, extra = {}) => ({ lat: 45.54, lng: 10.22, type: 'Gradino', category: 'Dislivello e pavimentazione', timestamp: serverTimestamp(), userId: uid, ...extra });
let ok = 0, fail = 0;
async function check(name, p) { try { await p; ok++; console.log('PASS', name); } catch (e) { fail++; console.log('FAIL', name, e.message); } }

// Come l'app: segnalazione + limiti nella stessa scrittura.
const add = (db, uid, id, data) => { const b = writeBatch(db); b.set(doc(db, 'segnalazioni/' + id), data ?? report(uid)); b.set(doc(db, 'limiti/' + uid), { lastReportAt: serverTimestamp() }, { merge: true }); return b.commit(); };
const remove = (db, uid, id) => { const b = writeBatch(db); b.delete(doc(db, 'segnalazioni/' + id)); b.set(doc(db, 'limiti/' + uid), { lastRemovalAt: serverTimestamp() }, { merge: true }); return b.commit(); };
// Sposta indietro nel tempo i limiti di un utente.
const age = (uid, field, seconds) => env.withSecurityRulesDisabled(c => setDoc(doc(c.firestore(), 'limiti/' + uid), { [field]: Timestamp.fromMillis(Date.now() - seconds * 1000) }, { merge: true }));
const seed = (id, data) => env.withSecurityRulesDisabled(c => setDoc(doc(c.firestore(), 'segnalazioni/' + id), data));

// --- creazione e limite di frequenza ---
await check('utente crea segnalazione', assertSucceeds(add(alice, 'alice', 'a1')));
await check('seconda segnalazione subito dopo rifiutata', assertFails(add(alice, 'alice', 'a2')));
await age('alice', 'lastReportAt', 20);
await check('dopo 20 s ancora rifiutata', assertFails(add(alice, 'alice', 'a2')));
await age('alice', 'lastReportAt', 31);
await check('dopo 31 s accettata', assertSucceeds(add(alice, 'alice', 'a2')));
await check('segnalazione senza aggiornare i limiti rifiutata', (async () => { await age('alice', 'lastReportAt', 60); await assertFails(setDoc(doc(alice, 'segnalazioni/a3'), report('alice'))); })());
await check('limiti con ora del client rifiutati', assertFails(setDoc(doc(guest, 'limiti/guest1'), { lastReportAt: Timestamp.fromMillis(0) })));
await check('limiti di un altro utente rifiutati', assertFails(setDoc(doc(guest, 'limiti/alice'), { lastReportAt: serverTimestamp() }, { merge: true })));
await check('campo estraneo nei limiti rifiutato', assertFails(setDoc(doc(guest, 'limiti/guest1'), { lastReportAt: serverTimestamp(), extra: 1 })));
await check('ospite crea segnalazione', assertSucceeds(add(guest, 'guest1', 'g1')));
await check('ospite senza account legge le segnalazioni', assertSucceeds(getDocs(collection(anon, 'segnalazioni'))));
await check('ospite legge', assertSucceeds(getDocs(collection(guest, 'segnalazioni'))));
await check('non autenticato non crea', assertFails(add(anon, 'x', 'n1')));

// --- validazione dei campi (limiti invecchiati prima di ogni prova) ---
const bad = async (name, data) => { await age('alice', 'lastReportAt', 60); await check(name, assertFails(add(alice, 'alice', 'bad', data))); };
await bad('userId altrui rifiutato', report('bob'));
await bad('timestamp client rifiutato', report('alice', { timestamp: Timestamp.fromDate(new Date(2020, 0, 1)) }));
await bad('campo extra rifiutato', report('alice', { extra: 1 }));
await bad('lat fuori range rifiutata', report('alice', { lat: 120 }));
await bad('tipo vuoto rifiutato', report('alice', { type: '' }));
await bad('categoria sconosciuta rifiutata', report('alice', { category: 'Inventata' }));
await check('modifica del tipo rifiutata', assertFails(updateDoc(doc(alice, 'segnalazioni/a1'), { type: 'Altro' })));

// --- conferme ---
const confirm = (db, uid, id = 'a1') => updateDoc(doc(db, 'segnalazioni/' + id), { confirmedBy: arrayUnion(uid), lastConfirmedAt: serverTimestamp() });
await check('ospite conferma ostacolo altrui', assertSucceeds(confirm(guest, 'guest1')));
await check('seconda conferma dello stesso utente rifiutata', assertFails(confirm(guest, 'guest1')));
await check('autrice non può confermare', assertFails(confirm(alice, 'alice')));
await check('conferma a nome di altri rifiutata', assertFails(confirm(ctx('dan', 'password'), 'eve')));

// --- voti "non c'è più" ---
const notThere = (db, uid, id = 'a1') => updateDoc(doc(db, 'segnalazioni/' + id), { notThereBy: arrayUnion(uid), lastNotThereAt: serverTimestamp() });
await check('ospite vota che non c\'è più', assertSucceeds(notThere(guest2, 'guest2')));
await check('secondo voto dello stesso utente rifiutato', assertFails(notThere(guest2, 'guest2')));
await check('autrice non può votare la propria', assertFails(notThere(alice, 'alice')));
await check('voto a nome di altri rifiutato', assertFails(notThere(ctx('dan', 'password'), 'eve')));
await check('voto con ora del client rifiutato', assertFails(updateDoc(doc(guest, 'segnalazioni/a1'), { notThereBy: arrayUnion('guest1'), lastNotThereAt: Timestamp.fromMillis(0) })));
await check('voto insieme ad altre modifiche rifiutato', assertFails(updateDoc(doc(guest, 'segnalazioni/a1'), { notThereBy: arrayUnion('guest1'), lastNotThereAt: serverTimestamp(), type: 'Altro' })));
await check('non autenticato non vota', assertFails(notThere(anon, 'x')));

// --- "Si riesce a passare in sedia a rotelle?" ---
const pass = (db, uid, field = 'passYesBy', id = 'a1') => updateDoc(doc(db, 'segnalazioni/' + id), { [field]: arrayUnion(uid), lastPassVoteAt: serverTimestamp() });
await check('ospite dice che si passa', assertSucceeds(pass(guest, 'guest1')));
await check('altra risposta dello stesso utente rifiutata', assertFails(pass(guest, 'guest1', 'passNoBy')));
await check('altro utente dice a fatica', assertSucceeds(pass(guest2, 'guest2', 'passHardBy')));
await check('autrice non risponde sulla propria', assertFails(pass(alice, 'alice', 'passNoBy')));
await check('risposta a nome di altri rifiutata', assertFails(pass(ctx('dan', 'password'), 'eve')));
await check('campo di risposta inventato rifiutato', assertFails(pass(ctx('dan', 'password'), 'dan', 'passMaybeBy')));
await check('risposta con ora del client rifiutata', assertFails(updateDoc(doc(ctx('dan', 'password'), 'segnalazioni/a1'), { passNoBy: arrayUnion('dan'), lastPassVoteAt: Timestamp.fromMillis(0) })));
await check('due risposte insieme rifiutate', assertFails(updateDoc(doc(ctx('dan', 'password'), 'segnalazioni/a1'), { passNoBy: arrayUnion('dan'), passYesBy: arrayUnion('dan'), lastPassVoteAt: serverTimestamp() })));
await check('risposta insieme ad altre modifiche rifiutata', assertFails(updateDoc(doc(ctx('dan', 'password'), 'segnalazioni/a1'), { passNoBy: arrayUnion('dan'), lastPassVoteAt: serverTimestamp(), type: 'Altro' })));
await check('non autenticato non risponde', assertFails(pass(anon, 'x')));

// --- "Grazie" a chi ha segnalato ---
const thank = (db, uid, id = 'a1') => updateDoc(doc(db, 'segnalazioni/' + id), { thankedBy: arrayUnion(uid), lastThankAt: serverTimestamp() });
await check('ospite ringrazia chi ha segnalato', assertSucceeds(thank(guest, 'guest1')));
await check('secondo grazie dello stesso utente rifiutato', assertFails(thank(guest, 'guest1')));
await check('autrice non ringrazia se stessa', assertFails(thank(alice, 'alice')));
await check('grazie a nome di altri rifiutato', assertFails(thank(ctx('dan', 'password'), 'eve')));
await check('grazie con ora del client rifiutato', assertFails(updateDoc(doc(guest2, 'segnalazioni/a1'), { thankedBy: arrayUnion('guest2'), lastThankAt: Timestamp.fromMillis(0) })));
await check('grazie insieme ad altre modifiche rifiutato', assertFails(updateDoc(doc(guest2, 'segnalazioni/a1'), { thankedBy: arrayUnion('guest2'), lastThankAt: serverTimestamp(), type: 'Altro' })));

// --- rimozione e limite di frequenza ---
await check('ospite non cancella altrui', assertFails(remove(guest2, 'guest2', 'a1')));
await check('ospite cancella la propria', assertSucceeds(remove(guest, 'guest1', 'g1')));
await check('cancellazione senza aggiornare i limiti rifiutata', (async () => { await seed('s1', { lat: 1, lng: 1, type: 'x', timestamp: Timestamp.now(), userId: 'z' }); const b = writeBatch(alice); b.delete(doc(alice, 'segnalazioni/s1')); await assertFails(b.commit()); })());
await check('utente cancella altrui', assertSucceeds(remove(alice, 'alice', 's1')));
await check('seconda rimozione subito dopo rifiutata', (async () => { await seed('s2', { lat: 1, lng: 1, type: 'x', timestamp: Timestamp.now(), userId: 'z' }); await assertFails(remove(alice, 'alice', 's2')); })());
await age('alice', 'lastRemovalAt', 11);
await check('rimozione dopo 11 s accettata', assertSucceeds(remove(alice, 'alice', 's2')));

// --- "L'ostacolo non c'è più": segnalazione risolta, i punti restano ---
const resolve = (db, uid, id, extra = {}) => { const b = writeBatch(db); b.update(doc(db, 'segnalazioni/' + id), { resolvedAt: serverTimestamp(), resolvedBy: uid, ...extra }); b.set(doc(db, 'limiti/' + uid), { lastRemovalAt: serverTimestamp() }, { merge: true }); return b.commit(); };
const resolveOwn = (db, uid, id) => updateDoc(doc(db, 'segnalazioni/' + id), { resolvedAt: serverTimestamp(), resolvedBy: uid });
await seed('r1', { lat: 1, lng: 1, type: 'x', timestamp: Timestamp.now(), userId: 'guest1' });
await seed('r2', { lat: 1, lng: 1, type: 'x', timestamp: Timestamp.now(), userId: 'z' });
await seed('r3', { lat: 1, lng: 1, type: 'x', timestamp: Timestamp.now(), userId: 'z' });
await check('ospite risolve la propria anche senza limiti', assertSucceeds(resolveOwn(guest, 'guest1', 'r1')));
await check('già risolta non si risolve di nuovo', assertFails(resolveOwn(guest, 'guest1', 'r1')));
await check('ospite non risolve quella altrui', assertFails(resolve(guest2, 'guest2', 'r2')));
await age('alice', 'lastRemovalAt', 11);
await check('utente risolve quella altrui', assertSucceeds(resolve(alice, 'alice', 'r2')));
await check('seconda risoluzione subito dopo rifiutata', assertFails(resolve(alice, 'alice', 'r3')));
await age('alice', 'lastRemovalAt', 11);
await check('risoluzione altrui senza limiti rifiutata', assertFails(updateDoc(doc(alice, 'segnalazioni/r3'), { resolvedAt: serverTimestamp(), resolvedBy: 'alice' })));
await check('risoluzione a nome di altri rifiutata', assertFails(resolve(alice, 'alice', 'r3', { resolvedBy: 'z' })));
await check('risoluzione con ora del client rifiutata', assertFails(resolve(alice, 'alice', 'r3', { resolvedAt: Timestamp.now() })));
await check('risoluzione che cambia altri campi rifiutata', assertFails(resolve(alice, 'alice', 'r3', { type: 'altro' })));
await check('utente risolve dopo l\'attesa', assertSucceeds(resolve(alice, 'alice', 'r3')));
await check('rimozione non cambia il limite delle segnalazioni', (async () => { await age('alice', 'lastReportAt', 60); await assertSucceeds(add(alice, 'alice', 'a9')); })());

// --- foto ---
const photo = (uid, extra = {}) => ({ data: '/9j/4AAQSkZJRg==', userId: uid, timestamp: serverTimestamp(), ...extra });
const addWithPhoto = (db, uid, id, { reportData, photoData, withPhoto = true } = {}) => {
  const b = writeBatch(db);
  b.set(doc(db, 'segnalazioni/' + id), reportData ?? report(uid, { hasPhoto: true }));
  if (withPhoto) b.set(doc(db, 'foto/' + id), photoData ?? photo(uid));
  b.set(doc(db, 'limiti/' + uid), { lastReportAt: serverTimestamp() }, { merge: true });
  return b.commit();
};
const fresh = () => age('alice', 'lastReportAt', 60);
await fresh();
await check('segnalazione con foto accettata', assertSucceeds(addWithPhoto(alice, 'alice', 'p1')));
await check('ospite legge la foto', assertSucceeds(getDoc(doc(guest, 'foto/p1'))));
await check('ospite senza account legge la foto visibile', assertSucceeds(getDoc(doc(anon, 'foto/p1'))));
await check('ospite senza account non elenca le foto', assertFails(getDocs(collection(anon, 'foto'))));
await check('nessuno elenca le foto', assertFails(getDocs(collection(guest, 'foto'))));
await fresh();
await check('hasPhoto senza foto rifiutato', assertFails(addWithPhoto(alice, 'alice', 'p2', { withPhoto: false })));
await fresh();
await check('foto senza hasPhoto rifiutata', assertFails(addWithPhoto(alice, 'alice', 'p3', { reportData: report('alice') })));
await fresh();
await check('foto a nome di altri rifiutata', assertFails(addWithPhoto(alice, 'alice', 'p4', { photoData: photo('bob') })));
await fresh();
await check('foto troppo grande rifiutata', assertFails(addWithPhoto(alice, 'alice', 'p5', { photoData: photo('alice', { data: 'a'.repeat(700001) }) })));
await fresh();
await check('foto con campo extra rifiutata', assertFails(addWithPhoto(alice, 'alice', 'p6', { photoData: photo('alice', { extra: 1 }) })));
await check('foto aggiunta a segnalazione esistente rifiutata', assertFails(setDoc(doc(alice, 'foto/a9'), photo('alice'))));
await check('foto sovrascritta rifiutata', assertFails(setDoc(doc(guest, 'foto/p1'), photo('guest1'))));
await check('foto cancellata da sola rifiutata', assertFails(writeBatch(alice).delete(doc(alice, 'foto/p1')).commit()));
await age('alice', 'lastRemovalAt', 11);
await check('foto cancellata con la segnalazione', assertSucceeds((() => { const b = writeBatch(alice); b.delete(doc(alice, 'segnalazioni/p1')); b.delete(doc(alice, 'foto/p1')); b.set(doc(alice, 'limiti/alice'), { lastRemovalAt: serverTimestamp() }, { merge: true }); return b.commit(); })()));

// --- «Si passa?» di chi segnala (campo impact, facoltativo) ---
await fresh();
await check('segnalazione con impact blocca accettata', assertSucceeds(add(alice, 'alice', 'imp1', report('alice', { impact: 'blocca' }))));
await fresh();
await check('segnalazione con impact rallenta accettata', assertSucceeds(add(alice, 'alice', 'imp2', report('alice', { impact: 'rallenta' }))));
await bad('impact informa rifiutato', report('alice', { impact: 'informa' }));
await bad('impact sconosciuto rifiutato', report('alice', { impact: 'forse' }));
await bad('impact booleano rifiutato', report('alice', { impact: true }));
await bad('impact numerico rifiutato', report('alice', { impact: 1 }));
await bad('impact null rifiutato', report('alice', { impact: null }));
await check('autrice non cambia impact', assertFails(updateDoc(doc(alice, 'segnalazioni/imp1'), { impact: 'rallenta' })));
await check('altri non cambiano impact', assertFails(updateDoc(doc(guest, 'segnalazioni/imp1'), { impact: 'rallenta' })));
// Un altro utente (non l'autore) non può aggiungere impact a una segnalazione esistente.
// Il caso dell'autore (aggiunta entro 10 minuti, mai cambiata dopo) è in «validOwnDetails» più sotto.
await check('impact aggiunto da chi non è l\'autore rifiutato', assertFails(updateDoc(doc(guest, 'segnalazioni/a9'), { impact: 'blocca' })));
await check('voto insieme a impact rifiutato', assertFails(updateDoc(doc(guest, 'segnalazioni/imp1'), { passNoBy: arrayUnion('guest1'), lastPassVoteAt: serverTimestamp(), impact: 'rallenta' })));
await fresh();
await check('foto con impact accettata', assertSucceeds(addWithPhoto(alice, 'alice', 'imp3', { reportData: report('alice', { hasPhoto: true, impact: 'blocca' }) })));

// --- voti sul posto e da remoto (punto 32) ---
// La banda la dichiara l'app; le regole tengono coerenti gli elenchi.
const vote = (db, uid, id, list, stamp, extra = {}) => updateDoc(doc(db, 'segnalazioni/' + id), { [list]: arrayUnion(uid), [stamp]: serverTimestamp(), ...extra });
const base = (uid, extra = {}) => ({ lat: 1, lng: 1, type: 'x', timestamp: Timestamp.now(), userId: uid, ...extra });
const remo = ctx('remo', 'password');
const remo2 = ctx('remo2', 'anonymous');
const remo3 = ctx('remo3', 'anonymous');
await seed('v1', base('z'));
await seed('v2', base('remo'));
await check('conferma da remoto senza lastConfirmedAt', assertSucceeds(vote(remo, 'remo', 'v1', 'confirmedRemoteBy', 'lastRemoteVoteAt')));
await check('seconda conferma da remoto rifiutata', assertFails(vote(remo, 'remo', 'v1', 'confirmedRemoteBy', 'lastRemoteVoteAt')));
await check('conferma da remoto con lastConfirmedAt rifiutata', assertFails(vote(remo2, 'remo2', 'v1', 'confirmedRemoteBy', 'lastRemoteVoteAt', { lastConfirmedAt: serverTimestamp() })));
await check('conferma da remoto con ora del client rifiutata', assertFails(updateDoc(doc(remo2, 'segnalazioni/v1'), { confirmedRemoteBy: arrayUnion('remo2'), lastRemoteVoteAt: Timestamp.fromMillis(0) })));
await check('conferma da remoto a nome di altri rifiutata', assertFails(vote(remo2, 'eve', 'v1', 'confirmedRemoteBy', 'lastRemoteVoteAt')));
await check('autrice non conferma da remoto la propria', assertFails(vote(remo, 'remo', 'v2', 'confirmedRemoteBy', 'lastRemoteVoteAt')));
await check('conferma sul posto dopo una da remoto senza toglierla rifiutata', assertFails(vote(remo, 'remo', 'v1', 'confirmedBy', 'lastConfirmedAt')));
await check('conferma sul posto dopo una da remoto, spostandola', assertSucceeds(vote(remo, 'remo', 'v1', 'confirmedBy', 'lastConfirmedAt', { confirmedRemoteBy: arrayRemove('remo') })));
await check('conferma da remoto dopo una sul posto rifiutata', assertFails(vote(remo, 'remo', 'v1', 'confirmedRemoteBy', 'lastRemoteVoteAt')));
await check('altro utente conferma da remoto', assertSucceeds(vote(remo2, 'remo2', 'v1', 'confirmedRemoteBy', 'lastRemoteVoteAt')));
await seed('v4', base('z', { confirmedRemoteBy: ['x', 'y'] }));
await check('conferma sul posto «vecchio formato» con voti da remoto di altri', assertSucceeds(vote(remo3, 'remo3', 'v4', 'confirmedBy', 'lastConfirmedAt')));
await check('conferma sul posto che toglie la remota di un altro rifiutata', assertFails(vote(remo3, 'remo3', 'v1', 'confirmedBy', 'lastConfirmedAt', { confirmedRemoteBy: arrayRemove('remo2') })));
await check('«non c\'è più» da remoto', assertSucceeds(vote(remo2, 'remo2', 'v1', 'notThereRemoteBy', 'lastRemoteVoteAt')));
await check('secondo «non c\'è più» da remoto rifiutato', assertFails(vote(remo2, 'remo2', 'v1', 'notThereRemoteBy', 'lastRemoteVoteAt')));
await check('«non c\'è più» da remoto con lastNotThereAt rifiutato', assertFails(vote(remo, 'remo', 'v1', 'notThereRemoteBy', 'lastRemoteVoteAt', { lastNotThereAt: serverTimestamp() })));
await check('autrice non vota da remoto la propria', assertFails(vote(remo, 'remo', 'v2', 'notThereRemoteBy', 'lastRemoteVoteAt')));
await check('«non c\'è più» sul posto', assertSucceeds(vote(remo, 'remo', 'v1', 'notThereBy', 'lastNotThereAt')));
await check('«non c\'è più» da remoto dopo uno sul posto rifiutato', assertFails(vote(remo, 'remo', 'v1', 'notThereRemoteBy', 'lastRemoteVoteAt')));
await check('«non c\'è più» sul posto dopo uno da remoto, spostandolo', assertSucceeds(vote(remo2, 'remo2', 'v1', 'notThereBy', 'lastNotThereAt', { notThereRemoteBy: arrayRemove('remo2') })));
await check('«si passa?» da remoto', assertSucceeds(vote(remo, 'remo', 'v1', 'passYesRemoteBy', 'lastRemoteVoteAt')));
await check('altra risposta da remoto dello stesso utente rifiutata', assertFails(vote(remo, 'remo', 'v1', 'passNoRemoteBy', 'lastRemoteVoteAt')));
await check('due risposte da remoto insieme rifiutate', assertFails(updateDoc(doc(remo2, 'segnalazioni/v1'), { passYesRemoteBy: arrayUnion('remo2'), passNoRemoteBy: arrayUnion('remo2'), lastRemoteVoteAt: serverTimestamp() })));
await check('risposta da remoto con lastPassVoteAt rifiutata', assertFails(vote(remo2, 'remo2', 'v1', 'passNoRemoteBy', 'lastRemoteVoteAt', { lastPassVoteAt: serverTimestamp() })));
await check('autrice non risponde da remoto sulla propria', assertFails(vote(remo, 'remo', 'v2', 'passYesRemoteBy', 'lastRemoteVoteAt')));
await check('risposta sul posto dopo una da remoto senza toglierla rifiutata', assertFails(vote(remo, 'remo', 'v1', 'passNoBy', 'lastPassVoteAt')));
await check('risposta sul posto dopo una da remoto, spostandola', assertSucceeds(vote(remo, 'remo', 'v1', 'passNoBy', 'lastPassVoteAt', { passYesRemoteBy: arrayRemove('remo') })));
await check('risposta da remoto dopo una sul posto rifiutata', assertFails(vote(remo, 'remo', 'v1', 'passHardRemoteBy', 'lastRemoteVoteAt')));
await seed('v3', base('z', { confirmedRemoteBy: ['wd', 'x'], notThereRemoteBy: ['wd'], passYesRemoteBy: ['wd'], passHardRemoteBy: ['wd', 'x'], passNoRemoteBy: ['wd'] }));
const wd = ctx('wd', 'anonymous');
for (const field of ['confirmedRemoteBy', 'notThereRemoteBy', 'passYesRemoteBy', 'passHardRemoteBy', 'passNoRemoteBy']) {
  await check('ritiro del proprio voto da remoto: ' + field, assertSucceeds(updateDoc(doc(wd, 'segnalazioni/v3'), { [field]: arrayRemove('wd') })));
}
await check('ritiro del voto da remoto di un altro rifiutato', assertFails(updateDoc(doc(wd, 'segnalazioni/v3'), { passHardRemoteBy: arrayRemove('x') })));
await fresh();
await check('segnalazione da remoto accettata', assertSucceeds(add(alice, 'alice', 'rm1', report('alice', { remote: true }))));
await bad('remote false rifiutato', report('alice', { remote: false }));
await bad('remote stringa rifiutato', report('alice', { remote: 'si' }));
await bad('remote numerico rifiutato', report('alice', { remote: 1 }));
await check('remote cambiato dopo rifiutato', assertFails(updateDoc(doc(alice, 'segnalazioni/rm1'), { remote: false })));
await check('remote aggiunto dopo rifiutato', assertFails(updateDoc(doc(guest, 'segnalazioni/a9'), { remote: true })));
await fresh();
await check('da remoto con foto e impact accettata', assertSucceeds(addWithPhoto(alice, 'alice', 'rm2', { reportData: report('alice', { hasPhoto: true, impact: 'blocca', remote: true }) })));

// --- viaggio condiviso ---
const tripId = 'Tr1pAbCdEfGhIjKlMnOp';
const inHours = h => Timestamp.fromMillis(Date.now() + h * 3600 * 1000);
const trip = (uid, extra = {}) => ({ ownerId: uid, lat: 45.54, lng: 10.22, accuracy: 8, destLat: 45.55, destLng: 10.23, destName: 'Piazza Loggia', remainingMeters: 900, remainingSeconds: 720, arrived: false, updatedAt: serverTimestamp(), expiresAt: inHours(2), ...extra });
await check('crea viaggio condiviso', assertSucceeds(setDoc(doc(guest, 'viaggi/' + tripId), trip('guest1'))));
await check('chiunque col link legge il viaggio', assertSucceeds(getDoc(doc(anon, 'viaggi/' + tripId))));
await check('nessuno elenca i viaggi', assertFails(getDocs(collection(anon, 'viaggi'))));
await check('viaggio a nome di altri rifiutato', assertFails(setDoc(doc(guest, 'viaggi/Tr1pAltruiXXXXXXXXXX'), trip('alice'))));
await check('viaggio oltre 4 ore rifiutato', assertFails(setDoc(doc(guest, 'viaggi/Tr1pLungoXXXXXXXXXXX'), trip('guest1', { expiresAt: inHours(5) }))));
await check('id corto rifiutato', assertFails(setDoc(doc(guest, 'viaggi/corto'), trip('guest1'))));
await check('campo extra nel viaggio rifiutato', assertFails(setDoc(doc(guest, 'viaggi/Tr1pExtraXXXXXXXXXXX'), trip('guest1', { email: 'x@y.z' }))));
await check('aggiornamento troppo ravvicinato rifiutato', assertFails(updateDoc(doc(guest, 'viaggi/' + tripId), { lat: 45.541, updatedAt: serverTimestamp() })));
await env.withSecurityRulesDisabled(c => updateDoc(doc(c.firestore(), 'viaggi/' + tripId), { updatedAt: Timestamp.fromMillis(Date.now() - 10000) }));
await check('posizione aggiornata dopo 10 s', assertSucceeds(updateDoc(doc(guest, 'viaggi/' + tripId), { lat: 45.541, updatedAt: serverTimestamp() })));
await env.withSecurityRulesDisabled(c => updateDoc(doc(c.firestore(), 'viaggi/' + tripId), { updatedAt: Timestamp.fromMillis(Date.now() - 10000) }));
await check('altri non aggiornano il viaggio', assertFails(updateDoc(doc(alice, 'viaggi/' + tripId), { lat: 1, updatedAt: serverTimestamp() })));
await check('destinazione non modificabile', assertFails(updateDoc(doc(guest, 'viaggi/' + tripId), { destName: 'Altro', updatedAt: serverTimestamp() })));
await check('scadenza non allungabile', assertFails(updateDoc(doc(guest, 'viaggi/' + tripId), { expiresAt: inHours(3), updatedAt: serverTimestamp() })));
await check('altri non cancellano il viaggio', assertFails(deleteDoc(doc(alice, 'viaggi/' + tripId))));
await env.withSecurityRulesDisabled(c => setDoc(doc(c.firestore(), 'viaggi/Tr1pScadutoXXXXXXXXX'), { ...trip('guest1'), updatedAt: Timestamp.now(), expiresAt: Timestamp.fromMillis(Date.now() - 3600 * 1000) }));
await check('viaggio scaduto non leggibile col link', assertFails(getDoc(doc(anon, 'viaggi/Tr1pScadutoXXXXXXXXX'))));
await check('chi condivide interrompe', assertSucceeds(deleteDoc(doc(guest, 'viaggi/' + tripId))));

// --- "Com'era l'ingresso?" ---
const entrance = (uid, extra = {}) => ({ lat: 45.54, lng: 10.22, answer: 'accessibile', timestamp: serverTimestamp(), userId: uid, ...extra });
const addEntrance = (db, uid, id, data) => { const b = writeBatch(db); b.set(doc(db, 'ingressi/' + id), data ?? entrance(uid)); b.set(doc(db, 'limiti/' + uid), { lastEntranceAt: serverTimestamp() }, { merge: true }); return b.commit(); };
await check('ospite risponde sull\'ingresso', assertSucceeds(addEntrance(guest, 'guest1', 'i1')));
await check('ospite legge le risposte', assertSucceeds(getDocs(collection(guest2, 'ingressi'))));
await check('ospite senza account legge le risposte', assertSucceeds(getDocs(collection(anon, 'ingressi'))));
await check('ospite senza account non risponde', assertFails(addEntrance(anon, 'x', 'i-anon')));
await check('seconda risposta subito dopo rifiutata', assertFails(addEntrance(guest, 'guest1', 'i2')));
await age('guest1', 'lastEntranceAt', 61);
await check('risposta dopo 61 s accettata', assertSucceeds(addEntrance(guest, 'guest1', 'i2', entrance('guest1', { answer: 'gradini' }))));
const badEntrance = async (name, data) => { await age('alice', 'lastEntranceAt', 120); await check(name, assertFails(addEntrance(alice, 'alice', 'ibad', data))); };
await badEntrance('risposta sconosciuta rifiutata', entrance('alice', { answer: 'forse' }));
await badEntrance('risposta a nome di altri rifiutata', entrance('bob'));
await badEntrance('risposta con campo extra rifiutata', entrance('alice', { note: 'x' }));
await badEntrance('risposta con ora del client rifiutata', entrance('alice', { timestamp: Timestamp.fromMillis(0) }));
await check('risposta senza aggiornare i limiti rifiutata', (async () => { await age('alice', 'lastEntranceAt', 120); await assertFails(setDoc(doc(alice, 'ingressi/i3'), entrance('alice'))); })());
await check('risposta non modificabile', assertFails(updateDoc(doc(guest, 'ingressi/i1'), { answer: 'gradini' })));
await check('risposta altrui non cancellabile', assertFails(writeBatch(guest2).delete(doc(guest2, 'ingressi/i1')).commit()));

// --- eliminazione dei propri dati (art. 17 GDPR) ---
await seed('e1', { lat: 1, lng: 1, type: 'x', timestamp: Timestamp.now(), userId: 'erin', confirmedBy: ['frank', 'erin2'], notThereBy: ['frank'] });
await seed('e2', { lat: 1, lng: 1, type: 'x', timestamp: Timestamp.now(), userId: 'frank' });
await seed('e3', { lat: 1, lng: 1, type: 'x', timestamp: Timestamp.now(), userId: 'frank' });
const frank = ctx('frank', 'anonymous');
await check('ospite cancella le proprie senza attendere', (async () => { await assertSucceeds(deleteDoc(doc(frank, 'segnalazioni/e2'))); await assertSucceeds(deleteDoc(doc(frank, 'segnalazioni/e3'))); })());
await check('ritiro della propria conferma', assertSucceeds(updateDoc(doc(frank, 'segnalazioni/e1'), { confirmedBy: arrayRemove('frank') })));
await check('ritiro del proprio voto', assertSucceeds(updateDoc(doc(frank, 'segnalazioni/e1'), { notThereBy: arrayRemove('frank') })));
await check('ritiro della conferma di un altro rifiutato', assertFails(updateDoc(doc(frank, 'segnalazioni/e1'), { confirmedBy: arrayRemove('erin2') })));
await check('ritiro insieme ad altre modifiche rifiutato', (async () => { await seed('e4', { lat: 1, lng: 1, type: 'x', timestamp: Timestamp.now(), userId: 'erin', confirmedBy: ['frank'] }); await assertFails(updateDoc(doc(frank, 'segnalazioni/e4'), { confirmedBy: arrayRemove('frank'), type: 'Altro' })); })());
await check('ospite non cancella altrui nemmeno così', assertFails(deleteDoc(doc(frank, 'segnalazioni/e1'))));
await seed('e6', { lat: 1, lng: 1, type: 'x', timestamp: Timestamp.now(), userId: 'erin', thankedBy: ['frank'], passNoBy: ['frank', 'x'] });
await check('ritiro del proprio grazie', assertSucceeds(updateDoc(doc(frank, 'segnalazioni/e6'), { thankedBy: arrayRemove('frank') })));
await check('ritiro della propria risposta sul passaggio', assertSucceeds(updateDoc(doc(frank, 'segnalazioni/e6'), { passNoBy: arrayRemove('frank') })));
await check('chi ha risposto sull\'ingresso cancella la risposta', assertSucceeds(deleteDoc(doc(guest, 'ingressi/i1'))));
await check('chi condivide elenca i propri viaggi', (async () => { await setDoc(doc(guest, 'viaggi/Tr1pMioXXXXXXXXXXXXX'), trip('guest1')); await assertSucceeds(getDocs(query(collection(guest, 'viaggi'), where('ownerId', '==', 'guest1')))); })());
await check('nessuno elenca i viaggi degli altri', assertFails(getDocs(query(collection(alice, 'viaggi'), where('ownerId', '==', 'guest1')))));
await check('limiti cancellati subito dopo una segnalazione rifiutati', (async () => { await add(alice, 'alice', 'e5').catch(() => {}); await age('alice', 'lastRemovalAt', 60); await env.withSecurityRulesDisabled(c => setDoc(doc(c.firestore(), 'limiti/alice'), { lastReportAt: Timestamp.now() }, { merge: true })); await assertFails(deleteDoc(doc(alice, 'limiti/alice'))); })());
await check('limiti cancellati dopo i tempi minimi', (async () => { await age('alice', 'lastReportAt', 31); await age('alice', 'lastRemovalAt', 11); await age('alice', 'lastEntranceAt', 61); await assertSucceeds(deleteDoc(doc(alice, 'limiti/alice'))); })());
await check('limiti di un altro utente non cancellabili', (async () => { await age('guest1', 'lastReportAt', 60); await age('guest1', 'lastRemovalAt', 60); await assertFails(deleteDoc(doc(alice, 'limiti/guest1'))); })());

// --- segnalazioni di contenuti (punti 33 e 59) ---
// Come l'app: documento di moderazione + segnalazione + limiti in una scrittura.
const flag = (db, uid, reportId, reason, update, { guest = false, extraFlag = {}, flagId } = {}) => {
  const b = writeBatch(db);
  b.set(doc(db, 'moderazione/' + (flagId ?? reportId + '_' + uid)), { reportId, userId: uid, reason, timestamp: serverTimestamp(), guest, ...extraFlag });
  if (update) b.update(doc(db, 'segnalazioni/' + reportId), update);
  b.set(doc(db, 'limiti/' + uid), { lastFlagAt: serverTimestamp() }, { merge: true });
  return b.commit();
};
const photoFlag = (uid, registered, hidden) => ({ photoFlaggedBy: arrayUnion(uid), photoFlagRegistered: registered, photoHidden: hidden });
const ageFlag = (uid, seconds = 31) => age(uid, 'lastFlagAt', seconds);
const admin = () => env.withSecurityRulesDisabled(c => setDoc(doc(c.firestore(), 'amministratori/admin1'), {}));
const seedPhoto = async (id, owner) => {
  await seed(id, base(owner, { hasPhoto: true }));
  await env.withSecurityRulesDisabled(c => setDoc(doc(c.firestore(), 'foto/' + id), { data: '/9j/', userId: owner, timestamp: Timestamp.now() }));
};
// Legge una segnalazione senza regole (per controllare il risultato).
const raw = async id => { let data; await env.withSecurityRulesDisabled(async c => { data = (await getDoc(doc(c.firestore(), 'segnalazioni/' + id))).data(); }); return data; };
const expectField = async (id, field, value) => { const data = await raw(id); if (data[field] !== value) throw new Error(`${field} = ${data[field]}, atteso ${value}`); };
const ph = ctx('ph', 'password');
const r1 = ctx('r1', 'password');
const r2 = ctx('r2', 'password');
const r3 = ctx('r3', 'password');
const g3 = ctx('g3', 'anonymous');
const g4 = ctx('g4', 'anonymous');
const g5 = ctx('g5', 'anonymous');
const adminDb = ctx('admin1', 'password');
for (const id of ['f1', 'f2', 'f3', 'f4', 'f5', 'f6', 'f7', 'f8']) await seedPhoto(id, 'ph');
await seed('nf1', base('ph'));
await seed('u1', base('ph'));

// Motivi gravi: nascondono subito solo da un account registrato (D1).
await check('ospite «persona» non nasconde da solo', assertFails(flag(g3, 'g3', 'f1', 'persona', photoFlag('g3', false, true), { guest: true })));
await check('ospite «persona» conta come una segnalazione', assertSucceeds(flag(g3, 'g3', 'f1', 'persona', photoFlag('g3', false, false), { guest: true })));
await ageFlag('g3');
await check('stesso utente non segnala due volte', assertFails(flag(g3, 'g3', 'f1', 'offensiva', photoFlag('g3', false, false), { guest: true })));
await check('registrato «persona» che non nasconde rifiutato', assertFails(flag(r1, 'r1', 'f2', 'persona', photoFlag('r1', true, false))));
await check('registrato «persona» nasconde subito', assertSucceeds(flag(r1, 'r1', 'f2', 'persona', photoFlag('r1', true, true))));
await check('seconda da registrato dopo un ospite che non nasconde rifiutata', assertFails(flag(r3, 'r3', 'f1', 'non_aggiornata', photoFlag('r3', true, false))));
await check('seconda da registrato dopo un ospite nasconde', assertSucceeds(flag(r3, 'r3', 'f1', 'non_aggiornata', photoFlag('r3', true, true))));
await check('foto già nascosta non si segnala', assertFails(flag(r2, 'r2', 'f2', 'non_aggiornata', photoFlag('r2', true, true))));

// Motivi normali: due persone, almeno una registrata.
await check('prima «non aggiornata» che nasconde rifiutata', assertFails(flag(r2, 'r2', 'f3', 'non_aggiornata', photoFlag('r2', true, true))));
await check('prima «non aggiornata» non nasconde', assertSucceeds(flag(r2, 'r2', 'f3', 'non_aggiornata', photoFlag('r2', true, false))));
await check('seconda che non nasconde rifiutata', assertFails(flag(g4, 'g4', 'f3', 'non_pertinente', photoFlag('g4', true, false), { guest: true })));
await check('seconda (ospite dopo un registrato) nasconde', assertSucceeds(flag(g4, 'g4', 'f3', 'non_pertinente', photoFlag('g4', true, true), { guest: true })));
await ageFlag('g3');
await check('prima segnalazione di un ospite', assertSucceeds(flag(g3, 'g3', 'f4', 'non_aggiornata', photoFlag('g3', false, false), { guest: true })));
await check('due ospiti non nascondono la foto (D1)', assertFails(flag(g5, 'g5', 'f4', 'non_pertinente', photoFlag('g5', false, true), { guest: true })));
await check('ospite che si dice registrato rifiutato', assertFails(flag(g5, 'g5', 'f4', 'non_pertinente', photoFlag('g5', true, false), { guest: true })));
await check('secondo ospite: la foto resta visibile', assertSucceeds(flag(g5, 'g5', 'f4', 'non_pertinente', photoFlag('g5', false, false), { guest: true })));
await ageFlag('r1');
await check('poi un registrato la nasconde', assertSucceeds(flag(r1, 'r1', 'f4', 'non_aggiornata', photoFlag('r1', true, true))));
await check('autrice non segnala la propria foto', assertFails(flag(ph, 'ph', 'f5', 'persona', photoFlag('ph', true, true))));

// Documenti di moderazione non validi (r2 su f5, altrimenti accettato).
await ageFlag('r2');
await check('motivo inventato rifiutato', assertFails(flag(r2, 'r2', 'f5', 'brutta', photoFlag('r2', true, false))));
await check('id di moderazione altrui rifiutato', assertFails(flag(r2, 'r2', 'f5', 'non_aggiornata', photoFlag('r2', true, false), { flagId: 'f5_r9' })));
await check('moderazione a nome di altri rifiutata', assertFails(flag(r2, 'r2', 'f5', 'non_aggiornata', photoFlag('r2', true, false), { extraFlag: { userId: 'r1' } })));
await check('moderazione con ora del client rifiutata', assertFails(flag(r2, 'r2', 'f5', 'non_aggiornata', photoFlag('r2', true, false), { extraFlag: { timestamp: Timestamp.fromMillis(0) } })));
await check('moderazione con campo extra rifiutata', assertFails(flag(r2, 'r2', 'f5', 'non_aggiornata', photoFlag('r2', true, false), { extraFlag: { nota: 'x' } })));
await check('registrato che si dice ospite rifiutato', assertFails(flag(r2, 'r2', 'f5', 'non_aggiornata', photoFlag('r2', true, false), { guest: true })));
await ageFlag('g4');
await check('ospite che si dice registrato (guest false) rifiutato', assertFails(flag(g4, 'g4', 'f5', 'non_aggiornata', photoFlag('g4', false, false))));
await check('photoFlaggedBy senza moderazione rifiutato', assertFails(updateDoc(doc(r2, 'segnalazioni/f5'), photoFlag('r2', true, false))));
await check('moderazione senza photoFlaggedBy rifiutata', assertFails(flag(r2, 'r2', 'f5', 'non_aggiornata', null)));
await check('motivo della foto su segnalazione senza foto rifiutato', assertFails(flag(r2, 'r2', 'nf1', 'persona', photoFlag('r2', true, true))));
await check('segnalazione della foto da registrato', assertSucceeds(flag(r2, 'r2', 'f5', 'non_aggiornata', photoFlag('r2', true, false))));
await check('seconda segnalazione di contenuti subito dopo rifiutata', assertFails(flag(r2, 'r2', 'f6', 'non_aggiornata', photoFlag('r2', true, false))));
await ageFlag('r2', 20);
await check('dopo 20 s ancora rifiutata', assertFails(flag(r2, 'r2', 'f6', 'non_aggiornata', photoFlag('r2', true, false))));
await ageFlag('r2');
await check('dopo 31 s accettata', assertSucceeds(flag(r2, 'r2', 'f6', 'non_aggiornata', photoFlag('r2', true, false))));

// «Falsa o non affidabile».
await ageFlag('r1');
await check('«falsa» con documento di moderazione', assertSucceeds(flag(r1, 'r1', 'u1', 'falsa', { unreliableBy: arrayUnion('r1') })));
await check('«falsa» senza moderazione rifiutata', assertFails(updateDoc(doc(r2, 'segnalazioni/u1'), { unreliableBy: arrayUnion('r2') })));
await ageFlag('r2');
await check('«falsa» che tocca photoHidden rifiutata', assertFails(flag(r2, 'r2', 'u1', 'falsa', { unreliableBy: arrayUnion('r2'), photoHidden: true })));
await check('«falsa» senza unreliableBy rifiutata', assertFails(flag(r2, 'r2', 'u1', 'falsa', null)));
await check('«falsa» sulla propria rifiutata', assertFails(flag(ph, 'ph', 'u1', 'falsa', { unreliableBy: arrayUnion('ph') })));

// Ritiro (GDPR) e nuova segnalazione senza un documento di moderazione nuovo.
await check('ritiro da unreliableBy', assertSucceeds(updateDoc(doc(r1, 'segnalazioni/u1'), { unreliableBy: arrayRemove('r1') })));
await ageFlag('r1');
await check('ritiro e nuova «falsa» senza documento di moderazione rifiutata', assertFails(updateDoc(doc(r1, 'segnalazioni/u1'), { unreliableBy: arrayUnion('r1') })));
await check('ritiro e nuova «falsa» sopra il vecchio documento rifiutata', assertFails(flag(r1, 'r1', 'u1', 'falsa', { unreliableBy: arrayUnion('r1') })));
await check('registrato che si ritira senza azzerare photoFlagRegistered rifiutato', assertFails(updateDoc(doc(r2, 'segnalazioni/f6'), { photoFlaggedBy: arrayRemove('r2') })));
await check('registrato si ritira dalla foto e azzera photoFlagRegistered', assertSucceeds(updateDoc(doc(r2, 'segnalazioni/f6'), { photoFlaggedBy: arrayRemove('r2'), photoFlagRegistered: false })));
await check('photoFlagRegistered azzerato', expectField('f6', 'photoFlagRegistered', false));
await ageFlag('r2');
await check('ritiro e nuova segnalazione della foto senza documento di moderazione rifiutata', assertFails(updateDoc(doc(r2, 'segnalazioni/f6'), photoFlag('r2', true, false))));
await check('ritiro e nuova segnalazione della foto sopra il vecchio documento rifiutata', assertFails(flag(r2, 'r2', 'f6', 'non_aggiornata', photoFlag('r2', true, false))));
await ageFlag('g4');
await check('dopo il ritiro un ospite da solo non nasconde', assertSucceeds(flag(g4, 'g4', 'f6', 'non_aggiornata', photoFlag('g4', false, false), { guest: true })));
await check('ospite che si ritira e tocca photoFlagRegistered rifiutato', assertFails(updateDoc(doc(g3, 'segnalazioni/f4'), { photoFlaggedBy: arrayRemove('g3'), photoFlagRegistered: false })));
await check('ospite si ritira dalla foto', assertSucceeds(updateDoc(doc(g3, 'segnalazioni/f4'), { photoFlaggedBy: arrayRemove('g3') })));
await check('il ritiro non toglie photoHidden', expectField('f4', 'photoHidden', true));

// Foto nascosta: la vedono solo l'autrice e l'amministratore.
await admin();
await check('foto nascosta: gli altri non la leggono', assertFails(getDoc(doc(r2, 'foto/f2'))));
await check('foto nascosta: l\'ospite senza account non la legge', assertFails(getDoc(doc(anon, 'foto/f2'))));
await check('foto nascosta: l\'autrice la legge', assertSucceeds(getDoc(doc(ph, 'foto/f2'))));
await check('foto nascosta: l\'amministratore la legge', assertSucceeds(getDoc(doc(adminDb, 'foto/f2'))));
await check('foto visibile: gli altri la leggono', assertSucceeds(getDoc(doc(r2, 'foto/f7'))));
await check('neanche l\'amministratore elenca le foto', assertFails(getDocs(collection(adminDb, 'foto'))));

// Documenti di moderazione.
await check('chi ha segnalato legge la propria', assertSucceeds(getDoc(doc(g3, 'moderazione/f1_g3'))));
await check('gli altri non la leggono', assertFails(getDoc(doc(r2, 'moderazione/f1_g3'))));
await check('chi ha segnalato elenca le proprie', assertSucceeds(getDocs(query(collection(g3, 'moderazione'), where('userId', '==', 'g3')))));
await check('l\'amministratore elenca quelle di una segnalazione', assertSucceeds(getDocs(query(collection(adminDb, 'moderazione'), where('reportId', '==', 'f3')))));
await check('un ospite non elenca la moderazione', assertFails(getDocs(collection(g3, 'moderazione'))));
await check('moderazione non modificabile', assertFails(updateDoc(doc(g3, 'moderazione/f1_g3'), { reason: 'offensiva' })));
await check('gli altri non la cancellano', assertFails(deleteDoc(doc(r2, 'moderazione/f1_r3'))));
await check('l\'amministratore la cancella', assertSucceeds(deleteDoc(doc(adminDb, 'moderazione/f4_g5'))));
await check('chi ha segnalato la cancella', assertSucceeds(deleteDoc(doc(g4, 'moderazione/f3_g4'))));

// Controllo dell'amministratore.
const reviewOk = () => ({ photoHidden: false, photoFlaggedBy: [], photoFlagRegistered: false, photoReview: 'ok', photoReviewedAt: serverTimestamp() });
await check('un utente non rimette visibile la foto', assertFails(updateDoc(doc(r2, 'segnalazioni/f3'), reviewOk())));
await check('un utente non toglie photoHidden', assertFails(updateDoc(doc(r2, 'segnalazioni/f2'), { photoHidden: false })));
await check('un utente non cambia photoReview', assertFails(updateDoc(doc(r2, 'segnalazioni/f4'), { photoReview: 'ok', photoReviewedAt: serverTimestamp() })));
await check('un utente non toglie hasPhoto', assertFails(updateDoc(doc(r2, 'segnalazioni/f7'), { hasPhoto: false })));
await check('revisione con esito inventato rifiutata', assertFails(updateDoc(doc(adminDb, 'segnalazioni/f2'), { photoReview: 'forse', photoReviewedAt: serverTimestamp() })));
await check('revisione con ora del client rifiutata', assertFails(updateDoc(doc(adminDb, 'segnalazioni/f2'), { photoReview: 'ok', photoReviewedAt: Timestamp.fromMillis(0) })));
await check('l\'amministratore rimette visibile la foto', assertSucceeds((() => { const b = writeBatch(adminDb); b.delete(doc(adminDb, 'moderazione/f3_r2')); b.update(doc(adminDb, 'segnalazioni/f3'), reviewOk()); return b.commit(); })()));
await check('l\'amministratore elimina la foto e archivia le segnalazioni', assertSucceeds((() => { const b = writeBatch(adminDb); b.delete(doc(adminDb, 'foto/f2')); b.delete(doc(adminDb, 'moderazione/f2_r1')); b.update(doc(adminDb, 'segnalazioni/f2'), { hasPhoto: false, photoHidden: false, photoFlaggedBy: [], photoFlagRegistered: false, photoReview: 'rimossa', photoReviewedAt: serverTimestamp() }); return b.commit(); })()));
await check('chi non è amministratore non elimina la foto altrui', assertFails(writeBatch(r2).delete(doc(r2, 'foto/f7')).commit()));
await check('l\'amministratore toglie la segnalazione dalla mappa', assertSucceeds(updateDoc(doc(adminDb, 'segnalazioni/f4'), { resolvedAt: serverTimestamp(), resolvedBy: 'admin1', photoFlaggedBy: [], photoFlagRegistered: false, unreliableBy: [] })));
await ageFlag('r3');
await check('un secondo utente dice «falsa»', assertSucceeds(flag(r3, 'r3', 'u1', 'falsa', { unreliableBy: arrayUnion('r3') })));
await check('l\'amministratore archivia «non affidabile»', assertSucceeds(updateDoc(doc(adminDb, 'segnalazioni/u1'), { unreliableBy: [] })));
await check('l\'amministratore archivia due volte (niente da cambiare)', assertSucceeds(updateDoc(doc(adminDb, 'segnalazioni/u1'), { unreliableBy: [] })));
await check('una scrittura che non cambia niente è rifiutata agli altri', assertFails(updateDoc(doc(r2, 'segnalazioni/u1'), { unreliableBy: [] })));
await check('l\'amministratore segnala lui stesso una foto', assertSucceeds(flag(adminDb, 'admin1', 'f7', 'non_aggiornata', photoFlag('admin1', true, false))));
await check('e poi la archivia', assertSucceeds(updateDoc(doc(adminDb, 'segnalazioni/f7'), { photoFlaggedBy: [], photoFlagRegistered: false, unreliableBy: [] })));
await check('l\'amministratore non cambia il tipo', assertFails(updateDoc(doc(adminDb, 'segnalazioni/f5'), { type: 'Altro' })));
await ageFlag('r2');
await check('dopo il controllo «persona» da sola non nasconde (D2)', assertFails(flag(r2, 'r2', 'f3', 'persona', photoFlag('r2', true, true))));
await check('dopo il controllo «persona» si registra senza nascondere', assertSucceeds(flag(r2, 'r2', 'f3', 'persona', photoFlag('r2', true, false))));

// Amministratori: creati solo dalla console.
await check('nessuno si fa amministratore', assertFails(setDoc(doc(r2, 'amministratori/r2'), {})));
await check('l\'amministratore non scrive amministratori', assertFails(setDoc(doc(adminDb, 'amministratori/r2'), {})));
await check('ognuno legge il proprio documento', assertSucceeds(getDoc(doc(r2, 'amministratori/r2'))));
await check('l\'amministratore legge il proprio', assertSucceeds(getDoc(doc(adminDb, 'amministratori/admin1'))));
await check('nessuno legge quello degli altri', assertFails(getDoc(doc(r2, 'amministratori/admin1'))));
await check('nessuno elenca gli amministratori', assertFails(getDocs(collection(adminDb, 'amministratori'))));

// Ritiro delle proprie segnalazioni di contenuti (art. 17 GDPR).
await seed('w1', base('ph', { hasPhoto: true, photoFlaggedBy: ['wd2', 'x'], photoHidden: true, unreliableBy: ['wd2'] }));
const wd2 = ctx('wd2', 'anonymous');
await check('ritiro da photoFlaggedBy', assertSucceeds(updateDoc(doc(wd2, 'segnalazioni/w1'), { photoFlaggedBy: arrayRemove('wd2') })));
await check('il ritiro lascia nascosta la foto', expectField('w1', 'photoHidden', true));
await check('ritiro da unreliableBy di un ospite', assertSucceeds(updateDoc(doc(wd2, 'segnalazioni/w1'), { unreliableBy: arrayRemove('wd2') })));
await check('ritiro che toglie photoHidden rifiutato', assertFails(updateDoc(doc(wd2, 'segnalazioni/w1'), { photoHidden: false })));
await ageFlag('r2');
await check('limiti cancellati subito dopo una segnalazione di contenuti rifiutati', (async () => { await assertSucceeds(flag(r2, 'r2', 'f8', 'non_aggiornata', photoFlag('r2', true, false))); await assertFails(deleteDoc(doc(r2, 'limiti/r2'))); })());
await check('limiti cancellati dopo 31 s', (async () => { await ageFlag('r2'); await assertSucceeds(deleteDoc(doc(r2, 'limiti/r2'))); })());

// Foto nuove: il server delle foto le attacca alla segnalazione con il token dell'autore.
const attach = (db, id, extra = {}) => updateDoc(doc(db, 'segnalazioni/' + id), { foto: { file: id + '.jpg', larghezza: 1280, altezza: 853 }, hasPhoto: true, ...extra });
const att = ctx('att', 'password');
const att2 = ctx('att2', 'password');
const attGuest = ctx('attg', 'anonymous');
for (const id of ['n1', 'n2', 'n3', 'n4', 'n5', 'n6', 'n7', 'n8', 'n9', 'n10', 'n11']) await seed(id, base('att'));
await seed('n12', base('att', { photoReview: 'rimossa', hasPhoto: false }));
await seed('n13', base('attg'));
await seed('n14', base('att', { hasPhoto: true, foto: { file: 'n14.jpg', larghezza: 10, altezza: 10 } }));
await check('l\'autore attacca la foto nuova', assertSucceeds(attach(att, 'n1')));
await check('la foto nuova si legge dal documento', (async () => { const data = await raw('n1'); if (data.hasPhoto !== true || data.foto.file !== 'n1.jpg') throw new Error('foto non attaccata'); })());
await check('un\'altra persona non attacca la foto', assertFails(attach(att2, 'n2')));
await check('l\'ospite non attacca la foto', assertFails(attach(attGuest, 'n13')));
await check('non autenticato non attacca la foto', assertFails(attach(anon, 'n3')));
await check('foto già presente: non si sostituisce', assertFails(attach(att, 'n1', { foto: { file: 'n1.jpg', larghezza: 640, altezza: 480 } })));
await check('foto già presente (vecchia con foto/{id}): non si attacca', assertFails(attach(att, 'n14')));
await check('file con un altro nome rifiutato', assertFails(attach(att, 'n4', { foto: { file: 'altro.jpg', larghezza: 1280, altezza: 853 } })));
await check('file di un\'altra segnalazione rifiutato', assertFails(attach(att, 'n4', { foto: { file: 'n5.jpg', larghezza: 1280, altezza: 853 } })));
await check('foto senza hasPhoto rifiutata', assertFails(updateDoc(doc(att, 'segnalazioni/n4'), { foto: { file: 'n4.jpg', larghezza: 1280, altezza: 853 } })));
await check('hasPhoto senza foto rifiutato', assertFails(updateDoc(doc(att, 'segnalazioni/n4'), { hasPhoto: true })));
await check('hasPhoto false con la foto rifiutato', assertFails(attach(att, 'n4', { hasPhoto: false })));
await check('altri campi insieme alla foto rifiutati', assertFails(attach(att, 'n6', { type: 'Altro' })));
await check('campo estraneo dentro foto rifiutato', assertFails(attach(att, 'n7', { foto: { file: 'n7.jpg', larghezza: 1280, altezza: 853, extra: 1 } })));
await check('foto senza altezza rifiutata', assertFails(attach(att, 'n7', { foto: { file: 'n7.jpg', larghezza: 1280 } })));
await check('larghezza zero rifiutata', assertFails(attach(att, 'n8', { foto: { file: 'n8.jpg', larghezza: 0, altezza: 853 } })));
await check('altezza oltre 10000 rifiutata', assertFails(attach(att, 'n8', { foto: { file: 'n8.jpg', larghezza: 1280, altezza: 10001 } })));
await check('larghezza non intera rifiutata', assertFails(attach(att, 'n9', { foto: { file: 'n9.jpg', larghezza: 1280.5, altezza: 853 } })));
await check('altezza testuale rifiutata', assertFails(attach(att, 'n9', { foto: { file: 'n9.jpg', larghezza: 1280, altezza: '853' } })));
await check('foto che non è una mappa rifiutata', assertFails(attach(att, 'n9', { foto: 'n9.jpg' })));
await check('dopo il controllo dell\'amministratore non si attacca una foto nuova', assertFails(attach(att, 'n12')));
await check('foto attaccata insieme a un voto rifiutata', assertFails(attach(att, 'n10', { lastConfirmedAt: serverTimestamp() })));
await check('altri campi nella segnalazione di un altro non si attaccano', assertFails(attach(att2, 'n11', { photoHidden: false })));
// L'amministratore toglie la foto nuova: hasPhoto false e foto resta.
await check('l\'amministratore toglie la foto nuova (hasPhoto false)', assertSucceeds(updateDoc(doc(adminDb, 'segnalazioni/n1'), { hasPhoto: false, photoReview: 'rimossa', photoReviewedAt: serverTimestamp() })));
await check('dopo la rimozione l\'autore non attacca un\'altra foto', assertFails(attach(att, 'n1', { foto: { file: 'n1.jpg', larghezza: 640, altezza: 480 } })));
await check('un utente non toglie la foto nuova altrui', assertFails(updateDoc(doc(att2, 'segnalazioni/n14'), { hasPhoto: false })));
await check('segnalazione nuova senza foto accettata (la foto arriva dopo)', (async () => { await fresh(); await assertSucceeds(add(alice, 'alice', 'nn1')); })());
await check('foto nuova non si crea insieme alla segnalazione', (async () => { await fresh(); await assertFails(add(alice, 'alice', 'nn2', report('alice', { hasPhoto: true, foto: { file: 'nn2.jpg', larghezza: 1280, altezza: 853 } }))); })());
// Foto vecchie in foto/{id}: invariate.
await check('foto vecchia: la segnalazione con foto/{id} resta accettata', (async () => { await fresh(); await assertSucceeds(addWithPhoto(alice, 'alice', 'old1')); })());
await check('foto vecchia: si legge ancora', assertSucceeds(getDoc(doc(anon, 'foto/old1'))));

// Gravità e nota aggiunte dall'autore dopo l'invio: una volta, entro 10 minuti.
const details = (db, id, data) => updateDoc(doc(db, 'segnalazioni/' + id), data);
const dt = ctx('dt', 'password');
const dt2 = ctx('dt2', 'password');
const longAgo = () => Timestamp.fromMillis(Date.now() - 11 * 60 * 1000);
for (const id of ['d1', 'd2', 'd3', 'd4', 'd5', 'd6', 'd7', 'd8', 'd9', 'd10', 'd11', 'd12']) await seed(id, base('dt'));
await seed('d_impact', base('dt', { impact: 'rallenta' }));
await seed('d_nota', base('dt', { nota: 'Prima nota' }));
await seed('d_old', base('dt', { timestamp: longAgo() }));
await check('l\'autore aggiunge la gravità a una segnalazione senza', assertSucceeds(details(dt, 'd1', { impact: 'blocca' })));
await check('la gravità aggiunta si legge', expectField('d1', 'impact', 'blocca'));
await check('l\'autore aggiunge una nota di 200 caratteri', assertSucceeds(details(dt, 'd2', { nota: 'a'.repeat(200) })));
await check('l\'autore aggiunge gravità e nota insieme', assertSucceeds(details(dt, 'd3', { impact: 'rallenta', nota: 'Gradino alto' })));
await check('un altro utente non aggiunge la nota', assertFails(details(dt2, 'd4', { nota: 'Non mia' })));
await check('un altro utente non aggiunge la gravità', assertFails(details(dt2, 'd4', { impact: 'blocca' })));
await check('non autenticato non aggiunge la nota', assertFails(details(anon, 'd4', { nota: 'Ciao' })));
await check('la gravità già presente non si cambia', assertFails(details(dt, 'd_impact', { impact: 'blocca' })));
await check('la gravità «da sapere» non è ammessa', assertFails(details(dt, 'd5', { impact: 'informa' })));
await check('nota vuota rifiutata', assertFails(details(dt, 'd6', { nota: '' })));
await check('nota di 201 caratteri rifiutata', assertFails(details(dt, 'd6', { nota: 'a'.repeat(201) })));
await check('nota numerica rifiutata', assertFails(details(dt, 'd6', { nota: 5 })));
await check('seconda nota rifiutata', assertFails(details(dt, 'd_nota', { nota: 'Seconda nota' })));
await check('dopo 11 minuti la nota è rifiutata', assertFails(details(dt, 'd_old', { nota: 'Troppo tardi' })));
await check('dopo 11 minuti la gravità è rifiutata', assertFails(details(dt, 'd_old', { impact: 'blocca' })));
await check('nota insieme al tipo rifiutata', assertFails(details(dt, 'd7', { nota: 'Ciao', type: 'Altro' })));
await check('nota insieme alla posizione rifiutata', assertFails(details(dt, 'd8', { nota: 'Ciao', lat: 2 })));
await check('nota insieme a un voto rifiutata', assertFails(details(dt, 'd9', { nota: 'Ciao', lastConfirmedAt: serverTimestamp() })));
await check('nota insieme alla foto rifiutata', assertFails(details(dt, 'd10', { nota: 'Ciao', hasPhoto: true })));
await check('la nota non si toglie', assertFails(details(dt, 'd_nota', { nota: deleteField() })));
await check('creazione con la nota rifiutata', (async () => { await fresh(); await assertFails(add(alice, 'alice', 'nn3', report('alice', { nota: 'Ciao' }))); })());
await check('la nota si legge dal documento', (async () => { const data = await raw('d3'); if (data.nota !== 'Gradino alto') throw new Error('nota mancante'); })());

// QA: confini dei 10 minuti e combinazioni gravità + nota.
const nineMin = () => Timestamp.fromMillis(Date.now() - 9 * 60 * 1000);
await seed('q_nine', base('dt', { timestamp: nineMin() }));
await seed('q_both1', base('dt', { impact: 'blocca' }));
await seed('q_both2', base('dt', { nota: 'Prima nota' }));
await seed('q_both3', base('dt', { nota: 'Prima nota' }));
await seed('q_hp', base('dt', { hasPhoto: true }));
await check('dopo 9 minuti la nota è ancora ammessa', assertSucceeds(details(dt, 'q_nine', { nota: 'Ancora in tempo' })));
await check('dopo 9 minuti la gravità è ancora ammessa', (async () => { await seed('q_nine2', base('dt', { timestamp: nineMin() })); await assertSucceeds(details(dt, 'q_nine2', { impact: 'rallenta' })); })());
await check('con la gravità già presente si può aggiungere la nota', assertSucceeds(details(dt, 'q_both1', { nota: 'Solo nota' })));
await check('con la nota già presente si può aggiungere la gravità', assertSucceeds(details(dt, 'q_both2', { impact: 'blocca' })));
await check('gravità nuova più seconda nota nella stessa scrittura: rifiutata', assertFails(details(dt, 'q_both3', { impact: 'blocca', nota: 'Seconda nota' })));
await check('la gravità non è ammessa con valore non valido', assertFails(details(dt, 'd11', { impact: 'altro' })));
await check('la nota non è ammessa come lista', assertFails(details(dt, 'd12', { nota: ['a'] })));
await check('gravità e nota su segnalazione con foto: ammesse', assertSucceeds(details(dt, 'q_hp', { impact: 'blocca', nota: 'Con foto' })));
await check('l\'autore non cambia userId insieme alla nota', assertFails(details(dt, 'd12', { nota: 'Ciao', userId: 'dt2' })));

await check('altre collezioni chiuse', assertFails(setDoc(doc(alice, 'utenti/alice'), { a: 1 })));
await env.cleanup();
console.log(`\n${ok} passati, ${fail} falliti`);
process.exit(fail ? 1 : 0);
