import { initializeTestEnvironment, assertSucceeds, assertFails } from '@firebase/rules-unit-testing';
import { readFileSync } from 'node:fs';
import { doc, setDoc, collection, getDocs, updateDoc, serverTimestamp, Timestamp, arrayUnion, arrayRemove, writeBatch, query, where } from 'firebase/firestore';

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
await check('non autenticato non legge', assertFails(getDocs(collection(anon, 'segnalazioni'))));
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
await check('ospite legge la foto', assertSucceeds(getDocs(collection(guest, 'foto'))));
await check('non autenticato non legge le foto', assertFails(getDocs(collection(anon, 'foto'))));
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
await check('impact aggiunto dopo rifiutato', assertFails(updateDoc(doc(guest, 'segnalazioni/a9'), { impact: 'blocca' })));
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
const { getDoc, deleteDoc } = await import('firebase/firestore');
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
await check('non autenticato non legge le risposte', assertFails(getDocs(collection(anon, 'ingressi'))));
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

await check('altre collezioni chiuse', assertFails(setDoc(doc(alice, 'utenti/alice'), { a: 1 })));
await env.cleanup();
console.log(`\n${ok} passati, ${fail} falliti`);
process.exit(fail ? 1 : 0);
