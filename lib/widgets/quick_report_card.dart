import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/obstacle.dart';
import '../services/obstacle_service.dart';
import '../services/quick_report.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'obstacle_sheets.dart' show initialImpactFor;

/// Avviso che resta aperto 30 secondi dopo l'invio rapido: «Aggiungi foto»,
/// «Aggiungi gravità», «Aggiungi nota» e «Annulla». Si ridisegna a ogni
/// secondo dal genitore; solo il titolo è una regione «live» (annunciato una
/// volta), il conto dei secondi no.
class QuickReportCard extends StatelessWidget {
  const QuickReportCard({
    super.key,
    required this.session,
    required this.onAddPhoto,
    required this.onAddImpact,
    required this.onAddNote,
    required this.onCancel,
  });

  final QuickReportSession session;
  final VoidCallback onAddPhoto;
  final VoidCallback onAddImpact;
  final VoidCallback onAddNote;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final queued = session.queued;

    Widget action({
      required bool done,
      required String label,
      required String doneLabel,
      required String semantics,
      required IconData icon,
      required VoidCallback? onPressed,
    }) {
      if (done) {
        return OutlinedButton.icon(
          onPressed: null,
          icon: const Icon(Icons.check_rounded, size: 18),
          label: Text(doneLabel),
        );
      }
      return Semantics(
        button: true,
        label: semantics,
        excludeSemantics: true,
        enabled: onPressed != null,
        onTap: onPressed,
        child: OutlinedButton.icon(
          onPressed: onPressed,
          icon: Icon(icon, size: 18),
          label: Text(label),
        ),
      );
    }

    final actions = <Widget>[
      if (!session.photoInDraft)
        action(
          done: session.photoAdded,
          label: 'Aggiungi foto',
          doneLabel: 'Foto aggiunta',
          semantics: 'Aggiungi una foto alla segnalazione',
          icon: Icons.photo_camera_outlined,
          // Senza rete la VM non trova ancora la segnalazione.
          onPressed: session.canAddPhoto && !queued ? onAddPhoto : null,
        ),
      action(
        done: session.impactAdded,
        label: 'Aggiungi gravità',
        doneLabel: 'Gravità aggiunta',
        semantics: 'Aggiungi la gravità alla segnalazione',
        icon: Icons.speed_rounded,
        onPressed: session.canAddImpact ? onAddImpact : null,
      ),
      action(
        done: session.noteAdded,
        label: 'Aggiungi nota',
        doneLabel: 'Nota aggiunta',
        semantics: 'Aggiungi una nota alla segnalazione',
        icon: Icons.notes_rounded,
        onPressed: session.canAddNote ? onAddNote : null,
      ),
      Semantics(
        button: true,
        label: 'Annulla la segnalazione appena inviata',
        excludeSemantics: true,
        enabled: session.canCancel,
        onTap: session.canCancel ? onCancel : null,
        child: TextButton.icon(
          onPressed: session.canCancel ? onCancel : null,
          icon: const Icon(Icons.undo_rounded, size: 18),
          label: const Text('Annulla'),
        ),
      ),
    ];

    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(color: colors.border),
          borderRadius: BorderRadius.circular(20),
          boxShadow: softShadow(colors),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    queued
                        ? Icons.cloud_off_outlined
                        : Icons.check_circle_outline_rounded,
                    color: AppPalette.primary,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        container: true,
                        liveRegion: true,
                        child: Text(
                          queued ? 'Salvata sul telefono' : 'Segnalazione inviata',
                          style: textTheme.titleSmall,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(session.type, style: textTheme.bodySmall),
                      if (queued)
                        Text(
                          'Segnalazione salvata sul telefono: partirà quando '
                          'torni online.',
                          style: textTheme.bodySmall,
                        ),
                      Text(
                        'Puoi aggiungere dettagli o annullare. Si chiude tra '
                        '${session.secondsLeft} s.',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
            if (queued && !session.photoInDraft && !session.photoAdded)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'La foto si aggiunge quando torna la rete',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textTertiary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Scelta tra fotocamera e galleria per «Aggiungi foto»; `null` se si annulla.
Future<ImageSource?> showPhotoSourceSheet(BuildContext context) =>
    showAppBottomSheet<ImageSource>(
      context,
      (sheet) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(child: DragHandle()),
            Text('Aggiungi una foto', style: Theme.of(sheet).textTheme.titleMedium),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => Navigator.of(sheet).pop(ImageSource.camera),
              icon: const Icon(Icons.photo_camera_outlined, size: 18),
              label: const Text('Scatta una foto'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(sheet).pop(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined, size: 18),
              label: const Text('Scegli dalla galleria'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.of(sheet).pop(),
              child: const Text('Annulla'),
            ),
          ],
        ),
      ),
    );

/// Scheda «Si passa?» dopo l'invio: «Blocca il passaggio» o «Si passa, ma
/// rallenta». Restituisce la scelta, o `null` se si annulla. La proposta
/// iniziale viene dal tipo.
Future<ObstacleImpact?> showQuickImpactSheet(
  BuildContext context,
  String type,
) => showAppBottomSheet<ObstacleImpact>(
  context,
  (_) => _QuickImpactSheet(initial: initialImpactFor(type)),
);

class _QuickImpactSheet extends StatefulWidget {
  const _QuickImpactSheet({required this.initial});

  final ObstacleImpact? initial;

  @override
  State<_QuickImpactSheet> createState() => _QuickImpactSheetState();
}

class _QuickImpactSheetState extends State<_QuickImpactSheet> {
  late ObstacleImpact? _impact = widget.initial;

  @override
  Widget build(BuildContext context) {
    Widget choice(ObstacleImpact value, IconData icon) => ChoiceChip(
      showCheckmark: false,
      avatar: Icon(icon, size: 18),
      label: Text(value.label),
      selected: _impact == value,
      onSelected: (selected) => setState(() => _impact = selected ? value : null),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Center(child: DragHandle()),
          Text('Si passa?', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          Semantics(
            container: true,
            label: 'Risposte a: si passa?',
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                choice(ObstacleImpact.blocks, Icons.block_rounded),
                choice(ObstacleImpact.slows, Icons.speed_rounded),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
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
                  onPressed: _impact == null
                      ? null
                      : () => Navigator.of(context).pop(_impact),
                  child: const Text('Salva'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Scheda per la nota (al massimo 200 caratteri). Restituisce la nota pulita
/// da [ObstacleService.cleanNote], o `null` se si annulla.
Future<String?> showQuickNoteSheet(BuildContext context) =>
    showAppBottomSheet<String>(context, (_) => const _QuickNoteSheet());

class _QuickNoteSheet extends StatefulWidget {
  const _QuickNoteSheet();

  @override
  State<_QuickNoteSheet> createState() => _QuickNoteSheetState();
}

class _QuickNoteSheetState extends State<_QuickNoteSheet> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final note = ObstacleService.cleanNote(_controller.text);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Center(child: DragHandle()),
          Text(
            'Aggiungi una nota',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _controller,
            maxLength: ObstacleService.kNoteMaxLength,
            maxLines: 3,
            minLines: 2,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Nota',
              helperText: 'Non scrivere nomi, numeri di telefono o targhe.',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          Row(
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
                  onPressed: note == null
                      ? null
                      : () => Navigator.of(context).pop(note),
                  child: const Text('Salva'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
