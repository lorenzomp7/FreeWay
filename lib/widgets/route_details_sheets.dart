import 'package:flutter/material.dart';

import '../models/obstacle.dart';
import '../models/route_option.dart';
import '../models/route_preferences.dart';
import '../services/geocoding_service.dart' show formatDistance;
import '../services/instruction_translator.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';

/// "Opzioni del percorso": salita e discesa massime, cordoli, larghezza,
/// fondo, scale a piedi e velocità. Restituisce le nuove scelte, o `null` se
/// si chiude senza salvare.
Future<RoutePreferences?> showRoutePreferencesSheet(
  BuildContext context,
  RoutePreferences current, {
  bool showWheelchairOptions = true,
  bool showWalkingOptions = false,
}) {
  return showModalBottomSheet<RoutePreferences>(
    context: context,
    sheetAnimationStyle: AppMotion.routeStyle(context),
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => RoutePreferencesSheet(
      initial: current,
      showWheelchairOptions: showWheelchairOptions,
      showWalkingOptions: showWalkingOptions,
    ),
  );
}

class RoutePreferencesSheet extends StatefulWidget {
  const RoutePreferencesSheet({
    super.key,
    required this.initial,
    this.showWheelchairOptions = true,
    this.showWalkingOptions = false,
  });

  final RoutePreferences initial;

  /// Pendenze, cordoli, larghezza e fondo valgono solo per il profilo
  /// carrozzina.
  final bool showWheelchairOptions;

  /// "Evita scale" vale solo a piedi.
  final bool showWalkingOptions;

  @override
  State<RoutePreferencesSheet> createState() => _RoutePreferencesSheetState();
}

