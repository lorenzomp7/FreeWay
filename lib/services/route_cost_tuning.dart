/// Tutte le costanti del costo unico dei percorsi (N°4) e dell'accessibilità
/// per pezzi (N°64), in un solo posto per tararle.
///
/// I costi sono in secondi: un percorso «costa» il tempo che serve a
/// percorrerlo più una penalità per ogni difficoltà. I punteggi vanno da 0
/// (impraticabile) a 100 (nessuna difficoltà nota).
abstract final class RouteCostTuning {
  // --- Pezzi del percorso ---------------------------------------------------

  /// Lunghezza massima di un pezzo: ogni tratto tra due vertici si divide in
  /// pezzi uguali di al massimo 20 m, abbastanza piccoli da trovare un
  /// gradino e abbastanza grandi da restare pochi su percorsi lunghi.
  static const double pieceMeters = 20;

  // --- Velocità e pendenza (Tobler) -----------------------------------------

  /// Pendenza (come frazione, -0,05 = discesa del 5%) alla quale la
  /// velocità è massima nella funzione di Tobler modificata. Tobler a piedi
  /// usa -5%; il punto 4 del piano proponeva -0,87%, ma per una sedia a
  /// rotelle la discesa del 5% non è più faticosa del piano e l'effetto sul
  /// costo è piccolo. Per cambiarla basta questa costante: [toblerFactor]
  /// vale sempre 1 in piano.
  static const double toblerPeakSlope = -0.05;

  /// Quanto in fretta cala la velocità allontanandosi dalla pendenza
  /// migliore: 3,5 è il valore della formula di Tobler.
  static const double toblerSteepness = 3.5;

  /// Velocità in m/s quando il servizio non dà distanza o durata.
  static const double defaultSpeed = 1.0;

  /// Pendenza tipica (frazione) di ogni classe `steepness` di
  /// OpenRouteService, dall'1 al 5 (il segno viene dalla classe): circa il
  /// centro di ogni intervallo (1–4%, 4–7%, 7–10%, 10–16%, oltre 16%).
  static const List<double> classSlope = [0, 0.025, 0.055, 0.085, 0.13, 0.18];

  // --- Penalità in secondi --------------------------------------------------

  /// Un ostacolo che l'utente non può superare: 40 minuti. Più di un giro
  /// lungo, meno dei gradini (che non si superano mai).
  static const int blockingObstacleSeconds = 2400;

  /// Un ostacolo che rallenta (buche, un'auto sul marciapiede) o che blocca
  /// ma che l'utente ha tolto da «Ostacoli che non posso superare».
  static const int slowsObstacleSeconds = 60;

  /// Un ostacolo da sapere (segnaletica, scarsa visibilità): non cambia il
  /// percorso.
  static const int informsObstacleSeconds = 0;

  /// Gradini o scale: un'ora, qualunque sia la lunghezza. Restano dopo
  /// tutto il resto entro la stessa fascia.
  static const int stepsSeconds = 3600;

  /// Un tratto in costruzione: 15 minuti.
  static const int constructionSeconds = 900;

  /// Un cordolo oltre i limiti: 5 minuti ciascuno.
  static const int kerbSeconds = 300;

  /// Salita o discesa ripida: 10 secondi per metro (40 m costano quasi 7
  /// minuti). La fatica normale della pendenza è già in Tobler.
  static const int steepSecondsPerMeter = 10;

  /// Fondo sconnesso: 1 secondo per metro, più o meno il doppio del tempo.
  static const int roughSecondsPerMeter = 1;

  /// Traffico: 45 secondi per ogni punto su una strada trafficata. Con i
  /// punti massimi che si chiedono (18) resta sotto un tratto in
  /// costruzione.
  static const int trafficSecondsPerPoint = 45;

  /// Dati parziali (Valhalla): 1 minuto per chilometro a piedi, così a
  /// parità di tutto vince un percorso con i dati completi.
  static const int partialDataSecondsPerKm = 60;

  /// Sotto questo punteggio il tratto peggiore è un problema (N°64): il
  /// percorso scende in classifica. È anche il confine tra giallo e rosso.
  static const int worstThreshold = 30;

  /// Penalità per un tratto peggiore sotto [worstThreshold]: 10 minuti.
  static const int worstBelowThresholdSeconds = 600;

  /// Una fascia: dati non verificati (+2) e oltre i limiti (+1) valgono
  /// tante fasce, più di qualunque somma di penalità (limitata a
  /// [tierSeconds] - 1). Un percorso non verificato non passa mai davanti a
  /// uno verificato, uno oltre i limiti mai davanti a uno entro i limiti.
  static const int tierSeconds = 100000;

  // --- Punteggi dei pezzi (0-100) -------------------------------------------

  /// Pendenza entro i limiti, per classe 0..5 (valore assoluto).
  static const List<int> slopeScore = [100, 95, 80, 65, 50, 35];

  /// Pendenza oltre i limiti della persona.
  static const int overLimitSlopeScore = 20;

  /// Fondo sconnesso (ghiaia, ciottoli, sterrato…).
  static const int roughScore = 60;

  /// Gradini o scale: impraticabili in sedia a rotelle.
  static const int stepsScore = 0;

  /// Tratto in costruzione.
  static const int constructionScore = 20;

  /// Cordolo oltre i limiti.
  static const int kerbScore = 10;

  /// Ostacolo che l'utente non può superare.
  static const int blockingScore = 0;

  /// Ostacolo che rallenta.
  static const int slowsScore = 50;

  /// Ostacolo da sapere.
  static const int informsScore = 90;

  /// Metri contati per un cordolo o un ostacolo senza posizione.
  static const double unpositionedMeters = 20;

  /// Da qui in su un tratto è buono (verde) per la linea colorata del punto
  /// 14; tra [worstThreshold] e questo è giallo, sotto è rosso.
  static const int goodScore = 70;
}
