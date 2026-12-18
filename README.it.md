# FreeWay

<p align="center">
  <img src="assets/banner.png" alt="FreeWay" width="360">
</p>

[English version](README.md)

FreeWay è un'app Flutter (sito web e app Android) per spostarsi da un posto
all'altro: è per tutti e in particolare per le persone con disabilità. Calcola
percorsi accessibili in sedia a rotelle, a piedi, in auto e con i mezzi
pubblici, e raccoglie le segnalazioni di barriere architettoniche fatte dalla
comunità. È un progetto di Enactus UniBs 2024 / 2025.

## Prova nel browser

[Apri FreeWay su GitHub Pages](https://lorenzomp7.github.io/FreeWay/)

Quando si condivide il link compare l'anteprima `assets/social-preview-2.png`
(1280×640, copiata in `web/social-preview-2.png` e indicata in `og:image`). La
stessa immagine va caricata a mano come «Social preview» della repo, in
Settings → General: GitHub non permette di impostarla da API.

Il workflow `.github/workflows/pages.yml` pubblica l'app su GitHub Pages a ogni
push sul branch `main`. La pagina verifica la versione pubblicata prima
di avviare l’app. Ricontrolla quando si torna sulla scheda e ogni minuto
mentre la scheda è visibile. Se è disponibile una versione più recente,
la pagina si ricarica. I file di avvio sono identificati dal commit.

## App Android

L'app Android ha identificativo `it.lorenzomp7.freeway` e usa lo stesso codice
Flutter del sito. Il workflow `.github/workflows/build-apk.yml` la compila a
ogni modifica; sui push su `main` pubblica l'APK `FreeWay.apk` nella release
«Ultima build», da scaricare dalla pagina Releases della repo. Su `main_claude`
e nelle pull request compila soltanto. Usa la stessa chiave facoltativa del
sito (`CARTO_KEY`) e lo stesso server API (la chiave OpenRouteService sta solo
sul server, non nell'APK).

## Funzionalità

- Accesso con email e password o con Google (Firebase Auth), oppure come
  ospite senza account, che guarda mappa, percorsi e segnalazioni ma non
  scrive. Solo con un account: traffico e servizi HERE (percorso a piedi in
  più, cantieri e chiusure, riserva per mezzi e ricerca), tramite il server
  API di `tools/traffic-worker/` (VM Oracle, con Render di riserva).
- Mappa con i dati di OpenStreetMap e posizione dell'utente (GPS, con stima
  tramite IP se il GPS non è disponibile), con tema chiaro e scuro. Con la
  chiave di CARTO (`CARTO_KEY`) le immagini sono Voyager (in entrambi i temi)
  a doppia risoluzione, nitide sui telefoni; senza, sono le tile di
  OpenStreetMap. Lo zoom arriva al livello 19.
- Ricerca con gli stessi passaggi di Google Maps:
  1. toccando la casella compaiono le ricerche recenti, salvate sul
     dispositivo (si possono togliere una a una);
  2. mentre digiti arrivano i suggerimenti Photon, con icona del tipo di
     luogo e distanza da te; prima i luoghi vicini alla zona inquadrata e
     quelli già cercati. Invio sceglie il primo risultato; se non c'è nulla
     l'app lo dice;
  3. scelto un luogo, la mappa ci va, lo evidenzia e mostra la sua scheda
     con distanza, ostacoli segnalati vicino e i pulsanti "Indicazioni",
     "Avvia" (percorso dalla tua posizione e navigazione subito) e
     "Condividi" (copia un link OpenStreetMap);
  4. in "Indicazioni" la partenza è la tua posizione, il percorso si calcola
     da solo e si sceglie il mezzo: "Sedia a rotelle" o "A piedi". Ogni
     campo propone "La tua posizione", "Scegli sulla mappa" (sposti la mappa
     sotto il segnaposto e premi "Fatto") e le ricerche recenti.
- Filtri di accessibilità nella ricerca: toccando la casella della
  destinazione compaiono "Accessibili in sedia a rotelle", "Parcheggi
  disabili" e "Bagni accessibili". Scelto un filtro, l'app cerca su
  OpenStreetMap (tramite Overpass) i luoghi segnati così entro 800 m dal
  centro della mappa e li elenca dai più vicini; toccandone uno si apre la
  sua scheda come per gli altri risultati.
- Una nuova ricerca può partire anche se la precedente è ancora in corso. Le
  ricerche già fatte restano in memoria. Nominatim restituisce l'indirizzo
  dei punti scelti sulla mappa.
- Calcolo dei percorsi in sedia a rotelle con il profilo di OpenRouteService,
  che evita gradini, pendenze e fondi sconnessi; gli ostacoli segnalati che
  bloccano vengono passati come zone da evitare. Senza un account (ospiti), senza la
  chiave OpenRouteService sul server o se il servizio non risponde, l'app usa Valhalla sul server pubblico di
  FOSSGIS, con il costo pedonale di tipo `wheelchair` (evita i gradini, ma
  in pratica non le pendenze; anche qui gli ostacoli che bloccano sono zone
  da evitare). Se anche Valhalla non risponde usa il profilo pedonale di OSRM su
  `routing.openstreetmap.de` e prova una deviazione intorno al primo ostacolo
  che blocca. Gli ostacoli lungo il tragitto si misurano dal tratto più
  vicino, non dai soli vertici. La scheda dice quale servizio ha calcolato il percorso e
  quanto sono completi i dati: completi con OpenRouteService, parziali con
  Valhalla (che segnala solo le scale), non verificati con OSRM. Un percorso
  OSRM non ha punteggio («Non verificato»), non è mai «Consigliato» e passa
  dopo quelli verificati, con l'avviso «Percorso a piedi non controllato per
  la sedia a rotelle: possibili gradini». Con "A piedi" l'app cerca il
  percorso più veloce (profilo `foot-walking` o pedonale di OSRM) e conta
  gli ostacoli senza deviare.
- Ordine dei percorsi in sedia a rotelle con un costo unico in secondi
  (`lib/services/route_cost.dart`, costanti in `route_cost_tuning.dart`):
  il tempo per percorrerlo (con la velocità personale e, sui tratti in
  pendenza di OpenRouteService, la funzione di Tobler con il massimo a -5%)
  più una penalità per ogni difficoltà: 40 minuti per un ostacolo che non si
  supera, 1 minuto per uno che rallenta, un'ora per gradini o scale, 15
  minuti per i lavori, 10 secondi al metro per le salite ripide, 1 al metro
  per il fondo sconnesso, 5 minuti per cordolo, 45 secondi per punto
  trafficato, 1 minuto al chilometro con dati parziali e 10 minuti se il
  tratto peggiore è sotto il 30%. Dati non verificati e limiti superati
  sono fasce che valgono più di qualunque penalità: un percorso OSRM non
  passa mai davanti a uno verificato, uno oltre i limiti mai davanti a uno
  entro i limiti. Così 400 m con una buca battono 3 km senza ostacoli. A
  parità di costo vince il tratto peggiore migliore, poi il più corto. Dopo
  il primo, «Evita ostacoli» indica un percorso con meno ostacoli che
  bloccano, «Più corto» il più corto. Sotto le schede una riga spiega i
  minuti in più rispetto al percorso più veloce: «+4 min per evitare 2
  ostacoli». In auto vale lo stesso costo, con il tempo in macchina.
- Accessibilità media e tratto peggiore: ogni tratto tra due vertici si
  divide in pezzi di al massimo 20 m, ciascuno con un punteggio da 0 a 100
  (il più basso tra pendenza, fondo, gradini, lavori, cordoli e ostacoli
  vicini). La scheda mostra la media pesata sulla lunghezza, la barra è
  verde, gialla o rossa secondo il tratto peggiore (da 70, da 30, sotto) e
  accanto c'è «· peggiore 0%». Il chip «Media 96% · Tratto peggiore 0%»
  centra la mappa sul tratto e lo annuncia al lettore di schermo
  («Tratto peggiore: 0%, gradini o scale, a 490 m dalla partenza»). Un
  avviso senza posizione (Valhalla senza indici, cordoli o ostacoli non
  posizionati) abbassa la media per i suoi metri e, se è il minimo, il
  chip resta disattivato.
- Gravità degli ostacoli: ogni tipo ha una gravità tipica (`kObstacleImpact`
  in `lib/models/obstacle.dart`): «blocca» (mancanza di rampa o ascensore,
  gradino, tratto troppo ripido, tornelli, ascensore fuori servizio,
  cantieri), «rallenta» (buche, ghiaia, porte strette, pali, auto sul
  marciapiede, ingombri) o «informa» (incroci con scarsa visibilità,
  segnaletica). In sedia a rotelle diventano zone da evitare solo gli
  ostacoli di «Ostacoli che non posso superare» (all'inizio quelli che
  bloccano), quelli per cui chi ha segnalato ha risposto «Blocca il
  passaggio» e quelli per cui la maggioranza ha risposto «No» a «Si riesce a
  passare?»; una risposta «Si passa, ma rallenta» di chi segnala li toglie.
  Gli altri restano sulla mappa e nel conteggio («2 ostacoli superabili»).
  Se gli ostacoli da evitare superano il limite del servizio (100 per
  OpenRouteService, 60 per Valhalla) entrano prima i più gravi, poi i più
  vicini alla linea che unisce partenza, tappe e arrivo.
- Modalità "In auto", per chi guida o viene accompagnato: l'app cerca su
  OpenStreetMap i parcheggi per disabili entro 500 m dalla destinazione,
  calcola il tragitto in auto (OSRM) fino ai due più vicini e da lì il
  percorso in sedia a rotelle fino all'ingresso. Sulla mappa il tratto in auto
  è blu scuro; la scheda dice quale parcheggio, quanti posti e quanti metri
  restano. In navigazione l'app dice "Parcheggia nel posto riservato…" e,
  lasciata l'auto, ricalcola in sedia a rotelle. Senza parcheggi segnati vicino
  lo dice e porta in auto fino alla destinazione.
- Modalità "Mezzi pubblici": bus, tram, metro e treni da
  [Transitous](https://transitous.org) (gratuito, mondiale, motore open source
  MOTIS), sempre con il profilo sedia a rotelle per i tratti a piedi e i
  cambi. Ogni scheda mostra gli orari veri ("8:00 → 8:25"), la catena dei
  mezzi e se sono accessibili ("Mezzi accessibili in sedia a rotelle", "1 mezzo
  non accessibile" o "Accessibilità dei mezzi non indicata"); i viaggi con un
  mezzo non accessibile vanno in fondo. Sotto le schede ci sono i mezzi uno per
  uno e il link obbligatorio alle fonti. In navigazione: "Sali sul bus 10
  direzione Centro alla fermata…" e "Scendi a…"; con i mezzi non si ricalcola
  in automatico. Regole d'uso di Transitous rispettate: solo
  `api.transitous.org`, cache di 2 minuti e almeno 5 secondi tra due richieste,
  link alle fonti e contatto del progetto nella pagina "Chi siamo".
  Transitous chiede che il progetto sia open source (lo è: licenza MIT) e,
  oltre 720 richieste al giorno, di avvisarli su Matrix. Copertura: Trenord
  e molte aziende lombarde sì, Brescia Mobilità (bus e metro urbani) non
  ancora.
- Parcheggi per disabili sulla mappa: il pulsante blu "P" mostra gli stalli e
  i parcheggi con posti riservati della zona inquadrata (da OpenStreetMap,
  tramite Overpass); toccandone uno si vedono posti, tariffa e durata massima,
  con "Indicazioni in auto".
- Segnalazione condivisa degli ostacoli su Cloud Firestore (collezione
  `segnalazioni`): si tiene premuto sulla mappa oppure si usa il pulsante
  "Segnala un ostacolo qui". Toccando un ostacolo se ne vedono i dettagli, si
  può confermare che c'è ancora oppure rimuoverlo. Gli ostacoli temporanei
  spariscono da mappa e percorsi se nessuno conferma che ci sono ancora, dopo
  un tempo che dipende dal tipo: 1 giorno per un'auto in sosta, 3 giorni per
  rifiuti e ingombri, 30 giorni per un cantiere (14 per gli altri). Ogni
  conferma fa ripartire il conteggio; i dati restano su Firestore.
- Nella segnalazione, scelto il tipo, la domanda facoltativa "Si passa?"
  ("Blocca il passaggio" o "Si passa, ma rallenta") parte dal valore tipico
  del tipo; si salva solo se chi segnala la tocca (campo `impact`) e per
  quella segnalazione vale più della gravità del tipo. La scheda
  dell'ostacolo la mostra ("Secondo chi l'ha segnalato: …"). Confermando una
  segnalazione già presente la risposta non si salva.
- Filtri per categoria e raggruppamento degli ostacoli vicini.
- Navigazione passo-passo con istruzioni vocali in italiano o inglese, ricalcolo
  quando si esce dal percorso e schermo sempre acceso durante il tragitto.
  La posizione si proietta sul tratto di percorso più vicino (non sul
  vertice), così distanze e avanzamento si misurano lungo il tracciato. La
  voce annuncia ogni manovra al massimo tre volte: "Prosegui per 300 metri"
  dopo la manovra precedente, "Tra 100 metri, svolta a destra" e infine
  "Svolta a destra", seguito da "poi…" se la manovra dopo arriva entro 40 m.
  Si è fuori percorso solo con due posizioni di fila oltre 30–70 m dal
  tracciato (la soglia cresce con l'incertezza del GPS; con più di ±60 m la
  posizione non decide), e si ricalcola al massimo ogni 10 secondi. Un
  ostacolo segnalato sul percorso viene annunciato a voce circa 45 secondi
  prima alla velocità attuale (tra 35 e 80 m più avanti lungo il tracciato;
  80 m se la velocità non è nota). Gli avvisi non si accavallano: un
  ostacolo non si annuncia nello stesso momento di una manovra, e tra due
  avvisi di ostacoli passano almeno 8 secondi.
- All'arrivo l'app dice da che lato della strada è la destinazione ("la
  destinazione è sulla sinistra"), a schermo e a voce, come "X on your left"
  di Google Maps: il lato si calcola dalla direzione dell'ultimo tratto.
- Stati del GPS chiari: un cerchio azzurro intorno alla posizione ne mostra
  l'incertezza (grande se la posizione è stimata dalla rete); in navigazione
  il pannello avvisa se la posizione è poco precisa (oltre ±40 m) e, se il
  GPS tace da 30 secondi e non risponde nemmeno a una richiesta diretta, dice
  "Segnale GPS perso" (anche a voce) e poi "Segnale GPS ritrovato". Se la
  posizione non si trova l'app distingue il permesso negato dal segnale
  assente e suggerisce di spostarsi all'aperto.
- Filtro della posizione: si usa solo una posizione più recente
  dell'ultima e, finché l'ultima è fresca, si scartano quelle molto meno
  precise (per esempio una stima dalla rete dopo un buon fix GPS) e i salti
  impossibili da raggiungere a 8 m/s tenendo conto dell'incertezza. Dopo
  tre scarti di fila la posizione si accetta comunque. Fuori dalla
  navigazione una stima dalla rete non sostituisce un fix GPS degli ultimi 2
  minuti.
- Avvisi sul percorso, come "This route has stairs" o "Steep hill" di Google
  Maps: con OpenRouteService l'app chiede pendenza, fondo stradale e tipo di
  via e segnala gradini, salite e discese oltre il 7% (in sedia a rotelle:
  oltre i limiti scelti, nel verso di marcia), pendenze del 4–6% e
  fondi sconnessi (ghiaia, ciottoli, sterrato…), con i metri e la posizione
  di ogni tratto. In sedia a rotelle gradini, salite ripide, lavori e fondi
  sconnessi pesano nel costo e abbassano il punteggio dei pezzi in cui
  stanno. Valhalla segnala solo scale e scale
  mobili (dalle sue manovre); con OSRM questi dati non ci sono e la scheda
  mostra «Non verificato» al posto del punteggio.
- Accessibilità del luogo nella sua scheda, come le voci "Accessible
  entrance / restroom / parking" di Google Maps: da OpenStreetMap (tramite
  Overpass) l'app legge se il luogo è accessibile in sedia a rotelle
  (`wheelchair`), il bagno accessibile (`toilets:wheelchair`), la descrizione
  (`wheelchair:description`), gli ingressi dell'edificio (`entrance` con
  `wheelchair`) e i parcheggi per disabili entro 150 m. Se Overpass non
  risponde la scheda funziona senza.
- Percorso fino all'ingresso accessibile: nelle indicazioni l'arrivo si
  sposta sull'ingresso accessibile in sedia a rotelle (o, se non ce n'è, su
  quello principale non segnato come inaccessibile) invece del centro
  dell'edificio. Gli ingressi compaiono sulla mappa (verde accessibile, rosso
  con gradini, grigio senza informazioni) e toccandone uno il percorso arriva
  lì.
