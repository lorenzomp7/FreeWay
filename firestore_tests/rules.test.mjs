import { initializeTestEnvironment, assertSucceeds, assertFails } from '@firebase/rules-unit-testing';
import { readFileSync } from 'node:fs';
import { doc, setDoc, getDoc, deleteDoc, collection, getDocs, updateDoc, serverTimestamp, Timestamp, arrayUnion, arrayRemove, writeBatch, query, where } from 'firebase/firestore';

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

// Punto 95: gli utenti di prova sono già approvati (a regole spente).
const approve = (uid) => env.withSecurityRulesDisabled(c => setDoc(doc(c.firestore(), 'utenti/' + uid), { stato: 'approvato', email: uid + '@example.test' }));
await Promise.all(['alice', 'dan', 'frank', 'g3', 'g4', 'g5', 'guest1', 'guest2', 'ph', 'r1', 'r2', 'r3', 'remo', 'remo2', 'remo3', 'wd', 'wd2'].map(approve));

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

await check('altre collezioni chiuse', assertFails(setDoc(doc(alice, 'varie/x'), { a: 1 })));

// --- Punto 95: registrazioni approvate dall'amministratore ---
const ctxMail = (uid, email, provider = 'password') => env.authenticatedContext(uid, { email, firebase: { sign_in_provider: provider } }).firestore();
const p1 = ctxMail('p1', 'p1@example.test');
const rj = ctxMail('rj', 'rj@example.test');
const nodoc = ctxMail('nodoc', 'nodoc@example.test');
const request = (email) => ({ stato: 'in_attesa', email, creatoIl: serverTimestamp() });
const decide = (db, uid, stato, extra = {}) => updateDoc(doc(db, 'utenti/' + uid), { stato, decisoDa: 'admin1', decisoIl: serverTimestamp(), ...extra });
const ageAll = async (uid) => { for (const f of ['lastReportAt', 'lastRemovalAt', 'lastEntranceAt', 'lastFlagAt']) await age(uid, f, 120); };
const trip95 = (uid) => ({ ownerId: uid, lat: 45, lng: 10, destLat: 45.1, destLng: 10.1, destName: 'Meta', arrived: false, updatedAt: serverTimestamp(), expiresAt: Timestamp.fromMillis(Date.now() + 3600 * 1000) });
await seed('p95', base('alice', { hasPhoto: false }));
await seed('p95rj', base('rj', { notThereBy: ['rj'], lastNotThereAt: Timestamp.now() }));
await seed('p95own', base('rj'));
await env.withSecurityRulesDisabled(c => setDoc(doc(c.firestore(), 'utenti/rj'), { stato: 'rifiutato', email: 'rj@example.test' }));
await admin();

await check('95: crea la propria richiesta in attesa', assertSucceeds(setDoc(doc(p1, 'utenti/p1'), request('p1@example.test'))));
await check('95: creazione già approvata rifiutata', assertFails(setDoc(doc(ctxMail('q1', 'q1@example.test'), 'utenti/q1'), { ...request('q1@example.test'), stato: 'approvato' })));
await check('95: campo in più rifiutato', assertFails(setDoc(doc(ctxMail('q2', 'q2@example.test'), 'utenti/q2'), { ...request('q2@example.test'), extra: 1 })));
await check('95: email di un altro rifiutata', assertFails(setDoc(doc(ctxMail('q3', 'q3@example.test'), 'utenti/q3'), request('altro@example.test'))));
await check('95: ora del client rifiutata', assertFails(setDoc(doc(ctxMail('q4', 'q4@example.test'), 'utenti/q4'), { ...request('q4@example.test'), creatoIl: Timestamp.fromMillis(0) })));
await check('95: documento di un altro rifiutato', assertFails(setDoc(doc(ctxMail('q5', 'q5@example.test'), 'utenti/altro'), request('q5@example.test'))));
await check('95: account anonimo rifiutato', assertFails(setDoc(doc(ctxMail('q6', 'q6@example.test', 'anonymous'), 'utenti/q6'), request('q6@example.test'))));
await check('95: non cambia il proprio stato', assertFails(updateDoc(doc(p1, 'utenti/p1'), { stato: 'approvato' })));
await check('95: non cambia la propria email', assertFails(updateDoc(doc(p1, 'utenti/p1'), { email: 'x@example.test' })));
await check('95: legge il proprio documento', assertSucceeds(getDoc(doc(p1, 'utenti/p1'))));
await check('95: non legge quello degli altri', assertFails(getDoc(doc(p1, 'utenti/alice'))));
await check('95: non elenca', assertFails(getDocs(collection(p1, 'utenti'))));
await check('95: l\'amministratore elenca le richieste in attesa', assertSucceeds(getDocs(query(collection(adminDb, 'utenti'), where('stato', '==', 'in_attesa')))));
await check('95: gli altri non elencano le richieste', assertFails(getDocs(query(collection(r2, 'utenti'), where('stato', '==', 'in_attesa')))));

