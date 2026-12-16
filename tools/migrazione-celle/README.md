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
