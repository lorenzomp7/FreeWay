# Creare e impostare il progetto Firebase

FreeWay usa Firebase per due cose: gli account (Authentication) e le
segnalazioni (Cloud Firestore). Il sito resta su GitHub Pages.

L'app non è collegata a nessun progetto Firebase finché in
`lib/firebase_options.dart` non ci sono i dati del vostro. Fino ad allora
funziona lo stesso, senza account: mappa, ricerca, percorsi, navigazione e voce
ci sono; segnalazioni, conferme, ingressi, condivisione del viaggio e "Le tue
segnalazioni" restano spenti, con un avviso. Appena inserite i dati del progetto
si riaccendono da soli. Questi passi creano il progetto da zero.

## 1. Account Google del progetto

Usa un account Google dedicato al progetto (per esempio un nuovo Gmail del
team), non quello personale. Poi aggiungi come Proprietario almeno un'altra
persona del team (Impostazioni progetto → Utenti e autorizzazioni): se una
persona lascia il progetto, il database non si perde.

## 2. Crea il progetto

1. <https://console.firebase.google.com> → **Crea un progetto**.
2. Nome: `FreeWay`.
3. **Google Analytics: disattivato** (non serve, e con Analytics servirebbe il
   banner dei cookie).
4. **Crea progetto**. Il piano è Spark, gratuito: non serve la carta di
   credito.

## 3. Firestore, in Europa

1. Menu a sinistra → **Firestore Database** → **Crea database**.
2. Se chiede l'edizione, scegli **Standard**.
3. **Località: `europe-west8` (Milano)** oppure `eur3` (Europa). È la scelta
   importante per il GDPR e **non si può cambiare dopo**.
4. Modalità **produzione**. Le regole vere arrivano alla sezione 6.

## 4. Metodi di accesso

1. Menu → **Authentication** → **Inizia**.
2. Scheda **Metodo di accesso**, attiva:
   - **Email/password**;
   - **Google** (chiede un'email di supporto: usa quella del progetto).

   **Anonimo** non serve: «Continua come ospite» non crea più nessun
   account (l'ospite guarda soltanto, grazie alla lettura pubblica delle
   segnalazioni nelle regole). Se era attivo, disattivalo: gli account
   anonimi già creati restano finché non li elimini da **Utenti**.
3. Scheda **Impostazioni → Domini autorizzati** → **Aggiungi dominio**:
   `lorenzomp7.github.io`. `localhost` c'è già.
4. Nella stessa scheda, apri **Google → Configurazione SDK web** e copia l'**ID
   client web** in `kGoogleWebClientId` (`lib/firebase_options.dart`).

## 5. Registra l'app web e mandami la configurazione

1. Ingranaggio → **Impostazioni progetto → Generali** → in fondo, **Le tue
   app** → icona **`</>`** (Web).
2. Nome: `FreeWay web`. **Non** attivare Firebase Hosting.
3. Compare un blocco `firebaseConfig = { apiKey: …, authDomain: …,
   projectId: …, storageBucket: …, messagingSenderId: …, appId: … }`.
   Copialo in `lib/firebase_options.dart` (o mandamelo e lo inserisco io). Questi valori
   **non sono segreti**: sono già nel sito pubblicato. A proteggere i dati
   sono le regole di Firestore.

## 6. Regole: pubblicazione automatica

Una volta sola:

1. Ingranaggio → **Impostazioni progetto → Account di servizio** →
   **Genera nuova chiave privata**: si scarica un file JSON.
2. Su GitHub, nel repository: **Settings → Secrets and variables →
   Actions**:
   - scheda **Secrets** → **New repository secret**, nome
     `FIREBASE_SERVICE_ACCOUNT`, valore: tutto il contenuto del file JSON;
   - scheda **Variables** → **New repository variable**, nome
     `FIREBASE_PROJECT_ID`, valore: l'ID del progetto (`projectId` nella
     configurazione della sezione 5).
3. Cancella il file JSON dal computer: dà accesso amministrativo al progetto.

Da quel momento, a ogni push su `main` il workflow "Regole Firestore" prova
le regole nell'emulatore e, se passano, le pubblica. Per pubblicarle subito:
**Actions → Regole Firestore → Run workflow** sul branch `main`.

Se la pubblicazione fallisce per permessi, in
<https://console.cloud.google.com/iam-admin/iam> (stesso progetto) dai
all'account `firebase-adminsdk-…` anche i ruoli **Firebase Rules Admin** e
**Service Usage Consumer**.

**Senza GitHub, a mano:** Firestore Database → scheda **Regole** → incolla il
contenuto di `firestore.rules` → **Pubblica**.

## 7. GDPR, nella console