// In attesa: legge ma non scrive.
await check('95: in attesa non segnala', assertFails(add(p1, 'p1', 'p1r')));
await check('95: in attesa non conferma', assertFails(confirm(p1, 'p1', 'p95')));
await check('95: in attesa non risponde a «si passa?»', assertFails(pass(p1, 'p1', 'passYesBy', 'p95')));
await check('95: in attesa non ringrazia', assertFails(thank(p1, 'p1', 'p95')));
await check('95: in attesa non carica foto', assertFails((() => { const b = writeBatch(p1); b.set(doc(p1, 'segnalazioni/p1f'), report('p1', { hasPhoto: true })); b.set(doc(p1, 'foto/p1f'), { data: 'AAAA', userId: 'p1', timestamp: serverTimestamp() }); b.set(doc(p1, 'limiti/p1'), { lastReportAt: serverTimestamp() }, { merge: true }); return b.commit(); })()));
await check('95: in attesa non segnala contenuti', assertFails(flag(p1, 'p1', 'p95', 'falsa', { unreliableBy: arrayUnion('p1') })));
await check('95: in attesa non crea un viaggio', assertFails(setDoc(doc(p1, 'viaggi/' + 'v'.repeat(24)), trip95('p1'))));
await check('95: in attesa non risponde sull\'ingresso', assertFails((() => { const b = writeBatch(p1); b.set(doc(p1, 'ingressi/p1i'), { lat: 45, lng: 10, answer: 'accessibile', timestamp: serverTimestamp(), userId: 'p1' }); b.set(doc(p1, 'limiti/p1'), { lastEntranceAt: serverTimestamp() }, { merge: true }); return b.commit(); })()));
await check('95: in attesa non scrive i propri limiti', assertFails(setDoc(doc(p1, 'limiti/p1'), { lastReportAt: serverTimestamp() })));
await check('95: senza documento non segnala', assertFails(add(nodoc, 'nodoc', 'nd1')));

// Rifiutato: non scrive, ma ritira, cancella e si elimina.
await check('95: rifiutato non segnala', assertFails(add(rj, 'rj', 'rj1')));
await check('95: rifiutato ritira un proprio voto', assertSucceeds(updateDoc(doc(rj, 'segnalazioni/p95rj'), { notThereBy: arrayRemove('rj') })));
await check('95: rifiutato cancella la propria segnalazione', assertSucceeds(deleteDoc(doc(rj, 'segnalazioni/p95own'))));
await check('95: rifiutato non aggiunge un voto', assertFails(notThere(rj, 'rj', 'p95')));
await check('95: rifiutato cancella il proprio documento', assertSucceeds(deleteDoc(doc(rj, 'utenti/rj'))));

