/// Domande Sì / No / Non so su un luogo e sintesi verde / giallo / rosso.
///
/// Le domande sono scritte in modo che «Sì» voglia dire «va bene» e «No»
/// «c'è un problema»; «Non so» non si salva. Gli id devono coincidere con
/// `questionIds()` in `firestore.rules` (lo verifica un test).
library;

/// Le 5 parti in cui si divide un luogo (come in Kimap).
enum PlacePart {
  esterno('Esterno'),
  ingresso('Ingresso'),
  interni('Interni'),
  sensoriale('Sensoriale'),
  bagno('Bagno');

  const PlacePart(this.label);

  final String label;
}

/// Una domanda sul luogo e i tipi di luogo (`PlaceKind.name`) a cui vale.
class PlaceQuestion {
  const PlaceQuestion(this.id, this.text, this.part, this.kinds);

  /// Chiave salvata su Firestore.
  final String id;
  final String text;
  final PlacePart part;
  final Set<String> kinds;
}

const _health = 'health';
const _food = 'food';
const _shop = 'shop';
const _poi = 'poi';
const _address = 'address';
const _transit = 'transit';

/// Tutte le domande; per un tipo di luogo vedi [questionsFor].
const List<PlaceQuestion> placeQuestions = [
  PlaceQuestion(
    'parcheggio',
    "C'è un parcheggio riservato ai disabili vicino?",
    PlacePart.esterno,
    {_health, _food, _shop, _poi, _address},
  ),
  PlaceQuestion(
    'fermata_raggiungibile',
    'La fermata si raggiunge senza gradini?',
    PlacePart.esterno,
    {_transit},
  ),
  PlaceQuestion(
    'ingresso_gradini',
    'Si entra senza gradini?',
    PlacePart.ingresso,
    {_health, _food, _shop, _poi, _address},
  ),
  PlaceQuestion(
    'porta_80',
    "La porta d'ingresso è larga almeno 80 cm?",
    PlacePart.ingresso,
    {_shop, _poi, _address},
  ),
  PlaceQuestion(
    'interni_gradini',
    'Gli ambienti principali si raggiungono senza gradini?',
    PlacePart.interni,
    {_poi, _address},
  ),
  PlaceQuestion(
    'tavoli',
    'Ci sono tavoli raggiungibili senza gradini?',
    PlacePart.interni,
    {_food},
  ),
  PlaceQuestion(
    'corsie',
    'Si gira tra gli scaffali in sedia a rotelle?',
    PlacePart.interni,
    {_shop},
  ),
  PlaceQuestion(
    'ambulatori',
    "Sala d'attesa e ambulatori si raggiungono senza gradini o con "
        "l'ascensore?",
    PlacePart.interni,
    {_health},
  ),
  PlaceQuestion(
    'binari',
    'Ci sono rampe o ascensori funzionanti per arrivare ai mezzi?',
    PlacePart.interni,
    {_transit},
  ),
  PlaceQuestion(
    'rumore',
    'Si riesce a parlare senza alzare la voce?',
    PlacePart.sensoriale,
    {_food},
  ),
  PlaceQuestion(
    'chiamata',
    'Il turno viene chiamato sia a voce sia su uno schermo?',
    PlacePart.sensoriale,
    {_health},
  ),
  PlaceQuestion(
    'annunci',
    'Gli arrivi sono annunciati sia a voce sia su uno schermo?',
    PlacePart.sensoriale,
    {_transit},
  ),
  PlaceQuestion(
    'bagno',
    'C\'è un bagno accessibile in sedia a rotelle?',
    PlacePart.bagno,
    {_health, _food, _poi, _address},
  ),
];

/// Le domande per un tipo di luogo (`transit`, `health`, `food`, `shop`,
/// `poi`, `address`); vuoto per città e vie.
List<PlaceQuestion> questionsFor(String kind) => [
  for (final q in placeQuestions)
    if (q.kinds.contains(kind)) q,
];

