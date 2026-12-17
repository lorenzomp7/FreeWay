import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/route_option.dart';
import '../models/transit.dart';
import '../services/along_route_service.dart';
import '../services/data_coverage.dart' show coverageText;
import '../services/map_announcements.dart' show metersFromStartText;
import '../services/open_link.dart';
import '../services/opening_hours.dart' show formatClock;
import '../services/route_cost.dart';
import '../services/route_cost_tuning.dart';
import '../services/route_explain.dart'
    show
        DetourExplanation,
        ElevationSummary,
        detourExplanation,
        elevationSummary;
import '../services/route_warnings.dart'
    show WarningPlace, warningPlaces;
import '../services/transit_service.dart' show TransitService;
import '../theme/app_theme.dart';
import '../theme/motion.dart';

/// Avviso quando nessun percorso rispetta le opzioni scelte.
const String kIgnoredPreferencesText =
    'Nessun percorso rispetta tutte le tue opzioni: questo non ne tiene conto.';

/// A piedi con «Evita scale», quando non c'è un percorso senza scale.
const String kStepsNotAvoidedText =
    'Non c\'è un percorso senza scale: questo potrebbe averne.';

/// Pannello in basso con i percorsi trovati e il pulsante "Avvia navigazione".
class RouteOptionsSheet extends StatelessWidget {
  const RouteOptionsSheet({
    super.key,
    required this.routes,
    required this.selectedIndex,
    required this.onSelect,
    required this.onStart,
    required this.onClose,
    this.onSearchAlong,
    this.alongCounts = const {},
    this.alongLoading = const {},
    this.stops = const [],
    this.onRemoveStop,
    this.weatherWarning,
    this.onSaveOffline,
    this.offlineProgress,
    this.isSavedOffline = false,
    this.onOpenPreferences,
    this.preferencesSummary,
    this.onShowSteps,
    this.onShowWorstStretch,
    this.arrivalWarning,
    this.now,
    this.ignoredPreferencesText = kIgnoredPreferencesText,
    this.recentChecks,
  });

  final List<RouteOption> routes;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onStart;
  final VoidCallback onClose;

  /// Cerca lungo il percorso (bagni, panchine, fontanelle), come "Search
  /// along route" di Google Maps.
  final ValueChanged<AlongRouteCategory>? onSearchAlong;

  /// Risultati per categoria già cercata.
  final Map<AlongRouteCategory, int> alongCounts;
  final Set<AlongRouteCategory> alongLoading;

  /// Tappe intermedie, in ordine ("Add stop").
  final List<String> stops;
  final ValueChanged<int>? onRemoveStop;

  /// Avviso meteo sul percorso (pioggia, neve, ghiaccio, caldo).
  final String? weatherWarning;

  /// "Salva per l'uso senza rete", come "Download offline map".
  final VoidCallback? onSaveOffline;

  /// Avanzamento del salvataggio (fatte, totali), `null` se fermo.
  final (int, int)? offlineProgress;
  final bool isSavedOffline;

  /// "Opzioni del percorso" (pendenza, cordoli, fondo, velocità).
  final VoidCallback? onOpenPreferences;

  /// Riassunto delle opzioni diverse da quelle predefinite, o `null`.
  final String? preferencesSummary;

  /// "Elenco indicazioni" del percorso scelto.
  final VoidCallback? onShowSteps;

  /// Centra la mappa sul tratto peggiore del percorso scelto.
  final VoidCallback? onShowWorstStretch;

  /// "Potrebbe essere chiuso quando arrivi", secondo gli orari della
  /// destinazione.
  final String? arrivalWarning;

  /// Ora di partenza per gli orari di arrivo; di solito adesso.
  final DateTime? now;

  /// Avviso sotto le schede quando il percorso scelto non rispetta le
  /// opzioni ([RouteOption.ignoresPreferences]).
  final String ignoredPreferencesText;