// Decisione dell'amministratore.
await check('95: decisoDa di un altro rifiutato', assertFails(decide(adminDb, 'p1', 'approvato', { decisoDa: 'altro' })));
await check('95: ora del client rifiutata', assertFails(decide(adminDb, 'p1', 'approvato', { decisoIl: Timestamp.fromMillis(0) })));
await check('95: stato in_attesa rifiutato', assertFails(decide(adminDb, 'p1', 'in_attesa')));
await check('95: stato inventato rifiutato', assertFails(decide(adminDb, 'p1', 'forse')));
await check('95: email cambiata rifiutata', assertFails(decide(adminDb, 'p1', 'approvato', { email: 'x@example.test' })));
await check('95: un utente non approva', assertFails(decide(r2, 'p1', 'approvato', { decisoDa: 'r2' })));
await check('95: l\'amministratore approva', assertSucceeds(decide(adminDb, 'p1', 'approvato')));
await ageAll('p1');
await check('95: dopo l\'approvazione segnala', assertSucceeds(add(p1, 'p1', 'p1ok')));
await check('95: l\'amministratore senza documento utenti segnala', assertSucceeds((async () => { await ageAll('admin1'); await add(adminDb, 'admin1', 'adm1'); })()));
await check('95: senza account si leggono ancora segnalazioni e ingressi', assertSucceeds(Promise.all([getDocs(collection(anon, 'segnalazioni')), getDocs(collection(anon, 'ingressi'))])));

// --- QA punto 95: prove di controllo (le stesse scritture riescono a chi è approvato) ---
// Le prove "in attesa non ..." sopra passerebbero anche se la scrittura fosse
// sbagliata per altri motivi: qui si vede che, dopo l'approvazione, riescono.
await ageAll('p1');
await check('95-QA: approvato conferma', assertSucceeds(confirm(p1, 'p1', 'p95')));
await check('95-QA: approvato risponde a «si passa?»', assertSucceeds(pass(p1, 'p1', 'passYesBy', 'p95')));
await check('95-QA: approvato ringrazia', assertSucceeds(thank(p1, 'p1', 'p95')));
await check('95-QA: approvato segnala un contenuto', assertSucceeds(flag(p1, 'p1', 'p95', 'falsa', { unreliableBy: arrayUnion('p1') })));
await check('95-QA: approvato crea un viaggio (stessa forma di quello rifiutato)', assertSucceeds(setDoc(doc(p1, 'viaggi/' + 'v'.repeat(24)), trip95('p1'))));
await check('95-QA: approvato risponde sull\'ingresso', assertSucceeds(addEntrance(p1, 'p1', 'p1i')));
await check('95-QA: approvato carica una foto', assertSucceeds((() => { const b = writeBatch(p1); b.set(doc(p1, 'segnalazioni/p1f'), report('p1', { hasPhoto: true })); b.set(doc(p1, 'foto/p1f'), { data: 'AAAA', userId: 'p1', timestamp: serverTimestamp() }); b.set(doc(p1, 'limiti/p1'), { lastReportAt: serverTimestamp() }, { merge: true }); return b.commit(); })()));

// Ritiro di un voto alla volta (QA, punto 95): chi non è approvato e ha il
// proprio uid anche in photoFlaggedBy/unreliableBy ritira comunque le altre
// conferme, così «Elimina account e dati» non fallisce.
await env.withSecurityRulesDisabled(c => setDoc(doc(c.firestore(), 'utenti/kb'), { stato: 'in_attesa', email: 'kb@example.test' }));
await seed('qa-kb', base('alice', { hasPhoto: true, confirmedBy: ['kb'], photoFlaggedBy: ['kb'], photoFlagRegistered: true, unreliableBy: ['kb'], notThereBy: ['kb'] }));
await check('95-QA: in attesa ritira la conferma anche se ha segnalato la foto', assertSucceeds(updateDoc(doc(ctxMail('kb', 'kb@example.test'), 'segnalazioni/qa-kb'), { confirmedBy: arrayRemove('kb') })));
await check('95-QA: in attesa ritira un voto con l\'uid anche in unreliableBy', assertSucceeds(updateDoc(doc(ctxMail('kb', 'kb@example.test'), 'segnalazioni/qa-kb'), { notThereBy: arrayRemove('kb') })));
await check('95-QA: in attesa ritira la segnalazione della foto', assertSucceeds(updateDoc(doc(ctxMail('kb', 'kb@example.test'), 'segnalazioni/qa-kb'), { photoFlaggedBy: arrayRemove('kb'), photoFlagRegistered: false })));
await check('95-QA: in attesa non aggiunge il proprio uid a photoFlaggedBy', assertFails(updateDoc(doc(ctxMail('kb', 'kb@example.test'), 'segnalazioni/qa-kb'), { photoFlaggedBy: arrayUnion('kb'), photoFlagRegistered: true })));
await env.withSecurityRulesDisabled(c => setDoc(doc(c.firestore(), 'viaggi/' + 'k'.repeat(24)), { ...trip95('kb'), updatedAt: Timestamp.fromMillis(Date.now() - 10000) }));
await check('95-QA: in attesa non aggiorna un viaggio', assertFails(updateDoc(doc(ctxMail('kb', 'kb@example.test'), 'viaggi/' + 'k'.repeat(24)), { lat: 45.003, updatedAt: serverTimestamp() })));

