# Server API di FreeWay: servizi HERE e traffico TomTom

L'app non può contenere chiavi di servizi a pagamento: tutto ciò che è
nell'app finisce nel codice pubblico del sito. Per questo chiede i dati a
questo piccolo server, che tiene le chiavi come segreti e:

- risponde **solo a chi ha fatto l'accesso con un account** (email o Google);
- tiene i **tetti** che fanno restare HERE nelle soglie gratuite;
- offre i servizi HERE e, se c'è la chiave, il traffico TomTom.

Il codice è in questa cartella: `worker.mjs` (indirizzi e controlli),
`auth.mjs` (accesso), `limits.mjs` (tetti), `here.mjs` (HERE), `server.mjs`
(il server Node che li esegue) e il `Dockerfile`.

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

**Passaggio a Render.** L'app chiede prima alla VM; se non risponde, ripete la
richiesta a Render e ci resta per 5 minuti, poi riprova la VM. Il workflow
**Sentinella API** controlla la VM ogni 5 minuti: se è giù sveglia Render (che
sul piano Free dorme dopo 15 minuti senza visite e impiega circa un minuto a
ripartire), lo tiene sveglio e apre una issue, che si chiude da sola quando la
VM torna. Con la VM in funzione Render dorme e non consuma le ore gratuite.

## Solo con un account

L'app manda il token di Firebase Authentication di chi ha fatto l'accesso; il
server ne controlla firma, progetto (`FIREBASE_PROJECT_ID`) e scadenza. L'ospite
senza account e i vecchi account anonimi ricevono 401 o 403 e nessuna
richiesta parte verso HERE o TomTom. `/health` (stato del server, per la
sentinella) è l'unico indirizzo senza accesso e non contiene dati.

## Servizi

| Indirizzo | Servizio | Uso in FreeWay |
|---|---|---|
| `/here/route` | HERE Routing API v8, a piedi | un percorso in più, con le scale segnalate |
| `/here/incidents` | HERE Traffic API v7, incidenti | cantieri e chiusure lungo il percorso |
| `/here/transit` | HERE Public Transit API v8, `accessibility=wheelchair` | mezzi accessibili quando Transitous non risponde o non trova nulla |
| `/here/search` | HERE Geocoding & Search API v7 | ricerca quando Photon non trova nulla |
| `/?points=` | TomTom Flow Segment Data | «Meno traffico» (solo con `TOMTOM_KEY`) |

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

Sulla VM i contatori stanno nel volume `freeway-data` e restano fra un deploy
e l'altro. Su Render Free il disco non resta: i contatori ripartono a ogni
riavvio del servizio, per questo i tetti di Render sono bassi e lasciano
margine. Arrivati a un tetto il server smette di chiamare HERE fino al giorno o
al mese dopo (UTC) e l'app usa i servizi di sempre. Le risposte già in memoria
(2 minuti per cantieri e mezzi, 10 per i percorsi, un giorno per la ricerca)
non contano. Come seconda rete, nella dashboard di HERE imposta un avviso di
consumo per ogni servizio (per esempio a 4.000).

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

Su Render le stesse `HERE_API_KEY` e, se c'è, `TOMTOM_KEY` non si scrivono a mano: le copia il workflow
**Chiavi su Render** (`.github/workflows/chiavi-render.yml`) dai secret di GitHub nell'Environment del servizio
(«FreeWay», `srv-dc7jque1egvs73d17mi0`: prima di scrivere controlla che il servizio abbia quel nome) e, solo se
qualcosa è cambiato, avvia un deploy. Serve una volta il secret `RENDER_API_KEY` (Render → Account Settings → API
Keys). Parte a mano dopo aver cambiato una chiave su GitHub e da solo quando cambia il file su `main`; chiave API e
valori non passano mai negli argomenti dei comandi né nei log.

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