- Durante la navigazione, passando a meno di 25 m da un ostacolo segnalato da
  altri l'app chiede "C'è ancora?" (anche a voce): "C'è ancora" lo conferma,
  "Non c'è più" lo toglie (solo con un account, o se è tuo), "Non sono
  sicuro" chiude senza salvare nulla.
  Si chiede una volta per ostacolo e la domanda sparisce dopo 45 secondi o
  quando ci si allontana.
- "Non c'è più" anche per chi non può rimuovere una segnalazione altrui (i
  vecchi account anonimi): vota, e quando almeno due persone hanno detto che l'ostacolo non c'è
  più (dopo l'ultima conferma) l'app smette di mostrarlo e di usarlo nei
  percorsi. Una conferma successiva lo fa ricomparire.
- Voti pesati sulla distanza (punto 32): entro 150 m più la precisione del
  GPS (al massimo 200 m) un voto è "sul posto", altrimenti "da lontano" (anche
  senza posizione o con una più vecchia di 2 minuti). I voti da lontano si
  vedono nella scheda ("Non c'è più: 1 persona sul posto, 2 da lontano") ma
  non tolgono l'ostacolo, non contano per "si passa" e non ne allungano la
  durata; "L'ostacolo non c'è più" da lontano su una segnalazione altrui
  diventa un voto. Una segnalazione fatta lontano dal punto scelto resta
  "Segnalata da remoto" finché qualcuno non la conferma sul posto. La
  posizione non si salva: solo in quale elenco finisce il voto.
- Segnalazioni doppie raggruppate (punto 9): segnalazioni della stessa
  categoria entro 10 m (25 m tra due cantieri) diventano un solo ostacolo,
  con un pallino sul marker col numero di persone, "Segnalato da 3 persone"
  e gli altri tipi nella scheda, la scadenza più lontana e un solo ostacolo
  nel conteggio del percorso. "L'ostacolo non c'è più" (che risolva o che
  sia un voto, sul posto o da lontano) riguarda solo le segnalazioni del
  tipo principale; quelle di altri tipi restano. Il gruppo
  sparisce per i voti "non c'è più" solo se ogni sua segnalazione ne ha
  abbastanza. La scheda mostra l'affidabilità (Da
  verificare, Segnalato, Confermato da più persone) calcolata da persone
  diverse, conferme recenti, voti da lontano (peso metà) e segnalazioni
  "non affidabile".