- Ingranaggio → **Impostazioni progetto → Privacy**: leggi e accetta i
  *Data Processing and Security Terms* e inserisci i contatti del titolare.
  Se la voce non è lì, cerca "Data Processing" nelle impostazioni del
  progetto.
- Titolare e contatto vanno scritti anche nell'informativa dell'app
  (`kPrivacyController` e `kPrivacyContact` in `lib/models/info_page.dart`):
  oggi sono Lorenzo Mainetti e lorenzomainettipm@gmail.com, gli stessi della
  pagina `web/privacy/index.html`.
- **Schermata di consenso OAuth** (passo manuale): Google Cloud Console →
  stesso progetto → **Google Auth Platform → Branding**:
  - **Link all'informativa sulla privacy** = `kPrivacyUrl`
    (`https://lorenzomp7.github.io/FreeWay/privacy/`);
  - **Domini autorizzati** → aggiungi `lorenzomp7.github.io`.
  La pagina è pubblicata da `pages.yml`, che la controlla con
  `tool/controlla_privacy.py` prima e dopo la pubblicazione.

## 8. Amministratore delle segnalazioni di contenuti

Chi controlla le foto e le segnalazioni segnalate dagli utenti (punti 33 e
59: voce «Da controllare» nel menu informazioni) è amministratore se esiste
il documento `amministratori/{uid}`. L'app non può crearlo: si fa a mano.

1. **Authentication → Users**: cerca l'account (deve essere registrato, non
   ospite) e copia il suo **User UID**.
2. **Firestore Database → Dati → Avvia raccolta** (la prima volta) con ID
   raccolta `amministratori`; altrimenti apri la raccolta `amministratori` e
   **Aggiungi documento**.
3. **ID documento**: incolla l'UID. Nessun campo serve: salva il documento
   vuoto (se la console chiede un campo, aggiungi per esempio `nota`
   stringa con il nome della persona).
4. Nell'app esci e rientra con quell'account: nel menu informazioni compare
   «Da controllare».

Per togliere il ruolo cancella il documento. Le regole leggono questa
raccolta con `exists()` (una lettura per i controlli dell'amministratore);
ognuno può leggere solo il proprio documento e nessuno può scriverla
dall'app.

### Registrazioni approvate (punto 95)

Chi si registra (email o Google) non scrive finché un amministratore non lo
approva; nel frattempo usa FreeWay come ospite (mappa, percorsi, lettura delle
segnalazioni).

- Alla prima apertura l'app crea `utenti/{uid}` con `stato: in_attesa`, l'email
  dell'account e `creatoIl`, e mostra «Registrazione ricevuta: un amministratore
  deve approvarla. Intanto puoi usare FreeWay come ospite.». Vale anche per gli
  account esistenti prima del rilascio: nessuna migrazione, compaiono tra le
  richieste al primo avvio. I vecchi account anonimi restano ospiti.
- L'amministratore (documento `amministratori/{uid}`, vedi sopra) conta come
  approvato e non crea richieste. Nel menu informazioni compare «Richieste di
  accesso (N)» dopo «Da controllare», con email, data, **Approva** e **Rifiuta**
  (`stato` diventa `approvato` o `rifiutato`, con `decisoDa` e `decisoIl`). Si
  può anche cambiare `stato` a mano dalla console.
- Le regole (`approved()` in `firestore.rules`) negano a chi non è approvato
  segnalazioni, foto, conferme, voti, ringraziamenti, segnalazioni di contenuti,
  viaggi condivisi, risposte sugli ingressi e limiti. Restano permessi: leggere,
  ritirare i propri voti, cancellare le proprie segnalazioni e «Elimina account
  e dati».
- Un utente rifiutato vede un messaggio diverso con il pulsante «Elimina
  l'account». Il documento `utenti/{uid}` lo può cancellare lui stesso.
- Il server API (`tools/traffic-worker/approval.mjs`) risponde 403 «In attesa di
  approvazione» a chi non è approvato e non chiama HERE né TomTom. Legge
  `utenti/{uid}` e `amministratori/{uid}` con l'API REST usando il token
  dell'utente (nessuna chiave di servizio, nessuna variabile nuova) e tiene
  l'esito 10 minuti: dopo l'approvazione HERE e TomTom possono arrivare con
  quel ritardo. **Prima del rilascio** controlla in console che App Check non
  sia con applicazione forzata su Firestore, altrimenti le letture del server
  danno 403 e tutti ricevono 503.
- Non parte nessuna email: le richieste si vedono solo nell'app.

## 9. Facoltativo

- **App Check** contro bot e script: vedi il README ("Firebase App Check").
- **Avvisi di spesa**: il piano Spark è gratuito e si ferma ai limiti, non
  addebita nulla.