// Revoca: chi era approvato e poi viene rifiutato smette di scrivere, ma "Interrompi" resta.
await env.withSecurityRulesDisabled(c => updateDoc(doc(c.firestore(), 'viaggi/' + 'v'.repeat(24)), { updatedAt: Timestamp.fromMillis(Date.now() - 10000) }));
await check('95-QA: approvato aggiorna il proprio viaggio', assertSucceeds(updateDoc(doc(p1, 'viaggi/' + 'v'.repeat(24)), { lat: 45.001, updatedAt: serverTimestamp() })));
await env.withSecurityRulesDisabled(c => updateDoc(doc(c.firestore(), 'viaggi/' + 'v'.repeat(24)), { updatedAt: Timestamp.fromMillis(Date.now() - 10000) }));
await check('95-QA: l\'amministratore rifiuta chi era approvato', assertSucceeds(decide(adminDb, 'p1', 'rifiutato')));
await check('95-QA: poi non aggiorna più il viaggio', assertFails(updateDoc(doc(p1, 'viaggi/' + 'v'.repeat(24)), { lat: 45.002, updatedAt: serverTimestamp() })));
await check('95-QA: poi non conferma altri ostacoli', assertFails(confirm(p1, 'p1', 'p95rj')));
await check('95-QA: poi non rimuove segnalazioni altrui', assertFails(remove(p1, 'p1', 'p95')));
await check('95-QA: poi interrompe il viaggio', assertSucceeds(deleteDoc(doc(p1, 'viaggi/' + 'v'.repeat(24)))));
await check('95-QA: poi cancella la propria risposta sull\'ingresso', assertSucceeds(deleteDoc(doc(p1, 'ingressi/p1i'))));
await check('95-QA: poi ritira l\'ultimo voto dopo aver ritirato la segnalazione di contenuto', (async () => { await assertSucceeds(updateDoc(doc(p1, 'segnalazioni/p95'), { unreliableBy: arrayRemove('p1') })); await assertSucceeds(updateDoc(doc(p1, 'segnalazioni/p95'), { thankedBy: arrayRemove('p1') })); })());
await check('95-QA: il ritiro non può nascondere un voto nuovo (aggiunge il proprio uid a photoFlaggedBy)', assertFails(updateDoc(doc(p1, 'segnalazioni/p95'), { photoFlaggedBy: arrayUnion('p1'), photoFlagRegistered: true })));
await check('95-QA: poi cancella il proprio documento utenti', assertSucceeds(deleteDoc(doc(p1, 'utenti/p1'))));
await check('95-QA: l\'amministratore non può rifiutare un documento che non esiste', assertFails(decide(adminDb, 'p1', 'approvato')));
await check('95-QA: l\'amministratore legge un singolo documento utenti', assertSucceeds(getDoc(doc(adminDb, 'utenti/alice'))));
await check('95-QA: l\'amministratore non crea documenti per altri', assertFails(setDoc(doc(adminDb, 'utenti/zz'), { stato: 'approvato', email: 'zz@example.test', creatoIl: serverTimestamp() })));
await check('95-QA: nessuno cancella il documento di un altro', assertFails(deleteDoc(doc(r2, 'utenti/alice'))));

await env.cleanup();
console.log(`\n${ok} passati, ${fail} falliti`);
process.exit(fail ? 1 : 0);