  /// Segnalazioni e conferme degli ultimi 30 giorni entro 30 m dal percorso
  /// scelto, per la riga «Dati sul fondo per il … · … controlli recenti»;
  /// `null` se non ancora calcolati (si legge «nessun controllo recente»).
  final int? recentChecks;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final title = routes.length == 1
        ? '1 percorso disponibile'
        : '${routes.length} percorsi disponibili';
    final selected = selectedIndex < routes.length
        ? routes[selectedIndex]
        : null;
    // Con i mezzi pubblici niente punteggio né costo.
    final scored = selected != null && !selected.usesTransit ? selected : null;
    final accessibility = scored?.accessibility;
    final showWorst = accessibility != null && accessibility.worst < 100;
    // A piedi (livello dei dati non classificato) i percorsi sono in ordine
    // di tempo: non c'è un costo da spiegare.
    final explanation = scored == null || scored.dataLevel == null
        ? null
        : costExplanation(scored, routes);
    // Il consigliato confrontato col più corto: in aggiunta alla riga dei
    // minuti in più, che lo confronta col più veloce.
    final detour = scored == null ? null : detourExplanation(scored, routes);
    // Il profilo altimetrico solo con le quote di OpenRouteService.
    final elevation = scored == null
        ? null
        : elevationSummary(scored.elevations, scored.points);
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.border)),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: softShadow(colors),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(top: 8),
              decoration: BoxDecoration(
                color: colors.borderStrong,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (preferencesSummary != null)
                          Text(
                            preferencesSummary!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.textSecondary),
                          ),
                      ],
                    ),
                  ),
                  if (onOpenPreferences != null) ...[
                    IconButton(
                      tooltip: 'Opzioni del percorso',
                      icon: const Icon(Icons.tune_rounded, size: 20),
                      onPressed: onOpenPreferences,
                      style: IconButton.styleFrom(
                        backgroundColor: colors.surfaceMuted,
                        foregroundColor: colors.textSecondary,
                        fixedSize: const Size(34, 34),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  IconButton(
                    tooltip: 'Chiudi',
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: onClose,
                    style: IconButton.styleFrom(
                      backgroundColor: colors.surfaceMuted,
                      foregroundColor: colors.textSecondary,
                      fixedSize: const Size(34, 34),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 150,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                itemCount: routes.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) => RouteCard(
                  route: routes[index],
                  isSelected: index == selectedIndex,
                  onTap: () => onSelect(index),
                  departure: now ?? DateTime.now(),
                ),
              ),
            ),
            if (selectedIndex < routes.length && routes[selectedIndex].usesCar)
              CarParkingInfo(route: routes[selectedIndex]),
            if (selectedIndex < routes.length &&
                routes[selectedIndex].usesTransit)
              TransitInfo(route: routes[selectedIndex]),
            if (selectedIndex < routes.length &&
                routes[selectedIndex].dataLevel == RouteDataLevel.unverified)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 2),
                child: Semantics(
                  liveRegion: true,
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 16,
                        color: colors.warning,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Percorso a piedi non controllato per la sedia a '
                          'rotelle: possibili gradini',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.warning),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (selectedIndex < routes.length &&
                routes[selectedIndex].ignoresPreferences)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 2),
                child: Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 16,
                      color: colors.warning,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        ignoredPreferencesText,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: colors.warning),
                      ),
                    ),
                  ],
                ),
              ),
            if (arrivalWarning != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 2),
                child: Semantics(
                  liveRegion: true,
                  child: Row(
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 16,
                        color: colors.warning,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          arrivalWarning!,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.warning),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (explanation != null) CostExplanationNote(text: explanation),
            if (detour != null) DetourBox(detour: detour),
            if (selectedIndex < routes.length &&
                routes[selectedIndex].warnings.isNotEmpty)
              RouteWarningsList(warnings: routes[selectedIndex].warnings),
            if (elevation != null) ElevationProfile(summary: elevation),
            if (selectedIndex < routes.length &&
                routes[selectedIndex].dataLevel != null)
              _DataSourceNote(route: routes[selectedIndex]),
            if (selectedIndex < routes.length &&
                routes[selectedIndex].dataCoverage != null)
              CoverageNote(
                text: coverageText(
                  routes[selectedIndex].dataCoverage!,
                  recentChecks ?? 0,
                ),
              ),
            // Come l'avviso delle indicazioni accessibili di Google Maps.
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 13,
                    color: colors.textTertiary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Attenzione: i percorsi possono non riflettere le '
                      'condizioni reali della strada.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 11.5,
                        color: colors.textTertiary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (weatherWarning != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                child: Semantics(
                  liveRegion: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.umbrella_rounded,
                        size: 16,
                        color: colors.warning,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          weatherWarning!,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.warning),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (stops.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (var i = 0; i < stops.length; i++)
                      InputChip(
                        avatar: const Icon(
                          Icons.flag_circle_outlined,
                          size: 18,
                        ),
                        label: Text('Tappa ${i + 1}: ${stops[i]}'),
                        deleteButtonTooltipMessage: 'Togli la tappa',
                        onDeleted: onRemoveStop == null
                            ? null
                            : () => onRemoveStop!(i),
                      ),
                  ],
                ),
              ),
            if (onSearchAlong != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final category in AlongRouteCategory.values)
                        AlongRouteChip(
                          category: category,
                          count: alongCounts[category],
                          isLoading: alongLoading.contains(category),
                          onPressed: () => onSearchAlong!(category),
                        ),
                    ],
                  ),
                ),
              ),
            if (onSaveOffline != null || onShowSteps != null || showWorst)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (accessibility != null && accessibility.worst < 100)
                        WorstStretchChip(
                          accessibility: accessibility,
                          onPressed: onShowWorstStretch,
                        ),
                      if (onShowSteps != null)
                        ActionChip(
                          avatar: const Icon(
                            Icons.format_list_numbered_rounded,
                            size: 18,
                          ),
                          label: const Text('Elenco indicazioni'),
                          onPressed: onShowSteps,
                        ),
                      if (onSaveOffline != null)
                        OfflineRouteChip(
                          progress: offlineProgress,
                          isSaved: isSavedOffline,
                          onPressed: onSaveOffline!,
                        ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onStart,
                  icon: const Icon(Icons.navigation_rounded, size: 20),
                  label: const Text('Avvia navigazione'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ObstacleBadge {
  const _ObstacleBadge(this.color, this.label, this.background, this.icon);

  final Color color;
  final String label;
  final Color background;
  final IconData icon;
}

/// Il testo conta tutti gli ostacoli sul percorso; il colore dipende solo da
/// quelli che non si superano ([RouteOption.blockingCount]).
_ObstacleBadge _obstacleBadge(BuildContext context, RouteOption route) {
  final colors = AppColors.of(context);
  final count = route.obstacleCount;
  final blocking = route.blockingCount;
  if (count == 0 && route.dataLevel == RouteDataLevel.unverified) {
    // Percorso non controllato: nessuna segnalazione non vuol dire via
    // libera, quindi niente verde né spunta.
    return _ObstacleBadge(
      colors.textSecondary,
      'Nessun ostacolo',
      colors.surfaceMuted,
      Icons.info_outline_rounded,
    );
  }
  if (count == 0) {
    return _ObstacleBadge(
      colors.success,
      'Nessun ostacolo',
      colors.successSoft,
      Icons.check_circle_outline_rounded,
    );
  }
  if (blocking == 0) {
    return _ObstacleBadge(
      colors.info,
      count == 1 ? '1 ostacolo superabile' : '$count ostacoli superabili',
      colors.infoSoft,
      Icons.info_outline_rounded,
    );
  }
  final label = '$count ostacol${count == 1 ? 'o' : 'i'}';
  if (blocking <= 2) {
    return _ObstacleBadge(
      colors.warning,
      label,
      colors.warningSoft,
      Icons.warning_amber_rounded,
    );
  }
  return _ObstacleBadge(
    colors.danger,
    label,
    colors.dangerSoft,
    Icons.warning_amber_rounded,
  );
}

class RouteCard extends StatelessWidget {
  const RouteCard({
    super.key,
    required this.route,
    required this.isSelected,
    required this.onTap,
    this.departure,
  });

  final RouteOption route;
  final bool isSelected;
  final VoidCallback onTap;

  /// Con l'ora di partenza la scheda dice anche a che ora si arriva.
  final DateTime? departure;

  /// Spazio minimo per l'etichetta o il chip «Consigliato» (icona,
  /// margini e qualche lettera) accanto all'orario d'arrivo.
  static const double _minLabelWidth = 56;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final badge = _obstacleBadge(context, route);
    final accessibility = route.accessibility;
    final start = departure;
    final leaves = route.departureTime;
    final arrives = route.arrivalTime;
    // Con i mezzi pubblici gli orari veri (comprese le attese); altrimenti
    // si parte adesso.
    final arrival = route.usesTransit && leaves != null && arrives != null
        ? '${formatClock(leaves)}–${formatClock(arrives)}'
        : start == null
        ? null
        : formatClock(start.add(Duration(seconds: route.duration.round())));

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.of(context, AppMotion.quick),
        curve: AppMotion.curve,
        width: 208,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected ? colors.primarySoft : colors.surface,
          border: Border.all(
            color: isSelected ? AppPalette.primary : colors.border,
            width: isSelected ? 1.8 : 1,
          ),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // L'orario d'arrivo tiene la sua larghezza finché lascia almeno
            // [_minLabelWidth] all'etichetta; se no si accorcia con i puntini.
            LayoutBuilder(
              builder: (context, constraints) => Row(
                children: [
                  if (route.isRecommended)
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: RecommendedChip(
                          label: route.label.isNotEmpty
                              ? route.label
                              : 'Consigliato',
                          color: colors.success,
                          background: colors.successSoft,
                          icon: Icons.verified_rounded,
                        ),
                      ),
                    )
                  else
                    Expanded(
                      child: Text(
                        route.label.isNotEmpty
                            ? route.label
                            : 'Percorso ${route.index + 1}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelMedium,
                      ),
                    ),
                  if (arrival != null) ...[
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(
                          0.0,
                          constraints.maxWidth - 6 - _minLabelWidth,
                        ),
                      ),
                      child: Text(
                        route.usesTransit ? arrival : 'Arrivo $arrival',
                        semanticsLabel: route.usesTransit
                            ? 'Parte alle ${formatClock(leaves!)}, arriva alle '
                                  '${formatClock(arrives!)}'
                            : 'Arrivo alle $arrival',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelMedium?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(route.durationText, style: textTheme.headlineSmall),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    route.distanceText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textTertiary,
                    ),
                  ),
                ),
              ],
            ),
            if (route.usesTransit)
              TransitChain(legs: route.transitLegs)
            else if (accessibility == null)
              // Senza dati verificati niente punteggio (e niente barra
              // indeterminata, che si animerebbe all'infinito).
              Semantics(
                label: 'Accessibilità non verificata',
                excludeSemantics: true,
                child: Row(
                  children: [
                    Icon(
                      Icons.help_outline_rounded,
                      color: colors.warning,
                      size: 14,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        'Non verificato',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelMedium?.copyWith(
                          color: colors.warning,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              AccessibilityBar(accessibility: accessibility),
            Row(
              children: [
                Icon(badge.icon, color: badge.color, size: 14),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    badge.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(color: badge.color),
                  ),
                ),
              ],
            ),
            if (route.usesTransit)
              TransitAccessLine(legs: route.transitLegs)
            else if (route.usesCar)
              _ParkingLine(route: route)
            else
              _TerrainLine(route: route),
          ],
        ),
      ),
    );
  }
}