- "Segnala un problema" nella scheda (punti 33 e 59): persona o targa
  riconoscibile, contenuto offensivo, foto non pertinente, foto non
  aggiornata, segnalazione falsa o non affidabile. I primi due nascondono
  subito la foto se li segnala un account registrato; da un ospite contano
  come una delle due segnalazioni che servono per gli altri motivi della foto
  (due persone, almeno una con un account). Una foto già nascosta non si
  segnala più. "Falsa" abbassa l'affidabilità. La foto nascosta la vedono
  solo chi l'ha scattata ("in revisione") e l'amministratore, che la
  controlla da "Da controllare" nel menu (vedi docs/firebase-setup.md).
  Gli elenchi `photoFlaggedBy` e `unreliableBy` con i codici utente sono
  leggibili da chi ha fatto l'accesso, come i voti; il motivo sta solo nel
  documento di moderazione.
- All'arrivo l'app chiede "Com'era l'ingresso?" (Accessibile, Con gradini,
  Non l'ho trovato), anche a voce. La domanda si chiude da sola dopo 60
  secondi e compare al massimo 2 volte al giorno e 5 alla settimana. Le
  risposte vanno nella collezione `ingressi` di Firestore e la scheda del
  luogo le riassume ("Ingresso secondo chi è arrivato qui: accessibile per 3
  persone"), contando quelle entro 40 m e dell'ultimo anno.
- Dopo un'uscita dal percorso e il ricalcolo l'app chiede "Hai cambiato
  strada per un ostacolo?" (anche a voce): con "Sì, segnala" si apre la
  segnalazione nel punto in cui si è lasciato il percorso. Si chiede una
  volta per viaggio, solo a chi ha fatto accesso, e non se entro 40 m c'è
  già un ostacolo segnalato; la domanda sparisce dopo 45 secondi.
- "Si riesce a passare in sedia a rotelle?" (Sì, A fatica, No): si risponde
  dalla scheda dell'ostacolo oppure in navigazione, subito dopo aver detto
  "C'è ancora". La scheda riassume le risposte; quando almeno due persone
  dicono "Sì" e sono più di quelle che dicono "A fatica" o "No", i percorsi
  in sedia a rotelle non evitano più quell'ostacolo e non lo contano. Se
  invece chi dice "No" è più di chi dice "Sì" e "A fatica" insieme,
  l'ostacolo si evita qualunque sia il tipo.
- "Grazie a chi l'ha segnalato": dalla scheda di un ostacolo segnalato da
  altri si può ringraziare chi l'ha segnalato, una volta. La scheda mostra
  quante persone hanno ringraziato e chi ha segnalato, alla riapertura
  dell'app, legge "N persone ti hanno ringraziato per le tue segnalazioni"
  (il conteggio già visto resta sul dispositivo).
- Se l'app si chiude durante la navigazione, alla riapertura (entro 3 ore)
  chiede "Stai ancora andando a…?" e con "Riprendi" ricalcola il percorso
  dalla posizione attuale con lo stesso mezzo.
- "Cerca lungo il percorso" nella scheda dei percorsi, come "Search along
  route" di Google Maps: bagni accessibili in sedia a rotelle, panchine (anche
  le fermate con panchina) e fontanelle entro 80 m dal tracciato, cercati su
  OpenStreetMap tramite Overpass e mostrati sulla mappa con la distanza dalla
  partenza. La scheda ricorda anche che i percorsi possono non riflettere le
  condizioni reali della strada.
- Tappe intermedie: toccando un bagno, una panchina o una fontanella lungo il
  percorso lo si aggiunge come tappa (fino a 3). Il percorso passa dalle
  tappe, che si tolgono dalla scheda; in navigazione l'app dice "Hai
  raggiunto la tappa".
- Avvisi meteo con Open-Meteo (gratuito, senza chiave): con pioggia, neve,
  temperature vicine allo zero o caldo intenso la scheda dei percorsi lo dice
  (rampe scivolose, ghiaccio, fontanelle) e la navigazione lo ripete a voce
  alla partenza.
- Impostazioni della voce in navigazione: voce sì o no, lingua, annunci
  (completi o brevi: solo la manovra quando è il momento, l'arrivo e gli
  ostacoli), volume (bassa, media, alta) e velocità (lenta, normale,
  veloce), con "Prova la voce". Le scelte restano sul dispositivo. Toccando l'istruzione la si
  riascolta.
- Casa, Lavoro e luoghi salvati, come in Google Maps: nella scheda del luogo
  "Salva" lo memorizza come Casa, Lavoro o con un nome a scelta. Toccando la
  casella di ricerca compaiono le scorciatoie Casa e Lavoro e i luoghi
  salvati; mentre si scrive i salvati vengono per primi. Restano sul
  dispositivo, come le ricerche recenti.
- Foto nelle segnalazioni: si può scattare o scegliere una foto
  dell'ostacolo. L'app la riduce a 1280 px e la comprime, poi la salva nella
  collezione `foto` di Firestore insieme alla segnalazione; si vede aprendo la
  scheda dell'ostacolo. La scheda ricorda di non inquadrare persone né
  targhe.
- "Condividi il viaggio", come "Share trip progress" di Google Maps: durante
  la navigazione l'app copia un link (`?viaggio=…`) da mandare a chi vuoi.
  Chi lo apre vede sulla mappa dove sei, la destinazione e l'arrivo previsto,
  anche senza account. La posizione si aggiorna al massimo ogni 10 secondi;
  la condivisione finisce all'arrivo, con "Interrompi la condivisione" o dopo
  4 ore, e non contiene nome né email.
- "Salva per l'uso senza rete" nella scheda dei percorsi: salva nel browser
  (Cache Storage) le tile della mappa di un corridoio di 120 m intorno al
  tragitto, agli zoom 15 e 16 e al massimo 160 tile, e le tiene una
  settimana. I limiti servono a
  non scaricare grandi aree dai server delle tile. Se la rete cade
  durante la navigazione l'app lo dice (anche a voce), la mappa resta
  visibile, la navigazione continua sul percorso e il ricalcolo riparte
  quando torna la rete. L'app va aperta con la rete: il service worker
  resta dismesso apposta, per non servire versioni vecchie.
- "Opzioni del percorso" (icona con i cursori nella scheda dei percorsi),
  come "Route options" di Google Maps ma per la sedia a rotelle: salita e
  discesa massime, separate (3, 6, 7, 10 o 15%), cordolo da salire e da
  scendere, separati (3, 6 o 10 cm), larghezza minima del passaggio (70, 80,
  90 cm o 1,2 m, dove è nota) ed "Evita ciottoli, ghiaia e sterrato",
  passati sempre al profilo carrozzina di OpenRouteService
  (`profile_params.restrictions`, con `avoid_features: steps`). "Ostacoli
  che non posso superare" apre l'elenco dei 14 tipi di ostacolo: solo quelli
  scelti diventano zone da evitare ("Predefiniti" riporta i 6 che bloccano).
  I valori
  iniziali sono quelli del profilo «carrozzina manuale» di Route4U: salita
  7%, discesa 10%, cordoli 3 cm, larghezza 70 cm; chi aveva i vecchi
  predefiniti (6%, 6 cm) passa a questi, quindi i cordoli diventano più
  severi. OpenRouteService ha una sola pendenza massima e un solo cordolo
  massimo, senza verso, e accetta solo 3, 6, 10 o 15%: l'app manda il cordolo
  più basso e la pendenza più bassa arrotondata per difetto (7% → 6%) e poi
  controlla i tratti nel verso di marcia (dati `steepness`): un percorso con
  una salita o una discesa oltre il limite scelto scende in classifica, non
  è mai «Consigliato» e l'avviso dice «oltre il tuo limite»; se lo sono
  tutti, il primo si chiama «Oltre i limiti». Valhalla riceve la pendenza
  più bassa come `max_grade`, ma per i pedoni in pratica non la usa: con
  Valhalla le pendenze non sono controllate. Se OpenRouteService risponde
  che nessun percorso rispetta i limiti (404, codici 2009 e 2010) l'app
  mostra il migliore senza (sempre senza scale) e lo dice. I cordoli
  nel verso di marcia li controlla l'app su OpenStreetMap (Overpass, al
  massimo 5 secondi, i primi tre percorsi; in auto solo dopo il
  parcheggio), dopo aver mostrato i percorsi: negli attraversamenti
  percorsi (`footway=crossing`, estremi e punto medio entro 4 m) il
  cordolo all'inizio si scende e quello alla fine si sale, con l'altezza da
  `kerb:height` o dal tipo (`kerb=lowered` 3 cm, `flush` 0 cm, `raised`
  «non ribassato»); quelli oltre il limite diventano l'avviso «Cordolo da
  scendere di 4 cm (il tuo limite è 3 cm)». I percorsi non si riordinano,
  ma uno che ora supera i limiti perde «Consigliato». A piedi
  c'è "Evita scale" (passeggino, deambulatore, bastone): `avoid_features:
  steps` sul profilo `foot-walking`; se non c'è un percorso senza scale, o
  si arriva a OSRM, l'app lo dice. Nello stesso pannello la velocità
  personale (lenta, normale, veloce) corregge tutti i tempi. Le scelte
  restano sul dispositivo (`freeway.route_preferences.v2`, in JSON; quelle
  delle versioni precedenti si convertono alla prima apertura; l'elenco
  degli ostacoli in `freeway.route_preferences.avoid_added` e
  `avoid_removed`, come differenza dai predefiniti).
- "Elenco indicazioni" nella scheda dei percorsi, come "Steps" di Google
  Maps: tutte le svolte con le distanze prima di partire, lette una per una
  dai lettori di schermo ("Passo 2 di 5: …").
- Orario di arrivo e orari di apertura, come in Google Maps: ogni percorso
  dice a che ora si arriva ("Arrivo 10:42") e durante la navigazione il
  pannello mostra "Arrivo 10:42 · 12 min". La scheda del luogo dice se è
  aperto ("Aperto ora · chiude alle 19:00") leggendo il tag
  `opening_hours` di OpenStreetMap, e la scheda dei percorsi avvisa
  "Potrebbe essere chiuso quando arrivi" o "Chiude poco dopo il tuo
  arrivo". Si capisce solo la forma più comune degli orari (giorni e fasce
  orarie, `24/7`, `off`): quelli più complessi e i festivi non si
  indovinano e l'app non dice niente.
- "Le tue segnalazioni" (icona con la coppa in alto): le proprie
  segnalazioni, anche quelle nascoste, con il motivo (non confermate da
  tempo, o altre persone dicono che non ci sono più), le conferme, i
  "grazie" e le risposte "si passa?" ricevute, e gli aiuti dati agli altri.
  Un livello, come le "Guide locali" di Google Maps ma senza premi: una
  segnalazione vale 3 punti, una conferma o una risposta 1. Toccando una
  segnalazione la mappa la mostra. Tutto si calcola dalle segnalazioni già
  lette: niente dati in più su Firestore.
- Ringraziamenti a chi contribuisce, come l'email "Your week in review" di
  Google Maps:
  - dopo una segnalazione, una conferma o una risposta "si passa?" il
    messaggio di grazie dice i punti guadagnati e quanti ne mancano al
    livello dopo ("+1 punto. Ancora 6 punti per «Guida»."), oppure il nuovo
    livello o il nuovo badge; "Vedi" apre "Le tue segnalazioni";
  - 6 badge con l'avanzamento ("Fotoreporter": foto in 5 segnalazioni,
    "Verificatore": 10 conferme o risposte, "Grazie di cuore": 5 grazie
    ricevuti…) e "Il tuo prossimo badge è vicino!";
  - "Aiuta ancora": un ostacolo entro 1 km, segnalato da altri, che nessuno
    conferma da almeno 30 giorni, da verificare con un tocco;
  - "La tua settimana": una volta a settimana, all'apertura, se nella
    settimana prima (da lunedì a domenica) si è contribuito, l'app riassume
    segnalazioni, foto, conferme, risposte e "non c'è più", la segnalazione
    più recente, l'impatto (conferme e grazie ricevuti, ostacoli ancora
    sulla mappa), il livello e il prossimo badge. Firestore non sa quando si
    è confermato o risposto: l'ora di questi aiuti resta sul dispositivo,
    per utente, insieme alla settimana già mostrata.
- Bussola, come in Google Maps: il pallino della posizione ha un cono
  azzurro che indica dove guarda il telefono, e il pulsante con l'ago (sopra
  lo zoom) passa da "nord in alto" a "direzione in alto". In navigazione la
  mappa gira nel verso del percorso, più stabile della bussola; le icone
  restano dritte. Nel browser si usa l'orientamento del dispositivo (su
  iPhone Safari chiede il permesso al primo tocco); la scelta resta sul
  dispositivo. Il pulsante compare quando la bussola risponde, durante la
  navigazione o con la mappa ruotata; con la mappa girata a mano un tocco
  riporta il nord in alto.
- Gesti come su Google Maps: zoom con pizzico (dita o touchpad del PC),
  rotellina, Ctrl + rotellina, doppio tocco, doppio tocco tenuto e
  trascinato, tocco con due dita per allontanare, tasti + e − dopo un clic
  sulla mappa, frecce per spostarla. La mappa si ruota con due dita (dopo
  20° di torsione, così un pizzico resta uno zoom) o con Ctrl +
  trascinamento; un Ctrl + clic riporta il nord. Girarla a mano spegne
  "direzione in alto", tranne in navigazione.
- "Ascensore o rampa fuori servizio" tra gli ostacoli temporanei: sparisce
  dopo 2 giorni se nessuno conferma che è ancora fermo, e le domande
  diventano "È ancora fuori servizio?" con "Ancora fermo" e "Funziona di
  nuovo". A voce basta dire "l'ascensore è rotto"; "non c'è l'ascensore"
  resta "Mancanza di rampa/ascensore". Le regole di Firestore non cambiano.
- "Segnala un ostacolo a voce" (pulsante col microfono, anche durante la
  navigazione): si dice il tipo di ostacolo ("gradino", "auto sul
  marciapiede", "cantiere"…) e l'app lo riconosce dalle parole chiave, in
  italiano o in inglese, poi chiede conferma ("Segnalo «…» qui?") prima di
  salvarlo nella posizione in cui si è parlato. Se non lo riconosce apre
  l'elenco dei tipi. Usa il riconoscimento vocale del browser (Chrome, Edge,
  Safari); dove non c'è il pulsante non compare.
- Sotto la casella di ricerca, "Incolla l'indirizzo copiato" mette nel campo
  il testo degli appunti e lo cerca.
- Se durante la navigazione qualcuno segnala un ostacolo sul tratto ancora da
  fare (in sedia a rotelle e in auto solo se blocca), l'app avvisa (anche a voce), cerca un percorso che lo eviti e propone
  "Usa il nuovo percorso" con i minuti in più o in meno; se non ce n'è uno lo
  dice.
- Accessibilità: supporto ai lettori di schermo attivo da subito sul web,
  etichette per pulsanti e segnaposti della mappa, testi con contrasto almeno
  4,5:1 e niente animazione della posizione se il sistema chiede di ridurre i
  movimenti.
- Schede informative "Chi siamo", "Come funziona", "Prossimi passi" e
  "Privacy" (informativa sul trattamento dei dati).
- "I tuoi dati" nel menu informazioni: "Copia i miei dati" copia negli
  appunti un JSON con profilo, segnalazioni, conferme, voti e dati salvati sul
  dispositivo; "Elimina account e dati" cancella le proprie segnalazioni con le
  foto, ritira conferme, voti, "grazie" e risposte date, cancella le risposte
  sugli ingressi, i viaggi condivisi, i limiti, i dati del dispositivo (anche
  le mappe salvate senza rete) e l'account.

## Struttura

```
lib/
  main.dart                 avvio, Firebase, scelta tra login e mappa
  firebase_options.dart     configurazione Firebase (web)
  theme/app_theme.dart      colori e tema chiaro/scuro
  models/                   ostacoli, percorsi, schede informative
  services/                 posizione, percorsi (OpenRouteService, Valhalla e
                            OSRM), mezzi pubblici, Photon, Nominatim, Overpass,
                            Firestore, server API, navigazione, sintesi vocale
  screens/                  login e mappa
  widgets/                  componenti dell'interfaccia
