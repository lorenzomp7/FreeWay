import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/motion.dart';

/// «Accessibilità della mappa»: frecce sulla mappa e lettore di schermo. Le
/// scelte si applicano subito.
Future<void> showMapAccessibilitySheet(
  BuildContext context, {
  required bool arrows,
  required bool screenReader,
  required ValueChanged<bool> onArrowsChanged,
  required ValueChanged<bool> onScreenReaderChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: AppMotion.routeStyle(context),
    backgroundColor: AppColors.of(context).surface,
    showDragHandle: true,
    builder: (context) => MapAccessibilitySheet(
      arrows: arrows,
      screenReader: screenReader,
      onArrowsChanged: onArrowsChanged,
      onScreenReaderChanged: onScreenReaderChanged,
    ),
  );
}

class MapAccessibilitySheet extends StatefulWidget {
  const MapAccessibilitySheet({
    super.key,
    required this.arrows,
    required this.screenReader,
    required this.onArrowsChanged,
    required this.onScreenReaderChanged,
  });

  final bool arrows;
  final bool screenReader;
  final ValueChanged<bool> onArrowsChanged;
  final ValueChanged<bool> onScreenReaderChanged;

  @override
  State<MapAccessibilitySheet> createState() => _MapAccessibilitySheetState();
}

class _MapAccessibilitySheetState extends State<MapAccessibilitySheet> {
  late bool _arrows = widget.arrows;
  late bool _screenReader = widget.screenReader;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Semantics(
                header: true,
                child: Text(
                  'Accessibilità della mappa',
                  style: textTheme.titleMedium,
                ),
              ),
            ),
            SwitchListTile(
              value: _arrows,
              title: const Text('Frecce sulla mappa'),
              subtitle: const Text(
                'Sposta la mappa a nord, sud, est e ovest senza trascinarla. '
                'Su Android e iPhone compaiono da sole con il lettore di '
                'schermo.',
              ),
              onChanged: (value) {
                setState(() => _arrows = value);
                widget.onArrowsChanged(value);
              },
            ),
            SwitchListTile(
              value: _screenReader,
              title: const Text('Uso un lettore di schermo'),
              subtitle: const Text(
                'Annuncia il nome della via quando la mappa si ferma e mostra '
                'le frecce.',
              ),
              onChanged: (value) {
                setState(() => _screenReader = value);
                widget.onScreenReaderChanged(value);
              },
            ),
          ],
        ),
      ),
    );
  }
}
