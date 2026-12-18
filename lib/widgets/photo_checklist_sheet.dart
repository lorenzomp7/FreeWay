import 'package:flutter/material.dart';

import '../services/photo_checklist.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// Scheda «Prima di caricare una foto»: tre conferme da spuntare. Si chiude
/// con le conferme date (`Set<PhotoCheck>`), o con `null` se si annulla.
class PhotoChecklistSheet extends StatefulWidget {
  const PhotoChecklistSheet({
    super.key,
    this.initial = const {},
    this.confirmLabel = 'Continua',
    this.requireAll = true,
  });

  /// Spunte già messe.
  final Set<PhotoCheck> initial;
  final String confirmLabel;

  /// Il pulsante resta spento finché non sono spuntate tutte e tre.
  final bool requireAll;

  @override
  State<PhotoChecklistSheet> createState() => _PhotoChecklistSheetState();
}

class _PhotoChecklistSheetState extends State<PhotoChecklistSheet> {
  late final Set<PhotoCheck> _checked = {...widget.initial};

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final canConfirm = !widget.requireAll || checklistComplete(_checked);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Center(child: DragHandle()),
        const SheetHeader(
          title: 'Prima di caricare una foto',
          subtitle: 'Conferma queste tre cose.',
          icon: Icons.photo_camera_outlined,
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Semantics(
              container: true,
              label: 'Tre conferme per la foto',
              child: Column(
                children: [
                  for (final check in PhotoCheck.values)
                    CheckboxListTile(
                      value: _checked.contains(check),
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(check.label),
                      onChanged: (value) => setState(() {
                        if (value == true) {
                          _checked.add(check);
                        } else {
                          _checked.remove(check);
                        }
                      }),
                    ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'La scelta si ricorda su questo dispositivo.',
              style: textTheme.bodySmall?.copyWith(color: colors.textTertiary),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border(top: BorderSide(color: colors.border)),
          ),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Annulla'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: canConfirm
                      ? () => Navigator.of(context).pop({..._checked})
                      : null,
                  child: Text(widget.confirmLabel),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Apre la scheda; restituisce le conferme date, o `null` se si annulla.
Future<Set<PhotoCheck>?> showPhotoChecklistSheet(
  BuildContext context, {
  Set<PhotoCheck> initial = const {},
  String confirmLabel = 'Continua',
  bool requireAll = true,
}) => showAppBottomSheet<Set<PhotoCheck>>(
  context,
  (_) => PhotoChecklistSheet(
    initial: initial,
    confirmLabel: confirmLabel,
    requireAll: requireAll,
  ),
);

/// Da chiamare prima di aprire fotocamera o galleria: `true` se si può. Se le
/// tre conferme sono già state date su questo dispositivo passa subito;
/// altrimenti mostra la scheda e, con «Continua», ricorda la scelta.
Future<bool> photoChecklistGate(
  BuildContext context, {
  PhotoChecklistPrefs? prefs,
}) async {
  final memory = prefs ?? PhotoChecklistPrefs();
  if (await memory.accepted()) return true;
  if (!context.mounted) return false;
  final checked = await showPhotoChecklistSheet(context);
  if (checked == null || !checklistComplete(checked)) return false;
  await memory.setAccepted(true);
  return true;
}

/// «Lista di controllo della foto»: si rivede la scheda con le spunte già
/// messe. Con «Salva», se manca una spunta la lista si richiede alla foto
/// successiva.
Future<void> recallPhotoChecklist(
  BuildContext context, {
  PhotoChecklistPrefs? prefs,
}) async {
  final memory = prefs ?? PhotoChecklistPrefs();
  final accepted = await memory.accepted();
  if (!context.mounted) return;
  final checked = await showPhotoChecklistSheet(
    context,
    initial: accepted ? PhotoCheck.values.toSet() : const {},
    confirmLabel: 'Salva',
    requireAll: false,
  );
  if (checked == null) return;
  await memory.setAccepted(checklistComplete(checked));
}