/// Colore di un punteggio di accessibilità: verde da 70, giallo da 30,
/// rosso sotto (le stesse soglie della linea colorata per tratti).
Color accessibilityColor(AppColors colors, int score) {
  if (score >= RouteCostTuning.goodScore) return colors.success;
  if (score >= RouteCostTuning.worstThreshold) return colors.warning;
  return colors.danger;
}

/// Terza riga della scheda: la barra con l'accessibilità media, colorata
/// secondo il tratto peggiore, e «· peggiore N%» se è più basso della
/// media. Il testo in più si accorcia con i puntini invece di uscire.
class AccessibilityBar extends StatelessWidget {
  const AccessibilityBar({super.key, required this.accessibility});

  final RouteAccessibility accessibility;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final average = accessibility.average;
    final worst = accessibility.worst;
    final color = accessibilityColor(colors, worst);
    return Semantics(
      // Il «%» serve anche al controllo nel browser (smoke-browser.sh).
      label: 'Accessibilità media $average%, tratto peggiore $worst%',
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: average / 100,
                  minHeight: 6,
                  backgroundColor: colors.surfaceMuted,
                  valueColor: AlwaysStoppedAnimation(color),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$average%',
              maxLines: 1,
              softWrap: false,
              style: textTheme.labelMedium?.copyWith(color: color),
            ),
            if (worst < average) ...[
              const SizedBox(width: 4),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.max(0.0, constraints.maxWidth / 2),
                ),
                child: Text(
                  '· peggiore $worst%',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Sotto le schede: «Media 96% · Tratto peggiore 0%»; il tocco centra la
/// mappa sul tratto peggiore. Disattivato se il tratto non ha una
/// posizione (un avviso senza indici) o se non c'è [onPressed].
class WorstStretchChip extends StatelessWidget {
  const WorstStretchChip({
    super.key,
    required this.accessibility,
    this.onPressed,
  });

  final RouteAccessibility accessibility;
  final VoidCallback? onPressed;

  /// Il testo per il lettore di schermo, con il motivo e la distanza dalla
  /// partenza.
  static String semanticsLabel(RouteAccessibility accessibility) {
    final stretch = accessibility.stretch;
    final head =
        'Accessibilità media ${accessibility.average}%. Tratto peggiore '
        '${accessibility.worst}%';
    if (stretch == null) {
      final reason = accessibility.reason;
      return reason == null
          ? '$head, posizione non nota'
          : '$head: ${reason.label}, posizione non nota';
    }
    return '$head: ${stretch.reason.label}, a '
        '${metersFromStartText(stretch.along)} dalla partenza. Mostra sulla '
        'mappa';
  }

  @override
  Widget build(BuildContext context) {
    final located = accessibility.stretch != null;
    final enabled = located && onPressed != null;
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: semanticsLabel(accessibility),
      onTap: enabled ? onPressed : null,
      excludeSemantics: true,
      child: ActionChip(
        avatar: const Icon(Icons.center_focus_strong_rounded, size: 18),
        label: Text(
          'Media ${accessibility.average}% · Tratto peggiore '
          '${accessibility.worst}%',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        tooltip: located
            ? 'Mostra sulla mappa il tratto peggiore'
            : 'Posizione del tratto peggiore non nota',
        onPressed: enabled ? onPressed : null,
      ),
    );
  }
}

/// Sotto le schede: perché il percorso scelto è più lento del più veloce,
/// per esempio «+4 min per evitare 2 ostacoli».
class CostExplanationNote extends StatelessWidget {
  const CostExplanationNote({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 4),
      child: Row(
        children: [
          Icon(Icons.alt_route_rounded, size: 13, color: colors.textSecondary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 11.5,
                color: colors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Profilo altimetrico semplice del percorso (da OpenRouteService): un'area
/// da minimo a massimo, senza assi, con sotto «Sale di 24 m · scende di
/// 12 m». Il disegno non si legge: il lettore di schermo ha il testo.
class ElevationProfile extends StatelessWidget {
  const ElevationProfile({super.key, required this.summary});

  final ElevationSummary summary;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
      child: Semantics(
        label: summary.semanticsLabel,
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 48,
              width: double.infinity,
              child: CustomPaint(
                painter: _ElevationPainter(
                  summary.samples,
                  summary.min,
                  summary.max,
                  AppPalette.primary,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              summary.text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 11.5,
                color: colors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ElevationPainter extends CustomPainter {
  _ElevationPainter(this.samples, this.min, this.max, this.color);

  final List<(double, double)> samples;
  final double min;
  final double max;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.length < 2) return;
    final total = samples.last.$1;
    if (total <= 0) return;
    final range = max - min;
    Offset at((double, double) sample) {
      final x = sample.$1 / total * size.width;
      // Con un percorso piatto la linea sta a metà altezza.
      final t = range <= 0 ? 0.5 : (sample.$2 - min) / range;
      return Offset(x, size.height - 4 - t * (size.height - 8));
    }

    final line = Path()..moveTo(at(samples.first).dx, at(samples.first).dy);
    for (final sample in samples.skip(1)) {
      final point = at(sample);
      line.lineTo(point.dx, point.dy);
    }
    final area = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..color = color.withValues(alpha: 0.15)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_ElevationPainter old) =>
      old.samples != samples ||
      old.min != min ||
      old.max != max ||
      old.color != color;
}

/// Il riquadro «Più lungo di 300 m per evitare: gradino in Via Roma, 2 auto
/// sul marciapiede»: perché il percorso consigliato è più lungo del più
/// corto. Il lettore di schermo lo legge come testo, senza annunciarlo da
/// solo quando cambia.
class DetourBox extends StatelessWidget {
  const DetourBox({super.key, required this.detour});

  final DetourExplanation detour;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 4),
      child: Semantics(
        label: detour.text,
        excludeSemantics: true,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: colors.surfaceElevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.straighten_rounded,
                  size: 14,
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  detour.text,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// In auto: quanto resta da fare in sedia a rotelle dopo il parcheggio.
class _ParkingLine extends StatelessWidget {
  const _ParkingLine({required this.route});

  final RouteOption route;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final hasParking = route.parking != null;
    final walk = route.walkDistance;
    final text = hasParking
        ? 'P disabili, poi ${walk >= 1000 ? '${(walk / 1000).toStringAsFixed(1)} km' : '${walk.round()} m'}'
        : 'Nessun posto disabili vicino';
    final color = hasParking ? colors.success : colors.warning;
    return Row(
      children: [
        Icon(Icons.local_parking_rounded, color: color, size: 14),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

/// Sotto le schede, in auto: il parcheggio per disabili scelto o l'avviso
/// che vicino alla destinazione non ce ne sono di segnati.
class CarParkingInfo extends StatelessWidget {
  const CarParkingInfo({super.key, required this.route});

  final RouteOption route;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final parking = route.parking;
    final String text;
    final Color color;
    if (parking == null) {
      text =
          'Su OpenStreetMap non risultano posti per disabili entro 500 m '
          'dalla destinazione: il percorso arriva in auto fino a lì.';
      color = colors.warning;
    } else {
      final minutes = (route.walkDuration / 60).round();
      text =
          '${parking.summary}. Da lì ${route.walkDistance.round()} m '
          '(${minutes < 1 ? 1 : minutes} min) in sedia a rotelle fino '
          'alla destinazione. Ricorda di esporre il contrassegno.';
      color = colors.textSecondary;
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
      child: Semantics(
        liveRegion: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.local_parking_rounded, size: 16, color: color),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                text,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sotto le schede: quale servizio ha calcolato il percorso scelto e quanto
/// sono completi i suoi dati di accessibilità.
class _DataSourceNote extends StatelessWidget {
  const _DataSourceNote({required this.route});

  final RouteOption route;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final level = route.dataLevel;
    if (level == null) return const SizedBox.shrink();
    final name = route.providerName;
    final text = name.isEmpty
        ? 'Dati ${level.label}'
        : 'Calcolato con $name · dati ${level.label}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
      child: Row(
        children: [
          Icon(Icons.dns_outlined, size: 13, color: colors.textTertiary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 11.5,
                color: colors.textTertiary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// «Dati sul fondo per il 45% del tragitto · 3 controlli recenti»: quanto
/// sono completi i dati del percorso scelto.
class CoverageNote extends StatelessWidget {
  const CoverageNote({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
      child: Row(
        children: [
          Icon(Icons.fact_check_outlined, size: 13, color: colors.textTertiary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 11.5,
                color: colors.textTertiary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Riga della scheda con le difficoltà del terreno: la più grave e quante
/// altre ce ne sono.
class _TerrainLine extends StatelessWidget {
  const _TerrainLine({required this.route});

  final RouteOption route;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final warnings = route.warnings;
    if (!route.hasTerrainData && warnings.isEmpty) {
      return Text(
        'Pendenze non disponibili',
        maxLines: 1,
        style: textTheme.bodySmall?.copyWith(color: colors.textTertiary),
      );
    }
    if (warnings.isEmpty) {
      return Row(
        children: [
          Icon(Icons.terrain_rounded, color: colors.success, size: 14),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              'Senza gradini né salite',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(color: colors.success),
            ),
          ),
        ],
      );
    }
    final first = warnings.first;
    final color = first.isHard ? colors.danger : colors.warning;
    final more = warnings.length > 1 ? ' +${warnings.length - 1}' : '';
    return Row(
      children: [
        Icon(routeWarningIcon(first.kind), color: color, size: 14),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            '${first.shortLabel}$more',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

IconData routeWarningIcon(RouteWarningKind kind) {
  switch (kind) {
    case RouteWarningKind.steps:
      return Icons.stairs_rounded;
    case RouteWarningKind.steepUp:
      return Icons.trending_up_rounded;
    case RouteWarningKind.steepDown:
      return Icons.trending_down_rounded;
    case RouteWarningKind.moderateSlope:
      return Icons.show_chart_rounded;
    case RouteWarningKind.roughSurface:
      return Icons.grain_rounded;
    case RouteWarningKind.construction:
      return Icons.construction_rounded;
    case RouteWarningKind.busyRoad:
      return Icons.traffic_rounded;
    case RouteWarningKind.highKerb:
      return Icons.height_rounded;
    case RouteWarningKind.roadIncident:
      return Icons.engineering_rounded;
  }
}

/// Colore di un tipo di avviso sulla mappa (linea del tratto e icona).
Color routeWarningColor(RouteWarningKind kind) {
  switch (kind) {
    case RouteWarningKind.steps:
      return AppPalette.warningSteps;
    case RouteWarningKind.steepUp:
    case RouteWarningKind.steepDown:
      return AppPalette.warningSteep;
    case RouteWarningKind.moderateSlope:
      return AppPalette.warningSlope;
    case RouteWarningKind.roughSurface:
      return AppPalette.warningRough;
    case RouteWarningKind.construction:
    case RouteWarningKind.busyRoad:
      return AppPalette.warningWorks;
    case RouteWarningKind.highKerb:
      return AppPalette.warningKerb;
    case RouteWarningKind.roadIncident:
      return AppPalette.warningIncident;
  }
}

/// L'icona di un avviso a metà del suo tratto sulla mappa: un cerchio bianco
/// con il bordo e l'icona del colore del tipo. Non si tocca; il lettore di
/// schermo legge [label] («Salita ripida a 350 m dalla partenza, …»).
class WarningMapIcon extends StatelessWidget {
  const WarningMapIcon({super.key, required this.kind, required this.label});

  final RouteWarningKind kind;
  final String label;

  @override
  Widget build(BuildContext context) {
    final color = routeWarningColor(kind);
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: IgnorePointer(
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: color, width: 2.5),
            boxShadow: const [
              BoxShadow(color: Color(0x40000000), blurRadius: 3),
            ],
          ),
          child: Icon(routeWarningIcon(kind), size: 16, color: color),
        ),
      ),
    );
  }
}

/// Elenco delle difficoltà del percorso selezionato, come gli avvisi
/// "This route has stairs" di Google Maps.
class RouteWarningsList extends StatelessWidget {
  const RouteWarningsList({super.key, required this.warnings});

  final List<RouteWarning> warnings;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final places = warningPlaces(warnings);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final warning in warnings)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: warning.isHard
                        ? colors.dangerSoft
                        : colors.warningSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        routeWarningIcon(warning.kind),
                        size: 14,
                        color: warning.isHard ? colors.danger : colors.warning,
                      ),
                      const SizedBox(width: 6),
                      // Gli avvisi lunghi («Cordolo da scendere di 4 cm (il
                      // tuo limite è 3 cm)») vanno a capo invece di uscire.
                      Flexible(
                        child: Text(
                          warning.label,
                          style: textTheme.bodySmall?.copyWith(
                            color: warning.isHard
                                ? colors.danger
                                : colors.warning,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (places.isNotEmpty) RouteWarningPlaces(places: places),
        ],
      ),
    );
  }
}

/// Dove sono le difficoltà, una riga per tratto in ordine di distanza dalla
/// partenza: «a 350 m: 40 m di salita al 7–10%». Se sono molte l'elenco
/// scorre, perché la scheda non ha una sua barra di scorrimento.
class RouteWarningPlaces extends StatelessWidget {
  const RouteWarningPlaces({super.key, required this.places});

  final List<WarningPlace> places;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      label: 'Avvisi lungo il percorso, ${places.length}',
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 120),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final place in places)
                  Semantics(
                    label: place.semantics,
                    excludeSemantics: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Icon(
                              routeWarningIcon(place.warning.kind),
                              size: 14,
                              color: routeWarningColor(place.warning.kind),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              place.label,
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class RecommendedChip extends StatelessWidget {
  const RecommendedChip({
    super.key,
    required this.label,
    required this.color,
    required this.background,
    required this.icon,
  });

  final String label;
  final Color color;
  final Color background;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 12),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: color,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

IconData alongRouteIcon(AlongRouteCategory category) => switch (category) {
  AlongRouteCategory.toilets => Icons.wc_rounded,
  AlongRouteCategory.benches => Icons.event_seat_rounded,
  AlongRouteCategory.water => Icons.water_drop_rounded,
};

/// Pulsante di una categoria da cercare lungo il percorso, con il numero di
/// risultati dopo la ricerca.
class AlongRouteChip extends StatelessWidget {
  const AlongRouteChip({
    super.key,
    required this.category,
    required this.count,
    required this.isLoading,
    required this.onPressed,
  });

  final AlongRouteCategory category;

  /// `null` se non ancora cercata.
  final int? count;
  final bool isLoading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = switch (count) {
      null => category.label,
      0 => '${category.label}: nessuna',
      final n => '${category.label}: $n',
    };
    return ActionChip(
      avatar: isLoading
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(alongRouteIcon(category), size: 18),
      label: Text(label),
      tooltip: count == null
          ? 'Cerca ${category.plural} lungo il percorso'
          : count == 0
          ? 'Nessun risultato su OpenStreetMap lungo il percorso'
          : 'Mostrati sulla mappa',
      onPressed: isLoading ? null : onPressed,
    );
  }
}

/// "Salva per l'uso senza rete": salva la mappa del tragitto.
class OfflineRouteChip extends StatelessWidget {
  const OfflineRouteChip({
    super.key,
    required this.progress,
    required this.isSaved,
    required this.onPressed,
  });

  final (int, int)? progress;
  final bool isSaved;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final saving = progress;
    if (saving != null) {
      final (done, total) = saving;
      return ActionChip(
        avatar: const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        label: Text(
          total == 0 ? 'Salvo la mappa…' : 'Salvo la mappa… $done/$total',
        ),
        onPressed: null,
      );
    }
    if (isSaved) {
      return ActionChip(
        avatar: Icon(
          Icons.offline_pin_rounded,
          size: 18,
          color: colors.success,
        ),
        label: const Text('Mappa salvata per l\'uso senza rete'),
        tooltip: 'Salva di nuovo',
        onPressed: onPressed,
      );
    }
    return ActionChip(
      avatar: const Icon(Icons.download_for_offline_outlined, size: 18),
      label: const Text('Salva per l\'uso senza rete'),
      tooltip: 'Salva la mappa del tragitto, nel caso la rete cada',
      onPressed: onPressed,
    );
  }
}


String _minutes(Duration d) {
  final minutes = (d.inSeconds / 60).ceil().clamp(1, 100000);
  return minutes >= 60 ? '${minutes ~/ 60} h ${minutes % 60} min' : '$minutes min';
}

/// Catena dei tratti di un viaggio con i mezzi: "🚶 4 min › 🚌 10 › 🚶 3 min".
class TransitChain extends StatelessWidget {
  const TransitChain({super.key, required this.legs});

  final List<TransitLeg> legs;

  static String describe(List<TransitLeg> legs) => [
    for (final leg in legs)
      leg.isWalk
          ? '${leg.vehicle.emoji} ${_minutes(leg.duration)}'
          : '${leg.vehicle.emoji} ${leg.line.isEmpty ? leg.vehicle.it : leg.line}',
  ].join(' › ');

  static String _spoken(List<TransitLeg> legs) => [
    for (final leg in legs)
      leg.isWalk ? 'a piedi ${_minutes(leg.duration)}' : leg.title,
  ].join(', poi ');

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Text(
      describe(legs),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      semanticsLabel: _spoken(legs),
      style: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(color: colors.textSecondary),
    );
  }
}

/// Riga dell'accessibilità dei mezzi di un viaggio.
class TransitAccessLine extends StatelessWidget {
  const TransitAccessLine({super.key, required this.legs});

  final List<TransitLeg> legs;

  static String label(List<TransitLeg> legs) {
    final bad = legs
        .where((l) => !l.isWalk && l.access == TransitAccess.notAccessible)
        .length;
    if (bad > 0) {
      return bad == 1 ? '1 mezzo non accessibile' : '$bad mezzi non accessibili';
    }
    return switch (overallAccess(legs)) {
      TransitAccess.accessible => 'Mezzi accessibili',
      _ => 'Accessibilità non indicata',
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final access = overallAccess(legs);
    final color = switch (access) {
      TransitAccess.accessible => colors.success,
      TransitAccess.notAccessible => colors.danger,
      TransitAccess.unknown => colors.textTertiary,
    };
    return Row(
      children: [
        Icon(
          access == TransitAccess.notAccessible
              ? Icons.not_accessible_rounded
              : Icons.accessible_rounded,
          color: color,
          size: 14,
        ),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            label(legs),
            semanticsLabel: switch (overallAccess(legs)) {
              TransitAccess.accessible => 'Mezzi accessibili in sedia a rotelle',
              TransitAccess.unknown => 'Accessibilità dei mezzi non indicata',
              TransitAccess.notAccessible => label(legs),
            },
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

/// Sotto le schede: i tratti del viaggio con i mezzi, l'accessibilità di
/// ciascun mezzo e il link alle fonti di Transitous (obbligatorio).
class TransitInfo extends StatelessWidget {
  const TransitInfo({super.key, required this.route});

  final RouteOption route;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final small = textTheme.bodySmall?.copyWith(color: colors.textSecondary);
    final rides = route.transitLegs.where((l) => !l.isWalk).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final leg in rides)
            Semantics(
              container: true,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(leg.vehicle.emoji),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${formatClock(leg.departure)} ${leg.title}'
                        '${leg.headsign.isEmpty ? '' : ' → ${leg.headsign}'}'
                        ' da ${leg.fromName} a ${leg.toName}'
                        '${switch (leg.access) {
                          TransitAccess.accessible => ' · accessibile',
                          TransitAccess.notAccessible => ' · non accessibile',
                          TransitAccess.unknown => '',
                        }}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: small?.copyWith(
                          color: leg.access == TransitAccess.notAccessible
                              ? colors.danger
                              : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Text(
            'I tratti a piedi sono calcolati per la sedia a rotelle ma non '
            'evitano gli ostacoli segnalati.',
            style: small?.copyWith(fontSize: 11.5),
          ),
          if (route.provider == 'here')
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                'Orari: HERE (mezzi e stazioni accessibili in sedia a rotelle)',
                style: small?.copyWith(fontSize: 11.5),
              ),
            )
          else
          Semantics(
            link: true,
            label: 'Orari e percorsi: Transitous e OpenStreetMap, apri le fonti',
            excludeSemantics: true,
            child: InkWell(
              onTap: () => openLink(TransitService.sourcesUrl),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  'Orari: Transitous · © OpenStreetMap · fonti',
                  style: small?.copyWith(
                    fontSize: 11.5,
                    color: AppPalette.primary,
                    decoration: TextDecoration.underline,
                    decorationColor: AppPalette.primary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