web/                        pagina HTML, manifest e icone dell'app web
assets/                     immagini del progetto
test/                       test Flutter per servizi e interfaccia
firestore.rules             regole di sicurezza di Cloud Firestore
firestore_tests/            test delle regole Firestore
tool/                       script per preparare la pubblicazione
tools/traffic-worker/       server API (HERE, TomTom) su VM Oracle e Render
tools/agents/               test nel browser con Playwright
deploy/, render.yaml        configurazione del server su VM Oracle e Render
docs/                       Firebase, dati e flussi, strumenti per agenti
.github/workflows/          verifiche, sito, APK, server, sentinella
android/, ios/              configurazione Flutter per dispositivi mobili
linux/, macos/, windows/    configurazione Flutter per desktop
```

## Avvio

Serve Flutter 3.47 o successivo (lo richiede `shared_preferences`, che salva
le ricerche recenti; l'ultima verifica è stata fatta con Flutter 3.50).

```bash
flutter pub get
```

```bash
flutter run -d chrome
```

### Percorsi in sedia a rotelle (OpenRouteService)

La chiave OpenRouteService **non è nell'app né nel sito**: ce l'ha solo il server
API (`tools/traffic-worker`, `POST /ors/{profilo}`), che inoltra le richieste di
percorso solo a chi ha un account, con tetti al giorno e al mese.

1. Crea un account gratuito su <https://openrouteservice.org/dev/#/signup> e
   copia la chiave API.
2. Aggiungila come secret `ORS_API_KEY` in **Settings → Secrets and variables →
   Actions** del repository. La usano solo i workflow «Deploy backend» (VM) e
   «Chiavi su Render». I workflow di build (sito e APK) non la ricevono e
   controllano che nessuna chiave OpenRouteService sia finita nei file generati.
3. In locale punta l'app al server e accedi con un account:
   `flutter run -d chrome --dart-define=TRAFFIC_URL=https://tuo-server`. Senza
   account, o senza server, i percorsi arrivano da Valhalla e OSRM.

