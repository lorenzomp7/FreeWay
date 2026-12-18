import 'dart:convert';

import 'package:latlong2/latlong.dart';

import '../models/place_accessibility.dart';
import '../models/route_option.dart';
import '../models/transit.dart';
import '../models/travel_mode.dart';
import 'geo_utils.dart';

/// Perché un percorso non si trova.
enum RouteIssueKind {
  startNotFound,
  endNotFound,
  stopNotFound,
  noRoute,
  tooFar,
  noTransit,
  noAccessibleTransit,
}

/// Cosa può fare la persona per risolvere: il pulsante accanto al messaggio.
enum RouteIssueAction { moveStart, nearestEntrance, addStop, walkOnly }

/// Il motivo per cui non c'è un percorso, con il messaggio e il consiglio.
class RouteIssue {
  const RouteIssue(this.kind, {this.limitKm});

  final RouteIssueKind kind;

  /// Solo per [RouteIssueKind.tooFar] dal controllo prima della richiesta.
  final int? limitKm;

  String get message => switch (kind) {
    RouteIssueKind.startNotFound =>
      'La partenza è troppo lontana da una strada o da un marciapiede: non '
          'trovo un percorso da lì. Spostala su un marciapiede vicino.',
    RouteIssueKind.endNotFound =>
      'L\'arrivo è troppo lontano da una strada o da un marciapiede: non '
          'trovo un percorso fino a lì. Mettilo sull\'ingresso.',
    RouteIssueKind.stopNotFound =>
      'Una tappa è troppo lontana da una strada o da un marciapiede: toglila '
          'o spostala.',
    RouteIssueKind.noRoute =>
      'Non c\'è un percorso tra questi punti con le tue opzioni. Prova ad '
          'aggiungere una tappa per passare da un\'altra parte.',
    RouteIssueKind.tooFar =>
      limitKm == null
          ? 'Il tragitto è troppo lungo per calcolare il percorso: scegli un '
                'arrivo più vicino o dividi il viaggio.'
          : 'Il tragitto supera i ${_thousands(limitKm!)} km in linea d\'aria, '
                'il limite per calcolare il percorso: scegli un arrivo più '
                'vicino o dividi il viaggio.',
    RouteIssueKind.noTransit =>
      'Nessun collegamento con i mezzi pubblici trovato. Transitous non '
          'copre ancora tutte le aziende di trasporto (a Brescia per ora solo '
          'i treni).',
    RouteIssueKind.noAccessibleTransit =>
      'Nessun collegamento con mezzi sicuramente accessibili in sedia a '
          'rotelle. Puoi fare tutto il tragitto senza mezzi.',
  };

  RouteIssueAction? get action => switch (kind) {
    RouteIssueKind.startNotFound => RouteIssueAction.moveStart,
    RouteIssueKind.endNotFound => RouteIssueAction.nearestEntrance,
    RouteIssueKind.noRoute => RouteIssueAction.addStop,
    RouteIssueKind.noTransit ||
    RouteIssueKind.noAccessibleTransit => RouteIssueAction.walkOnly,
    _ => null,
  };

  String? get actionLabel => switch (action) {
    RouteIssueAction.moveStart => 'Sposta la partenza',
    RouteIssueAction.nearestEntrance => 'Usa l\'ingresso più vicino',
    RouteIssueAction.addStop => 'Aggiungi una tappa',
    RouteIssueAction.walkOnly => 'Solo a piedi',
    null => null,
  };
}

