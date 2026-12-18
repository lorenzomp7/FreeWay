# Server API di FreeWay: servizi HERE, traffico TomTom e percorsi openrouteservice

L'app non può contenere chiavi di servizi a pagamento: tutto ciò che è
nell'app finisce nel codice pubblico del sito. Per questo chiede i dati a
questo piccolo server, che tiene le chiavi come segreti e:

- risponde **solo a chi ha fatto l'accesso con un account** (email o Google);
- tiene i **tetti** che fanno restare HERE nelle soglie gratuite;
- offre i servizi HERE e, se c'è la chiave, il traffico TomTom e i percorsi openrouteservice
  (`/ors`: la chiave resta sul server, non nel sito né nell'APK).

Il codice è in questa cartella: `worker.mjs` (indirizzi e controlli),
`auth.mjs` (accesso), `limits.mjs` (tetti), `here.mjs` (HERE), `standby.mjs`
(staffetta fra VM e Render), `server.mjs` (il server Node che li esegue) e il
`Dockerfile`.

## Dove gira: VM Oracle, con Render di riserva

Tutto separato dagli altri progetti: indirizzo, container, volume, servizio
Render, deploy e sentinella sono solo di FreeWay.

| | Indirizzo | Come si aggiorna |
|---|---|---|
| **VM Oracle** (principale) | `https://freeway.<IP con i trattini>.sslip.io` (l'IP sta solo nel secret `VM_HOST`) | workflow **Deploy backend** a ogni push su `main` che tocca il server (container `freeway-api`, cartella `/opt/apps/freeway`, file Caddy `/opt/caddy/sites/freeway.caddy`; configurazione in `deploy/`) |
| **Render** (riserva, piano Free) | `https://freeway-api-dld9.onrender.com` (servizio «FreeWay», `srv-dc7jque1egvs73d17mi0`; prima si chiamava `freeway-api`) | da solo a ogni push su `main` (deploy automatico del servizio, creato con l'API di Render: `render.yaml` è il riferimento della configurazione, non si applica da solo) |

Sulla VM l'unica cosa in comune con gli altri progetti è il Caddy che fa da
HTTPS sulle porte 80 e 443 (un solo indirizzo IP non può avere due programmi
su quelle porte). Il deploy di FreeWay non lo riavvia e non tocca i file degli
altri: aggiunge il suo file e lo fa entrare solo se la configurazione resta
valida, altrimenti rimette quella di prima.

**Passaggio a Render.** L'app (`lib/services/api_endpoints.dart`, un solo
stato per traffico e HERE) chiede prima alla VM e la lascia solo al secondo
errore di fila (rete, tempo scaduto, 500, 502, 504), come BoatRadar: al primo
la richiesta usa i servizi gratuiti di sempre e per 3 secondi le richieste non
provano nessun server; poi parte da sola, in sottofondo, una prova
`GET /health` della VM (la VM è su solo se risponde 200 con `"ok": true`). Se
la prova va bene si riparte da capo; se fallisce (o se fallisce prima una
richiesta vera) è il secondo errore: per 60 secondi la VM non si riprova a ogni
richiesta, le richieste vanno a Render e Render comincia subito a svegliarsi,
così chi torna all'app anche dopo minuti lo trova sveglio; se però Render
risponde 503 (per la sua staffetta la VM è su: per esempio il telefono era
offline durante la prova) la pausa finisce e la richiesta dopo riprova la VM.
Prova e risvegli usano un client HTTP proprio, non quello delle schermate. Gli
errori di richieste partite prima del primo errore non contano. Un Render già sveglio (ha risposto bene da meno
di 10 minuti) si usa anche al primo errore: non c'è niente da svegliare e la
staffetta, qui sotto, decide se usare HERE. Render resta il preferito per 5
minuti solo se ha risposto davvero (codice sotto 500); se risponde 503 (per
esempio «Riserva in attesa» perché la VM è tornata) la preferenza finisce e la
stessa richiesta va alla VM. Render Free dorme dopo 15 minuti senza visite e
impiega circa un minuto a ripartire: se non ha risposto bene negli ultimi 10
minuti l'app manda un solo `GET /health` di risveglio alla volta (fino a 60 s)
e lo aspetta al massimo 1,5 s; se Render non è ancora sveglio la richiesta usa
subito i servizi gratuiti, e quelle dopo il risveglio vanno a Render. Con la
VM che risponde l'app non contatta mai Render.

Il server distingue i due tipi di errore: 500, 502 e 504 vogliono dire «server
giù» (proxy o container fermi); quando è HERE a non rispondere il server dà
503 «HERE non disponibile», un rifiuto vero che non fa passare a Render (che
chiederebbe allo stesso HERE).

Il workflow **Sentinella API** controlla la VM ogni 3 minuti (su solo se
`/health` risponde con `"ok": true`, come per la staffetta): se è giù sveglia
Render, lo tiene sveglio e apre una issue, che si chiude da sola quando la VM
torna; il riepilogo mostra i campi di `/health` dei due server (con lo stato
della staffetta). È una catena di esecuzioni da 5 h 40 min, ognuna messa in
coda dalla precedente appena parte; la **Guardia sentinella**
(`guardia-sentinella.yml`) la riavvia se un'esecuzione muore prima di farlo.
Con la VM in funzione Render dorme e non consuma le ore gratuite.

### Staffetta HERE, TomTom e openrouteservice

Su Render il disco è temporaneo (i contatori dei tetti ripartono a ogni sonno)
e l'indirizzo è pubblico: chiunque lo conosca potrebbe svegliarlo e spendere
la quota di HERE anche con la VM accesa. Per questo Render è una riserva vera,
come la staffetta di aisstream di BoatRadar (`standby.mjs`):

- con la variabile `VM_HEALTH_URL` (la `/health` della VM; solo su Render)
  `server.mjs` controlla la VM all'avvio e poi ogni 30 s
  (`STANDBY_CHECK_MS`, tempo massimo `STANDBY_TIMEOUT_MS`, 10 s). La VM è su
  solo se risponde 200 con `"ok": true`;
- finché la VM risponde, le richieste HERE, TomTom e `/ors` ricevono 503 «Riserva in
  attesa: il server principale risponde», prima della verifica del token: non
  si contano, non chiamano niente, e l'app passa ai servizi gratuiti;
- quando la VM non risponde da 1 minuto (`STANDBY_DOWN_MS`) Render risponde
  come la VM, con i suoi tetti; quando la VM risponde di nuovo da 2 minuti
  (`STANDBY_UP_MS`) torna in attesa. Ogni passaggio finisce nel log di Render;
- `/health` mostra `staffetta`: `null` senza `VM_HEALTH_URL` (sulla VM),
  altrimenti `active`, numero di controlli, orari dell'ultimo controllo e
  dell'ultimo ok, passaggi. Mai l'indirizzo della VM;
- il controllo è una richiesta in uscita: non tiene sveglio Render.

Con la VM appena caduta Render risponde 503 per circa un minuto dopo il suo
risveglio (fino a un minuto e mezzo se era già sveglio: il controllo è ogni
30 s): in quel tempo l'app usa i servizi gratuiti. Senza `VM_HEALTH_URL` Render usa HERE anche con
la VM accesa, come prima.

## Solo con un account

L'app manda il token di Firebase Authentication di chi ha fatto l'accesso; il
server ne controlla firma, progetto (`FIREBASE_PROJECT_ID`) e scadenza. L'ospite
senza account e i vecchi account anonimi ricevono 401 o 403 e nessuna
richiesta parte verso HERE, TomTom o openrouteservice. `/health` (stato del server, per la
sentinella e per il risveglio di Render dall'app) è l'unico indirizzo senza
accesso, non contiene dati e si legge da qualunque sito (CORS `*`, senza
credenziali): senza, nel browser il risveglio fallirebbe sempre.

## Servizi

| Indirizzo | Servizio | Uso in FreeWay |
|---|---|---|
| `/here/route` | HERE Routing API v8, a piedi | un percorso in più, con le scale segnalate |
| `/here/incidents` | HERE Traffic API v7, incidenti | cantieri e chiusure lungo il percorso |
| `/here/transit` | HERE Public Transit API v8, `accessibility=wheelchair` | mezzi accessibili quando Transitous non risponde o non trova nulla |
| `/here/search` | HERE Geocoding & Search API v7 | ricerca quando Photon non trova nulla |
| `/?points=` | TomTom Flow Segment Data | «Meno traffico» (solo con `TOMTOM_KEY`) |
| `POST /ors/{profilo}` | openrouteservice Directions, solo `wheelchair` e `foot-walking` (solo con `ORS_API_KEY`) | percorso in sedia a rotelle o a piedi con la chiave sul server: il corpo JSON dell'app passa così com'è e la risposta torna invariata; gli errori di chiave, quota e rete diventano 503 e l'app passa a Valhalla |

## Tetti per restare gratis

HERE non permette di impostare un tetto che blocchi le richieste: si possono
solo ricevere avvisi. Il tetto quindi è nel server. Ogni server conta per
conto suo, quindi le soglie gratuite sono divise tra VM e Render:

| Tetto | VM | Render | Soglia gratuita HERE |
|---|---|---|---|
| per persona, per servizio, al giorno | 30 | 30 | — |
| percorsi a piedi, al mese | 4.000 | 250 | 5.000 |
| cantieri e chiusure, al mese | 3.900 | 250 | 5.000, condivise con DriveNow |
| mezzi pubblici, al mese | 1.800 | 100 | da verificare sul listino |
| ricerca, al mese | 22.500 | 1.250 | 30.000 |
| percorsi openrouteservice (`/ors`), per persona al giorno | 100 | 100 | — |
| percorsi openrouteservice, al mese | 55.000 | 2.500 | circa 60.000 (2.000 al giorno, blocco rigido) |

Sulla VM i contatori stanno nel volume `freeway-data` e restano fra un deploy
e l'altro. Su Render Free il disco non resta: i contatori ripartono a ogni
sonno o riavvio del servizio, per questo i tetti di Render sono bassi e
lasciano margine; con la staffetta, poi, Render conta e chiama HERE solo
mentre la VM è giù. Arrivati a un tetto il server smette di chiamare HERE fino al giorno o
al mese dopo (UTC) e l'app usa i servizi di sempre. Le risposte già in memoria
(2 minuti per cantieri e mezzi, 10 per i percorsi, un giorno per la ricerca)
non contano. Come seconda rete, nella dashboard di HERE imposta un avviso di
consumo per ogni servizio (per esempio a 4.000).

Per openrouteservice il tetto per persona è `LIMITE_UTENTE_GIORNO_ORS` e quello del mese
`LIMITE_MESE_ORS`. Il piano gratuito di ORS ha un blocco rigido (2.000 percorsi al giorno): oltre, ORS risponde 429,
il server dà 503 e l'app usa Valhalla, sempre a 0 €.

I valori si cambiano con le variabili `LIMITE_*` in `deploy/compose.yml` (VM)
e `render.yaml` (Render).

## Configurazione (una volta sola)

In **Settings → Secrets and variables → Actions** del repository:

| Tipo | Nome | Valore |
|---|---|---|
| Secret | `VM_HOST` | IP pubblico della VM, es. `130.61.10.20` (secret e non variabile: GitHub lo nasconde nei log; mai scritto nella repo). Lo usano deploy, sentinella e i build di sito e APK |
| Secret | `VM_SSH_KEY` | chiave privata SSH di deploy di FreeWay, autorizzata sulla VM solo per FreeWay: `Get-Content "$HOME\.ssh\freeway_deploy.pub" \| ssh -i "$HOME\.ssh\oracle-vm.key" ubuntu@<IP della VM> "sudo deploy-gate-add-key freeway"` (cancello delle chiavi, repo GateVM). Se manca, il passo «Chiave SSH» stampa il comando |
| Secret | `HERE_API_KEY` | la chiave HERE di FreeWay |
| Secret | `TOMTOM_KEY` | facoltativa: la chiave TomTom (account gratuito su <https://developer.tomtom.com>) |
| Secret | `ORS_API_KEY` | facoltativa: la chiave openrouteservice. Solo il server la usa (sito e APK non l'hanno più): senza, `/ors` risponde 503 e l'app usa Valhalla e OSRM |

Su Render le stesse `HERE_API_KEY` e, se ci sono, `TOMTOM_KEY` e `ORS_API_KEY` non si scrivono a mano: le copia il workflow
**Chiavi su Render** (`.github/workflows/chiavi-render.yml`) dai secret di GitHub nell'Environment del servizio
(«FreeWay», `srv-dc7jque1egvs73d17mi0`: prima di scrivere controlla che il servizio abbia quel nome) e, solo se
qualcosa è cambiato, avvia un deploy. Serve una volta il secret `RENDER_API_KEY` (Render → Account Settings → API
Keys). Parte a mano dopo aver cambiato una chiave su GitHub e da solo quando cambia il file su `main`; chiave API e
valori non passano mai negli argomenti dei comandi né nei log.

La variabile `VM_HEALTH_URL` della staffetta la scrive il workflow **Staffetta HERE su Render**
(`.github/workflows/staffetta-render.yml`) dai secret `VM_HOST` e `RENDER_API_KEY`: stesso controllo del nome del
servizio, indirizzo mascherato nei log e mai negli argomenti, deploy solo se il valore è cambiato. Parte a mano (una
volta, e dopo ogni cambio di IP della VM) e da solo quando cambia il file su `main`.

La **Sentinella API** e la **Guardia sentinella** non chiedono altro: usano `VM_HOST` e, se c'è, la variabile
`API_RENDER_URL` (indirizzo di Render; vuota = quello di sopra). Costo di tutto (Actions, Render Free, sslip.io): 0 €.

## Prova dal vivo

**Actions → Server API → Run workflow** prova anche i quattro servizi HERE con
richieste vere a Brescia (4 richieste) e scrive l'esito nel riepilogo.

## Test

Girano da soli in GitHub Actions. In locale:

```bash
node --test tools/traffic-worker/*.test.mjs
```

## In locale

```bash
cd tools/traffic-worker
HERE_API_KEY=... FIREBASE_PROJECT_ID=freewayonlineapp ALLOWED_ORIGINS=http://localhost:8080 node server.mjs
```