/// Stato di una parte del luogo secondo le risposte.
enum PartStatus {
  /// Nessuna risposta: la parte non conta.
  none,
  ok,
  problem,
}

enum SummaryColor { verde, giallo, rosso, grigio }

/// Stato di ogni parte. Per domanda vince la maggioranza (la parità con
/// almeno un «No» è un problema); una parte ha un problema se almeno una
/// sua domanda lo ha.
Map<PlacePart, PartStatus> partStatuses(
  Iterable<Map<String, String>> answersPerUser,
) {
  final yes = <String, int>{}, no = <String, int>{};
  for (final answers in answersPerUser) {
    answers.forEach((id, value) {
      if (value == 'si') yes[id] = (yes[id] ?? 0) + 1;
      if (value == 'no') no[id] = (no[id] ?? 0) + 1;
    });
  }
  final result = {for (final p in PlacePart.values) p: PartStatus.none};
  for (final q in placeQuestions) {
    final y = yes[q.id] ?? 0, n = no[q.id] ?? 0;
    if (y == 0 && n == 0) continue;
    if (n >= y) {
      result[q.part] = PartStatus.problem;
    } else if (result[q.part] == PartStatus.none) {
      result[q.part] = PartStatus.ok;
    }
  }
  return result;
}

/// Verde se tutte le parti con risposta vanno bene; giallo se le parti
/// buone sono almeno quante quelle con problemi; rosso altrimenti; grigio
/// senza risposte (regola di Kimap, parti senza risposta escluse).
SummaryColor colorFor(Map<PlacePart, PartStatus> parts) {
  final ok = parts.values.where((s) => s == PartStatus.ok).length;
  final problems = parts.values.where((s) => s == PartStatus.problem).length;
  if (ok + problems == 0) return SummaryColor.grigio;
  if (problems == 0) return SummaryColor.verde;
  return ok >= problems ? SummaryColor.giallo : SummaryColor.rosso;
}

/// Sintesi delle risposte degli utenti su un luogo, separata dal tag OSM.
class PlaceAnswersSummary {
  const PlaceAnswersSummary({
    required this.users,
    required this.color,
    required this.problems,
    required this.parts,
  });

  /// Costruita dalle risposte di ogni utente (id domanda -> `si` / `no`);
  /// ignora domande sconosciute e valori diversi da `si` e `no`.
  factory PlaceAnswersSummary.of(Iterable<Map<String, String>> answersPerUser) {
    final ids = {for (final q in placeQuestions) q.id};
    final valid = <Map<String, String>>[];
    for (final answers in answersPerUser) {
      final clean = {
        for (final e in answers.entries)
          if (ids.contains(e.key) && (e.value == 'si' || e.value == 'no'))
            e.key: e.value,
      };
      if (clean.isNotEmpty) valid.add(clean);
    }
    final parts = partStatuses(valid);
    return PlaceAnswersSummary(
      users: valid.length,
      color: colorFor(parts),
      problems: [
        for (final p in PlacePart.values)
          if (parts[p] == PartStatus.problem) p,
      ],
      parts: parts,
    );
  }

  /// Utenti con almeno una risposta.
  final int users;
  final SummaryColor color;

  /// Parti con problemi, nell'ordine di [PlacePart].
  final List<PlacePart> problems;
  final Map<PlacePart, PartStatus> parts;

  /// Riga per la scheda, per esempio «Proposta: in parte accessibile ·
  /// secondo 4 utenti · problemi: ingresso, bagno».
  String get label {
    if (color == SummaryColor.grigio) {
      return 'Nessuna risposta degli utenti su questo luogo';
    }
    final verdict = switch (color) {
      SummaryColor.verde => 'accessibile',
      SummaryColor.giallo => 'in parte accessibile',
      _ => 'non accessibile',
    };
    final who = users == 1 ? '1 utente' : '$users utenti';
    final list = problems.isEmpty
        ? ''
        : ' · problemi: ${problems.map((p) => p.label.toLowerCase()).join(', ')}';
    return 'Proposta: $verdict · secondo $who$list';
  }
}
