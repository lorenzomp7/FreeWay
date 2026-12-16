# Migrazione delle segnalazioni alle celle

Da fare a mano, con l'accesso amministratore al progetto Firebase. Solo comandi.

Prima di tutto, una volta: pubblicare gli indici.

```
firebase deploy --only firestore:indexes --project <id>
```

Poi la migrazione (si può ripetere: tocca solo le segnalazioni senza `cella`, `stato` o `aggiornatoIl`).

```
npm ci --prefix tools/migrazione-celle
export GOOGLE_APPLICATION_CREDENTIALS=/percorso/della/chiave-amministratore.json
node tools/migrazione-celle/migra.mjs --project <id>
```

Ordine di pubblicazione:

1. indici (`firebase deploy --only firestore:indexes`, i workflow non lo fanno);
2. migrazione;
3. push su `main` (regole e sito insieme);
4. di nuovo la migrazione, per le segnalazioni create nel frattempo dalle versioni vecchie.

La chiave amministratore non va mai messa nel repository.

## Limiti noti (non corretti)

- Più di 300 segnalazioni attive in una cella: la prima apertura ne legge 300 senza un ordine preciso (`limit(300)` senza `orderBy`), le altre non si vedono.
- Punti, «grazie» e resoconto settimanale si calcolano sulle proprie segnalazioni (ascolto a parte, A1); i voti e le conferme dati alle segnalazioni degli altri contano solo nelle zone caricate. Il resoconto settimanale parte appena arrivano le proprie segnalazioni, prima che le celle della vista siano caricate.
- Il percorso ascolta al massimo 12 celle, dalla partenza: gli ostacoli oltre non arrivano.
- «Da controllare» (amministratore) legge al massimo 300 documenti di moderazione.
- Una segnalazione rimossa resta leggibile da tutti con `userId` e posizione (solo «Elimina account e dati» la riduce a traccia anonima); la pagina privacy (`info_page.dart`) non è stata aggiornata e va rivista.
- Le app vecchie (APK installati, PWA non ricaricata) non possono più creare né votare: le regole chiedono i campi nuovi.
- Il ripiego `delete()` è stato tolto: le segnalazioni non si cancellano mai (`allow delete: if false`).
