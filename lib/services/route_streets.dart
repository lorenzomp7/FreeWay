import '../models/route_option.dart';

/// Una via lungo un percorso: nome, metri totali e posizione della prima
/// comparsa (per rimetterle nell'ordine di percorrenza).
class StreetStretch {
  const StreetStretch(this.name, this.meters, this.order);

  final String name;
  final double meters;
  final int order;
}

String _key(String name) => name.trim().toLowerCase();

bool _hasName(String name) {
  final key = _key(name);
  return key.isNotEmpty && key != '-';
}

/// Vie con nome di [route] (algoritmo Route4U): ignora i nomi vuoti e «-»
/// (gli attraversamenti in OSM non hanno nome) e somma i metri di tutte le
/// comparse della stessa via, anche non consecutive (la via più lunga è
/// quella con più metri in totale); tiene le [keep] più lunghe e le rimette
/// nell'ordine della prima comparsa.
List<StreetStretch> mainStreets(RouteOption route, {int keep = 4}) {
  final names = <String, String>{};
  final meters = <String, double>{};
  final order = <String, int>{};
  for (final step in route.steps) {
    if (!_hasName(step.streetName)) continue;
    final key = _key(step.streetName);
    names.putIfAbsent(key, () => step.streetName.trim());
    meters[key] = (meters[key] ?? 0) + step.distance;
    order.putIfAbsent(key, () => order.length);
  }
  final streets = [
    for (final key in names.keys)
      StreetStretch(names[key]!, meters[key]!, order[key]!),
  ];
  streets.sort((a, b) {
    final byMeters = b.meters.compareTo(a.meters);
    return byMeters != 0 ? byMeters : a.order.compareTo(b.order);
  });
  final longest = streets.take(keep).toList()
    ..sort((a, b) => a.order.compareTo(b.order));
  return longest;
}

/// «via X» o «via X e Y» per la scheda di [route] tra le opzioni [all]:
/// tra le vie di [mainStreets], quelle che non compaiono (con qualsiasi
/// lunghezza) nei passi delle altre opzioni; X è la più lunga, Y la
/// seconda se c'è; in ordine di percorrenza. `null` con i mezzi pubblici o
/// se nessuna via è solo di questo percorso.
///
/// «Via Roma» diventa «via Roma»; un nome senza «Via» prende il prefisso
/// («via Corso Italia»); la seconda via si scrive «e via Milano» o
/// «e Piazza Duomo».
String? routeViaText(RouteOption route, List<RouteOption> all) {
  if (route.usesTransit) return null;
  final others = <String>{
    for (final other in all)
      if (!identical(other, route))
        for (final step in other.steps)
          if (_hasName(step.streetName)) _key(step.streetName),
  };
  final own = [
    for (final street in mainStreets(route))
      if (!others.contains(_key(street.name))) street,
  ];
  if (own.isEmpty) return null;
  final byLength = [...own]
    ..sort((a, b) {
      final byMeters = b.meters.compareTo(a.meters);
      return byMeters != 0 ? byMeters : a.order.compareTo(b.order);
    });
  final chosen = byLength.take(2).toList()
    ..sort((a, b) => a.order.compareTo(b.order));
  final first = _firstPart(chosen.first.name);
  if (chosen.length == 1) return first;
  return '$first e ${_secondPart(chosen.last.name)}';
}

final RegExp _viaPrefix = RegExp(r'^via\s+', caseSensitive: false);

String _firstPart(String name) => _viaPrefix.hasMatch(name)
    ? 'via ${name.replaceFirst(_viaPrefix, '')}'
    : 'via $name';

String _secondPart(String name) => _viaPrefix.hasMatch(name)
    ? 'via ${name.replaceFirst(_viaPrefix, '')}'
    : name;