Il piano gratuito ha un blocco rigido giornaliero; superato quello, il server
risponde 503 e l'app torna da sola a Valhalla.

### Mappa nitida (CARTO, facoltativo)

Le tile di OpenStreetMap sono immagini da 256 pixel e sui telefoni sembrano
sgranate. Con una chiave di CARTO l'app usa Voyager in versione `@2x`, in
entrambi i temi (Dark Matter era troppo scuro e poco leggibile); oltre lo
zoom 18 ingrandisce le tile del 18. Senza chiave CARTO mostra una filigrana, quindi
l'app resta sulle tile di OpenStreetMap.

1. Crea un account su <https://carto.com/basemaps/apikey/> e una chiave per le
   basemap. Secondo il README di CARTO (github.com/CartoDB/basemap-styles) è
   gratuita per uso non commerciale fino a 5 milioni di tile al mese:
   verifica le condizioni attuali su <https://carto.com/legal/basemap-terms/>.
2. In locale: `flutter run -d chrome --dart-define=CARTO_KEY=la-tua-chiave`.
3. Per GitHub Pages, aggiungila come secret `CARTO_KEY` in **Settings →
   Secrets and variables → Actions**.

La chiave finisce nel JavaScript pubblicato: è pensata per i browser, ma usa
un account dedicato al progetto.