/// Migliaia con il punto: 6000 → «6.000».
String _thousands(int value) {
  final digits = value.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write('.');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

/// Errore di calcolo con il motivo per la persona.
class RouteIssueException implements Exception {
  const RouteIssueException(this.issue);

  final RouteIssue issue;

  @override
  String toString() => 'Nessun percorso trovato';
}

/// Motivo da una risposta di errore di OpenRouteService; `null` se non è un
/// motivo da mostrare (quota, errori del server, richiesta rifiutata…).
RouteIssue? orsIssue(
  int statusCode,
  String body, {
  required int waypointCount,
}) {
  Object? code;
  var message = '';
  try {
    final data = jsonDecode(body);
    final error = data is Map ? data['error'] : null;
    if (error is Map) {
      code = error['code'];
      message = '${error['message'] ?? ''}';
    }
  } catch (_) {
    // Corpo vuoto o non JSON: vale solo lo stato.
  }
  if (code == null) {
    return statusCode == 404
        ? const RouteIssue(RouteIssueKind.noRoute)
        : null;
  }
  switch (code) {
    case 2010:
      final indexes = {
        for (final m in RegExp(r'coordinate (\d+)').allMatches(message))
          int.parse(m.group(1)!),
      };
      if (indexes.contains(0)) {
        return const RouteIssue(RouteIssueKind.startNotFound);
      }
      if (indexes.contains(waypointCount - 1)) {
        return const RouteIssue(RouteIssueKind.endNotFound);
      }
      if (indexes.isNotEmpty) {
        return const RouteIssue(RouteIssueKind.stopNotFound);
      }
      return waypointCount <= 2
          ? const RouteIssue(RouteIssueKind.startNotFound)
          : const RouteIssue(RouteIssueKind.noRoute);
    case 2009:
      return const RouteIssue(RouteIssueKind.noRoute);
    case 2004:
      return const RouteIssue(RouteIssueKind.tooFar);
    default:
      return null;
  }
}

/// Somma delle distanze in linea d'aria tra le tappe, in metri.
double crowFlyMeters(List<LatLng> waypoints) {
  var total = 0.0;
  for (var i = 1; i < waypoints.length; i++) {
    total += haversineDistance(waypoints[i - 1], waypoints[i]);
  }
  return total;
}

/// Limite di OpenRouteService in km: in sedia a rotelle (con le restrizioni
/// del profilo) 300, a piedi 6.000.
int orsLimitKm(TravelMode mode) => mode == TravelMode.wheelchair ? 300 : 6000;

/// Mezzi pubblici: [RouteIssueKind.noTransit] se non c'è nessun viaggio,
/// [RouteIssueKind.noAccessibleTransit] se nessuno è sicuramente accessibile,
/// altrimenti `null`.
RouteIssue? transitIssue(List<RouteOption> routes) {
  if (routes.isEmpty) return const RouteIssue(RouteIssueKind.noTransit);
  final anyAccessible = routes.any(
    (r) => overallAccess(r.transitLegs) == TransitAccess.accessible,
  );
  return anyAccessible
      ? null
      : const RouteIssue(RouteIssueKind.noAccessibleTransit);
}

/// L'ingresso più vicino a [point], esclusi quelli segnati non accessibili;
/// `null` se non ce n'è nessuno.
PlaceEntrance? nearestEntrance(List<PlaceEntrance> entrances, LatLng point) {
  PlaceEntrance? best;
  var bestDistance = double.infinity;
  for (final entrance in entrances) {
    if (entrance.isNotAccessible) continue;
    final distance = haversineDistance(entrance.position, point);
    if (distance < bestDistance) {
      best = entrance;
      bestDistance = distance;
    }
  }
  return best;
}

/// Cosa fa il pulsante di [issue]; `null` se non c'è niente da proporre
/// (nessuna azione, nessun ingresso, tappa non aggiungibile).
void Function()? issueActionCallback(
  RouteIssue issue, {
  required LatLng? end,
  required List<PlaceEntrance> entrances,
  required bool canAddStop,
  required void Function() moveStart,
  required void Function(PlaceEntrance entrance) chooseEntrance,
  required void Function() addStop,
  required void Function(TravelMode mode) setMode,
}) {
  switch (issue.action) {
    case RouteIssueAction.moveStart:
      return moveStart;
    case RouteIssueAction.nearestEntrance:
      if (end == null) return null;
      final entrance = nearestEntrance(entrances, end);
      return entrance == null ? null : () => chooseEntrance(entrance);
    case RouteIssueAction.addStop:
      return canAddStop ? addStop : null;
    // Tutto il tragitto senza mezzi, con i vincoli della sedia a rotelle.
    case RouteIssueAction.walkOnly:
      return () => setMode(TravelMode.wheelchair);
    case null:
      return null;
  }
}
