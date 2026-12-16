import 'package:flutter/material.dart';

import '../models/mobility_profile.dart';
import '../models/route_preferences.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import 'search_panel.dart';

/// Scelta dei profili alla prima apertura. Restituisce i profili in ordine di
/// priorità, o `null` se si chiude senza confermare.
Future<List<MobilityProfile>?> showMobilityProfileSheet(
  BuildContext context,
  List<MobilityProfile> initial, {
  RoutePreferences custom = RoutePreferences.defaults,
}) {
  return showModalBottomSheet<List<MobilityProfile>>(
    context: context,
    sheetAnimationStyle: AppMotion.routeStyle(context),
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) =>
        MobilityProfileSheet(initial: initial, custom: custom),
  );
}

class MobilityProfileSheet extends StatefulWidget {
  const MobilityProfileSheet({
    super.key,
    required this.initial,
    this.custom = RoutePreferences.defaults,
  });

  final List<MobilityProfile> initial;

  /// Le «Opzioni» salvate, per i limiti di «Personalizzato».
  final RoutePreferences custom;

  @override
  State<MobilityProfileSheet> createState() => _MobilityProfileSheetState();
}

class _MobilityProfileSheetState extends State<MobilityProfileSheet> {
  late List<MobilityProfile> _profiles = List.of(widget.initial);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Semantics(
                header: true,
                child: Text(
                  'Come ti sposti?',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                'Puoi sceglierne più di uno: il primo ha la priorità. '
                'Lo cambi quando vuoi dalle indicazioni.',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: colors.textSecondary),
              ),
            ),
            MobilityProfileBar(
              selected: _profiles,
              onChanged: (profiles) => setState(() => _profiles = profiles),
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            ),
            MobilityConstraintLine(
              selection: MobilitySelection(_profiles, custom: widget.custom),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(_profiles),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                  child: const Text('Conferma'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