### Server API: servizi HERE e traffico (TomTom)

Le chiavi dei servizi a pagamento non possono stare nell'app, perché finirebbero
nel codice pubblico. Restano in un piccolo server Node (`tools/traffic-worker/`)
che risponde solo a chi ha fatto l'accesso con un account (l'ospite senza
account non lo usa), tiene i tetti che fanno restare HERE nelle soglie gratuite
e offre:

- i servizi HERE: percorso a piedi in più, cantieri e chiusure, mezzi pubblici
  accessibili e ricerca quando le fonti gratuite non trovano nulla;
- il traffico in tempo reale di TomTom (solo con `TOMTOM_KEY`): i percorsi a
  piedi e in sedia a rotelle avvisano delle strade principali trafficate e, se
  c'è un'alternativa più tranquilla che non allunga di oltre il 15%, la
  propongono per prima ("Meno traffico").

Il server gira su una VM Oracle Cloud (principale) con un servizio Render di
riserva; l'app passa da sola alla riserva se la VM non risponde. Il deploy è
fatto dal workflow «Deploy backend», il controllo continuo dal workflow
«Sentinella API», e il codice è provato dal workflow «Server API». L'indirizzo
della VM sta solo nel secret `VM_HOST`; in alternativa `TRAFFIC_URL` e
`API_BACKUP_URL` come variabili del repository. La guida completa è in
[tools/traffic-worker/README.md](tools/traffic-worker/README.md). Senza server
raggiungibile l'app usa i servizi gratuiti di sempre.

