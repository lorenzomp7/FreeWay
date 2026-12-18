import 'package:flutter/material.dart';

/// Contenuto delle schede informative ("Chi siamo", "Come funziona", ...).
class InfoPage {
  const InfoPage({
    required this.title,
    required this.subtitle,
    required this.icon,
    this.paragraphs = const [],
    this.bullets = const [],
    required this.footer,
    this.url,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final List<String> paragraphs;
  final List<String> bullets;
  final String footer;

  /// Pagina completa da aprire dal pulsante in fondo alla scheda (facoltativa).
  final String? url;
}

/// Titolare del trattamento e contatto mostrati nell'informativa.
/// Il titolare può essere una persona fisica (nome e cognome) o un ente.
const String kPrivacyController = 'Lorenzo Mainetti';
const String kPrivacyContact = 'lorenzomainettipm@gmail.com';

/// Informativa completa, pubblicata con il sito (web/privacy/index.html).
const String kPrivacyUrl = 'https://lorenzomp7.github.io/FreeWay/privacy/';

/// Informativa sul trattamento dei dati (artt. 13 e 14 GDPR), in breve.
const InfoPage privacyPage = InfoPage(
  title: 'Privacy',
  subtitle: 'Quali dati usa FreeWay e come eliminarli',
  icon: Icons.privacy_tip_outlined,
  paragraphs: [
    'Titolare del trattamento: $kPrivacyController, per il progetto FreeWay '
        'di Enactus UniBs. Per domande o per esercitare i tuoi diritti: '
        '$kPrivacyContact.',
    'Account e segnalazioni sono salvati su Google Firebase (Authentication '
        'e Cloud Firestore), che li tratta per conto nostro secondo i '
        'Firebase Data Processing and Security Terms.',
  ],
  bullets: [
    "Account: email (o profilo Google). Servono a far funzionare l'app "
        "(art. 6.1.b GDPR). L'ospite non ha un account: non salviamo nulla "
        'su di lui e può solo guardare.',
    'Richiesta di accesso: quando ti registri salviamo la tua email, la data '
        'della richiesta e l’esito, con chi ha deciso (art. 6.1.b GDPR).',
    'Segnalazioni: posizione e tipo dell’ostacolo, ora, il tuo codice '
        'utente, la foto se la aggiungi, conferme, voti "Non c\'è più", '
        '"Grazie" e risposte "Si riesce a passare?". Sono visibili a chi usa '
        'l’app. Non fotografare persone né targhe.',
    'Voti e segnalazioni pesati sulla distanza: quando voti o segnali, '
        'l’app confronta sul dispositivo la tua posizione con quella '
        'dell’ostacolo. Sui server non salviamo la tua posizione, ma solo '
        'in quale elenco finisce il tuo codice ("sul posto" o "da '
        'lontano"): chi legge i dati può quindi capire che eri entro circa '
        '200 m dall’ostacolo quando hai votato "sul posto".',
    'Segnala un problema: se segnali una foto o una segnalazione, salviamo '
        'il motivo, l’ora, il tuo codice utente e se sei ospite. Il motivo '
        'lo vedete solo tu e chi controlla le segnalazioni. Come per i voti, '
        'il tuo codice utente entra nell’elenco di chi ha segnalato, che è '
        'visibile agli altri utenti dell’app. Il motivo si tiene finché chi '
        'controlla non decide (foto tenuta o eliminata, segnalazione tolta o '
        'archiviata) o finché non elimini i tuoi dati.',
    'Risposte "Com\'era l\'ingresso?": posizione, risposta, ora e codice '
        'utente.',
    'Viaggio condiviso: solo se lo attivi, la tua posizione e la '
        'destinazione vengono salvate e le vede chi riceve il link, per al '
        'massimo 4 ore. Le cancelli con "Interrompi" o con "Elimina account '
        'e dati".',
    'Fuori dal viaggio condiviso, la tua posizione GPS e il mezzo scelto '
        '(sedia a rotelle, a piedi, in auto) non vengono salvati sui nostri '
        'server. Le coordinate dei '
        'punti cercati e dei percorsi vengono inviate ai servizi di mappa: '
        'OpenStreetMap e CARTO (immagini della mappa), Photon (Komoot), '
        'Nominatim, Overpass, '
        'OpenRouteService, Valhalla e OSRM (FOSSGIS), Transitous (solo '
        'con "Mezzi pubblici"), Open-Meteo; senza GPS '
        'la posizione è stimata dall’indirizzo IP (ipwho.is, ipapi.co).',
    'Server API di FreeWay: fa da tramite verso HERE (ricerca) e TomTom '
        '(traffico). Salva su disco solo il conteggio delle richieste per '
        'codice utente e giorno, cancellato il giorno dopo.',
    'Sul dispositivo restano ricerche recenti, luoghi salvati, opzioni del '
        'percorso, impostazioni della voce, il viaggio in corso (per 3 ore), '
        'il conteggio del tuo contributo e le mappe salvate senza rete.',
    'Hai diritto di accedere ai tuoi dati, averne una copia, correggerli e '
        'cancellarli, e di reclamare al Garante per la protezione dei dati '
        'personali. Dal menu "I tuoi dati" puoi copiarli o eliminare account '
        'e dati in ogni momento.',
  ],
  footer:
      'Le segnalazioni restano finché sono utili: quelle temporanee spariscono '
      'dalla mappa dopo 14 giorni senza conferme.',
  url: kPrivacyUrl,
);

const List<InfoPage> infoPages = [
  InfoPage(
    title: 'Chi siamo',
    subtitle: 'Il progetto e le persone dietro FreeWay',
    icon: Icons.diversity_3_rounded,
    paragraphs: [
      "FreeWay nasce dall'idea di rendere le città più accessibili a tutti/e. "
          'Vogliamo aiutare le persone a spostarsi liberamente, segnalando in '
          'tempo reale gli ostacoli sulle strade e sui marciapiedi.',
      'Il progetto è realizzato da un team di studenti/sse e dottorandi/e '
          "dell'Università degli Studi di Brescia: Lorenzo Mainetti (Team "
          'leader), Chiara Leggerini (Project manager), Michela Lanzini, Matteo '
          'Boniotti, Anita Paiardi e Andrea Menardo.',
      'Codice sorgente e contatti: github.com/lorenzomp7/FreeWay. Dati delle '
          'mappe © OpenStreetMap, immagini della mappa © OpenStreetMap o © '
          'CARTO; orari dei '
          'mezzi pubblici da Transitous '
          '(transitous.org/sources), un servizio gratuito gestito da '
          'volontari.',
    ],
    footer:
        "Crediamo che l'inclusione passi anche dalla tecnologia semplice e condivisa.",
  ),
  InfoPage(
    title: 'Come funziona',
    subtitle: 'Tre gesti per muoverti e contribuire',
    icon: Icons.lightbulb_outline_rounded,
    paragraphs: [
      'Con FreeWay trovi il percorso pedonale migliore da un punto A a un '
          'punto B, tenendo conto delle barriere segnalate dalla community.',
    ],
    bullets: [
      'Cerca il luogo da raggiungere, poi scegli da dove partire: FreeWay '
          'calcola il percorso più accessibile.',
      'Tieni premuto sulla mappa, oppure usa il pulsante "Segnala un ostacolo '
          'qui", per segnalare un ostacolo che incontri.',
      "Tocca un ostacolo per scoprire di cosa si tratta, confermare che c'è "
          'ancora o segnalare che è stato rimosso.',
    ],
    footer:
        "Ogni segnalazione viene condivisa con tutte le persone che usano l'app.",
  ),
  InfoPage(
    title: 'Prossimi passi',
    subtitle: 'A cosa stiamo lavorando',
    icon: Icons.rocket_launch_outlined,
    bullets: [
      'Mappe e percorsi più fluidi, con API dedicate.',
      'Navigazione passo-passo sempre più precisa lungo il tragitto.',
      'Possibilità di allegare una foto alla segnalazione.',
      'Un indice di vivibilità costruito sui dati raccolti dalla community.',
    ],
    footer: 'Continua a seguirci: il cambiamento passa anche da te!',
  ),
  privacyPage,
];