class _RoutePreferencesSheetState extends State<RoutePreferencesSheet> {
  late RoutePreferences _prefs = widget.initial;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = AppColors.of(context);
    Widget title(String text, String hint) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: textTheme.titleSmall),
          Text(
            hint,
            style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
          ),
        ],
      ),
    );
    // Scelte in righe che vanno a capo: cinque valori non stanno in una
    // riga su un telefono stretto.
    Widget choices<T>({
      required Key key,
      required List<T> values,
      required String Function(T value) label,
      required T selected,
      required ValueChanged<T> onSelected,
    }) => Wrap(
      key: key,
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final value in values)
          ChoiceChip(
            label: Text(label(value)),
            selected: value == selected,
            showCheckmark: false,
            onSelected: (_) => onSelected(value),
          ),
      ],
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Opzioni del percorso', style: textTheme.titleLarge),
            if (widget.showWheelchairOptions) ...[
              title(
                'Salita massima',
                'Le salite più ripide si evitano o vengono segnalate.',
              ),
              choices<MaxIncline>(
                key: const Key('maxUphill'),
                values: MaxIncline.values,
                label: (v) => v.label,
                selected: _prefs.maxUphill,
                onSelected: (v) =>
                    setState(() => _prefs = _prefs.copyWith(maxUphill: v)),
              ),
              title(
                'Discesa massima',
                'Le discese più ripide si evitano o vengono segnalate.',
              ),
              choices<MaxIncline>(
                key: const Key('maxDownhill'),
                values: MaxIncline.values,
                label: (v) => v.label,
                selected: _prefs.maxDownhill,
                onSelected: (v) =>
                    setState(() => _prefs = _prefs.copyWith(maxDownhill: v)),
              ),
              title(
                'Cordolo da salire',
                'Altezza massima che riesci a salire.',
              ),
              choices<MaxKerb>(
                key: const Key('maxKerbUp'),
                values: MaxKerb.values,
                label: (v) => v.label,
                selected: _prefs.maxKerbUp,
                onSelected: (v) =>
                    setState(() => _prefs = _prefs.copyWith(maxKerbUp: v)),
              ),
              title(
                'Cordolo da scendere',
                'Altezza massima che riesci a scendere.',
              ),
              choices<MaxKerb>(
                key: const Key('maxKerbDown'),
                values: MaxKerb.values,
                label: (v) => v.label,
                selected: _prefs.maxKerbDown,
                onSelected: (v) =>
                    setState(() => _prefs = _prefs.copyWith(maxKerbDown: v)),
              ),
              title(
                'Larghezza minima del passaggio',
                'Si evitano i passaggi più stretti, dove la larghezza è nota.',
              ),
              choices<MinWidth>(
                key: const Key('minWidth'),
                values: MinWidth.values,
                label: (v) => v.label,
                selected: _prefs.minWidth,
                onSelected: (v) =>
                    setState(() => _prefs = _prefs.copyWith(minWidth: v)),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Evita ciottoli, ghiaia e sterrato'),
                subtitle: const Text('Il percorso può diventare più lungo.'),
                value: _prefs.avoidRoughSurfaces,
                onChanged: (v) => setState(
                  () => _prefs = _prefs.copyWith(avoidRoughSurfaces: v),
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.block_rounded),
                title: const Text('Ostacoli che non posso superare'),
                subtitle: Text(
                  '${_prefs.blockingTypes.length} '
                  '${_prefs.blockingTypes.length == 1 ? 'tipo' : 'tipi'} '
                  'su ${kObstacleImpact.length}',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  final chosen = await showBlockingTypesSheet(
                    context,
                    _prefs.blockingTypes,
                  );
                  if (chosen == null || !mounted) return;
                  setState(
                    () => _prefs = _prefs.copyWith(blockingTypes: chosen),
                  );
                },
              ),
            ],
            if (widget.showWalkingOptions) ...[
              const SizedBox(height: 8),
              SwitchListTile(
                key: const Key('avoidStepsOnFoot'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Evita scale'),
                subtitle: const Text(
                  'Utile con passeggino, deambulatore o bastone. Il percorso '
                  'può allungarsi.',
                ),
                value: _prefs.avoidStepsOnFoot,
                onChanged: (v) => setState(
                  () => _prefs = _prefs.copyWith(avoidStepsOnFoot: v),
                ),
              ),
            ],
            title(
              'La tua velocità',
              'I tempi di viaggio si adattano al tuo passo.',
            ),
            SegmentedButton<TravelPace>(
              segments: [
                for (final v in TravelPace.values)
                  ButtonSegment(value: v, label: Text(v.label)),
              ],
              selected: {_prefs.pace},
              showSelectedIcon: false,
              onSelectionChanged: (s) =>
                  setState(() => _prefs = _prefs.copyWith(pace: s.first)),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                TextButton(
                  onPressed: () =>
                      setState(() => _prefs = RoutePreferences.defaults),
                  child: const Text('Ripristina'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(_prefs),
                  child: const Text('Applica'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// «Ostacoli che non posso superare»: i tipi di ostacolo che diventano zone
/// da evitare. Restituisce il nuovo elenco, o `null` se si chiude senza
/// confermare.
Future<Set<String>?> showBlockingTypesSheet(
  BuildContext context,
  Set<String> current,
) {
  return showModalBottomSheet<Set<String>>(
    context: context,
    sheetAnimationStyle: AppMotion.routeStyle(context),
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => BlockingTypesSheet(initial: current),
  );
}

class BlockingTypesSheet extends StatefulWidget {
  const BlockingTypesSheet({super.key, required this.initial});

  final Set<String> initial;

  @override
  State<BlockingTypesSheet> createState() => _BlockingTypesSheetState();
}

class _BlockingTypesSheetState extends State<BlockingTypesSheet> {
  late final Set<String> _types = {...widget.initial};

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = AppColors.of(context);
    final screen = MediaQuery.of(context).size;
    final items = <Widget>[];
    for (final entry in obstacleTypesByCategory.entries) {
      items.add(
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 2),
          child: Row(
            children: [
              Icon(
                obstacleCategoryIcons[entry.key] ?? Icons.place_outlined,
                color: colors.textTertiary,
                size: 16,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  entry.key.toUpperCase(),
                  style: textTheme.labelSmall,
                ),
              ),
            ],
          ),
        ),
      );
      for (final type in entry.value) {
        items.add(
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(type),
            value: _types.contains(type),
            onChanged: (checked) => setState(() {
              if (checked ?? false) {
                _types.add(type);
              } else {
                _types.remove(type);
              }
            }),
          ),
        );
      }
    }
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: screen.height * 0.85),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Ostacoli che non posso superare',
                    style: textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Solo questi tipi diventano zone da evitare. Gli altri '
                    'restano sulla mappa e nel conteggio. Se chi segnala dice '
                    "«Blocca il passaggio», l'ostacolo si evita comunque; se "
                    'dice «Si passa, ma rallenta», non si evita anche se il '
                    "tipo è nell'elenco.",
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                children: items,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => setState(() {
                      _types
                        ..clear()
                        ..addAll(kDefaultBlockingTypes);
                    }),
                    child: const Text('Predefiniti'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop({..._types}),
                    child: const Text('Fatto'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Elenco indicazioni", come "Steps" di Google Maps: tutte le svolte del
/// percorso prima di partire.
Future<void> showRouteStepsSheet(
  BuildContext context,
  RouteOption route, {
  String language = 'it',
}) {
  return showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: AppMotion.routeStyle(context),
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.9,
      builder: (context, controller) => RouteStepsList(
        route: route,
        language: language,
        controller: controller,
      ),
    ),
  );
}

class RouteStepsList extends StatelessWidget {
  const RouteStepsList({
    super.key,
    required this.route,
    this.language = 'it',
    this.controller,
  });

  final RouteOption route;
  final String language;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = AppColors.of(context);
    final translator = InstructionTranslator(language);
    final steps = route.steps;
    return ListView.separated(
      controller: controller,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      itemCount: steps.length + 1,
      separatorBuilder: (_, i) =>
          i == 0 ? const SizedBox(height: 8) : Divider(color: colors.border),
      itemBuilder: (context, i) {
        if (i == 0) {
          return Semantics(
            header: true,
            child: Text(
              'Indicazioni · ${route.distanceText}, ${route.durationText}',
              style: textTheme.titleMedium,
            ),
          );
        }
        final step = steps[i - 1];
        var text = translator.translate(step.instruction);
        // Prima di partire "Sei arrivato/a" suona strano: è l'arrivo.
        if (step.maneuverType == 'arrive') {
          text = text
              .replaceFirst('Sei arrivato/a', 'Arrivo')
              .replaceFirst('You have arrived', 'Arrival');
        }
        final isLast = i == steps.length;
        final then = !isLast && step.distance >= 1
            ? 'poi per ${formatDistance(step.distance)}'
            : null;
        return Semantics(
          label:
              'Passo $i di ${steps.length}: $text${then == null ? '' : ', $then'}',
          excludeSemantics: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 32,
                  child: Text(
                    maneuverEmoji(step.maneuverType, step.modifier),
                    style: const TextStyle(fontSize: 20),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(text, style: textTheme.bodyLarge),
                      if (then != null)
                        Text(
                          then,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