## Regole di sicurezza di Firestore

`firestore.rules` stabilisce chi può leggere e scrivere le segnalazioni:

- segnalazioni, risposte sugli ingressi e viaggi condivisi si leggono senza
  account (anche dall'ospite, che non ha nessuna autenticazione Firebase);
  scrivere, votare o confermare richiede un account. L'accesso anonimo di
  Firebase è disattivato: le regole trattano ancora come «ospiti» i vecchi
  account anonimi, ma non se ne creano più;
- una segnalazione si crea solo a proprio nome, con l'ora del server e con i
  soli campi `lat`, `lng`, `type`, `category` (facoltativo), `timestamp`,
  `userId`, `hasPhoto` (facoltativo), `impact` (facoltativo, `blocca` o
  `rallenta`, non modificabile) e `remote` (facoltativo, solo `true`) validi;
- la foto (`foto/{id}`) si salva solo nella stessa scrittura della propria
  segnalazione con `hasPhoto`, è lunga al massimo 700.000 caratteri in base64
  (circa 500 KB), non si modifica e si cancella solo insieme alla
  segnalazione o dall'amministratore. Si legge una foto alla volta (nessuno
  può elencarle); una foto nascosta (`photoHidden`) la leggono solo chi l'ha
  scattata e l'amministratore. Le foto stanno in Firestore e non in Firebase
  Storage, che ora richiede il piano a pagamento Blaze;
- un viaggio condiviso (`viaggi/{id}`, con id lungo e casuale) si legge solo
  conoscendone l'id e finché non scade, anche senza account; nessuno può
  elencare i viaggi. Lo crea solo chi viaggia, a proprio nome e per al
  massimo 4 ore; solo lui lo aggiorna (non più di una volta ogni 3 secondi)
  o lo cancella, e la scadenza può solo avvicinarsi. Per cancellare da soli
  i viaggi scaduti si può attivare in console una regola TTL di Firestore
  sul campo `expiresAt` della collezione `viaggi`;
- ognuno può fare al massimo una segnalazione ogni 30 secondi e una rimozione
  ogni 10 secondi (l'ora dell'ultima azione è nel documento `limiti/{uid}`,
  aggiornato nella stessa scrittura);
- le risposte "Com'era l'ingresso?" (`ingressi/{id}`) hanno solo `lat`,
  `lng`, `answer` (`accessibile`, `gradini` o `non_trovato`), `timestamp` e
  `userId`, si creano a proprio nome al massimo una ogni 60 secondi
  (`lastEntranceAt` in `limiti/{uid}`), non si modificano e le cancella solo
  chi le ha date;
- le uniche modifiche ammesse sono "Confermo, c'è ancora", il voto "Non c'è
  più", il "Grazie" e la risposta "Si riesce a passare?": si aggiunge il proprio uid a
  `confirmedBy`, a `notThereBy`, a `thankedBy` (il "grazie", con
  `lastThankAt`) o a una sola tra `passYesBy`, `passHardBy` e `passNoBy`
  (con `lastPassVoteAt`), una sola volta e non sulle proprie segnalazioni;
  i voti da lontano vanno negli stessi elenchi con `Remote` (con
  `lastRemoteVoteAt`, senza toccare le ore dei voti sul posto), e un voto sul
  posto dopo uno da lontano sposta il proprio uid nella stessa scrittura;
- le segnalazioni di contenuti scrivono `moderazione/{idSegnalazione}_{uid}`
  (motivo, ora del server, uid, se è un ospite), il proprio uid in
  `photoFlaggedBy` o `unreliableBy` e `lastFlagAt` in `limiti/{uid}` (una
  ogni 30 secondi), tutto insieme, solo se il documento di moderazione non
  c'era già e la foto non è già nascosta; `photoHidden` diventa vero solo nei
  casi previsti. Chi ha un account e si ritira da `photoFlaggedBy` azzera
  `photoFlagRegistered`. Ogni modifica di una segnalazione si controlla con
  una sola famiglia di regole, scelta dai campi che cambia (resta lontana dal
  limite di 1000 espressioni); una scrittura che non cambia niente è ammessa
  solo all'amministratore. I test delle regole
  sono in `firestore_tests/rules.test.mjs`. I documenti di moderazione li leggono e
  cancellano solo chi li ha
  scritti e l'amministratore (`amministratori/{uid}`, creato a mano dalla
  console), che può anche rimettere visibile o eliminare la foto e togliere
  la segnalazione dalla mappa;
- per eliminare i propri dati ("Elimina account e dati") si può togliere il
  proprio uid da ciascuno di questi elenchi, senza cambiare altro, elencare e
  cancellare i propri viaggi condivisi e cancellare `limiti/{uid}` quando i
  tempi minimi sono già passati;
- "L'ostacolo non c'è più" non cancella la segnalazione ma la segna come
  risolta (`resolvedAt`, `resolvedBy`, una sola volta): sparisce dalla mappa e
  dai percorsi, ma chi l'ha fatta tiene i punti. Sulle proprie si può sempre,
  su quelle degli altri serve un account e vale il limite di frequenza;
- le proprie segnalazioni si cancellano sempre, anche tutte insieme ("Elimina
  la segnalazione: era sbagliata", "Elimina account e dati"); chi ha un
  account può cancellare anche quelle degli altri, con il limite di frequenza;
- il resto del database è chiuso.

Prima di segnalare, l'app avvisa se a meno di 25 m c'è già una segnalazione
dello stesso tipo e propone di confermarla invece di duplicarla.

### Test delle regole

`firestore_tests/` prova le regole con l'emulatore di Firestore (servono
Node.js 22 e Java 21):

```bash
cd firestore_tests && npm ci && npm test
```

Il workflow `.github/workflows/rules-test.yml` esegue gli stessi test a ogni
push su `main` e in ogni pull request.

## Pubblicazione

Il sito sta su GitHub Pages (vedi sopra) e l'app Android è nella release «Ultima
build» (vedi «App Android»). Firebase serve per login e segnalazioni
(Authentication e Firestore); i servizi HERE e il traffico passano dal server
API su VM Oracle con Render di riserva (vedi «Server API»).
[Come creare e impostare il progetto Firebase](docs/firebase-setup.md).

Senza un progetto Firebase in `lib/firebase_options.dart` il sito resta online
e si apre direttamente sulla mappa: ricerca, percorsi, navigazione e voce
funzionano, mentre account, segnalazioni, conferme, ingressi, condivisione del
viaggio e "Le tue segnalazioni" sono spenti con un avviso. Non c'è più una
pagina di manutenzione.

Le regole di Firestore si pubblicano da sole a ogni push su `main`, dopo che
le prove nell'emulatore sono passate, se il repository ha il secret
`FIREBASE_SERVICE_ACCOUNT` e la variabile `FIREBASE_PROJECT_ID`. A mano:

```bash
firebase deploy --only firestore:rules --project ID-DEL-TUO-PROGETTO
```

### Titolare e contatto per la privacy

L'informativa ("Privacy" nel menu) mostra il titolare del trattamento e il
contatto scritti in `lib/models/info_page.dart` (`kPrivacyController` e
`kPrivacyContact`). Finché sono vuoti, indica il team FreeWay.

### Firebase App Check (facoltativo)

App Check fa accettare a Firestore solo le richieste che arrivano davvero
dall'app, bloccando script e bot.

1. Nella console Firebase apri **App Check**, registra l'app web con
   **reCAPTCHA Enterprise** e crea una chiave del sito per i domini
   `lorenzomp7.github.io` e `localhost`.
2. Salva la chiave del sito come secret `RECAPTCHA_SITE_KEY` nel repository
   (in locale: `--dart-define=RECAPTCHA_SITE_KEY=...`).
3. Dopo la pubblicazione controlla in **App Check** che le richieste risultino
   verificate, poi attiva l'**applicazione forzata** per Cloud Firestore.

Senza la chiave l'app funziona come prima, senza App Check.

## Dati, navigazione e flussi

[Le risposte ai punti 21–25](docs/dati-navigazione-flussi.md) spiegano dove
stanno account e segnalazioni e cosa serve per il GDPR, quali provider di
navigazione conviene usare, come funzionano i parcheggi per disabili e se
esistono dati sulle auto in movimento e sui flussi di persone.

## Licenza

Il codice di FreeWay è distribuito con la [licenza MIT](LICENSE): chiunque può
usarlo, modificarlo e ridistribuirlo, anche in altri progetti, purché mantenga
l'avviso di copyright e il testo della licenza. I dati delle mappe restano
© OpenStreetMap (licenza ODbL) e gli orari dei mezzi pubblici seguono le
condizioni delle fonti elencate da Transitous; le librerie usate hanno ciascuna
la propria licenza.

## Nota sull'origine del codice

Il codice sorgente originale non era disponibile: questo codice è stato
ricostruito dalla build compilata della prima versione online (senza source
map). Logica, testi, colori, icone e layout sono stati ricavati dal
JavaScript compilato. Il risultato compila e la schermata di accesso è identica a
quella pubblicata. Nomi di classi, variabili e file sono invece ricostruiti, e
alcuni dettagli del tema (per esempio gli stili di pulsanti e campi non visibili
nelle schermate principali) sono un'approssimazione.

## Strumenti per agenti e test nel browser

Sono configurati agent-skills, Playwriter, Vibetest Use, Container Use e Gemini
CLI. Il comando `python3 tool/agent_tools.py setup all` prepara gli strumenti
locali; Container Use e gli esempi Syncfusion hanno setup separati.
Il workflow `agent-qa.yml` verifica l'app con Flutter e Playwright su desktop e
telefono. Collegamenti al browser, autenticazioni e chiavi AI vanno completati
nel client che esegue gli strumenti.

[Installazione, comandi e stato delle integrazioni](docs/agent-tools.md).
