import 'package:flutter/material.dart';

import '../services/place_questions.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';

/// Apre il modulo «Com'è questo luogo?». Restituisce le risposte (id
/// domanda -> `si` / `no`, «Non so» assente) o `null` se si annulla.
Future<Map<String, String>?> showPlaceQuestionsSheet(
  BuildContext context, {
  required String kind,
  Map<String, String> initial = const {},
}) {
  return showModalBottomSheet<Map<String, String>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: AppMotion.routeStyle(context),
    builder: (sheetContext) => PlaceQuestionsForm(
      kind: kind,
      initial: initial,
      onSave: (answers) => Navigator.of(sheetContext).pop(answers),
      onCancel: () => Navigator.of(sheetContext).pop(),
    ),
  );
}

/// Le domande del tipo di luogo [kind], raggruppate per parte, con le
/// scelte «Sì», «No» e «Non so». Basta una risposta per salvare.
class PlaceQuestionsForm extends StatefulWidget {
  const PlaceQuestionsForm({
    super.key,
    required this.kind,
    required this.onSave,
    required this.onCancel,
    this.initial = const {},
  });

  final String kind;

  /// Risposte già date, per precompilare il modulo.
  final Map<String, String> initial;
  final ValueChanged<Map<String, String>> onSave;
  final VoidCallback onCancel;

  @override
  State<PlaceQuestionsForm> createState() => _PlaceQuestionsFormState();
}

class _PlaceQuestionsFormState extends State<PlaceQuestionsForm> {
  late final Map<String, String> _answers = {...widget.initial};

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = AppColors.of(context);
    final questions = questionsFor(widget.kind);
    final parts = [
      for (final part in PlacePart.values)
        if (questions.any((q) => q.part == part)) part,
    ];
    final valid = {for (final q in questions) q.id};
    final answers = {
      for (final e in _answers.entries)
        if (valid.contains(e.key)) e.key: e.value,
    };

    Widget choice(String id, String? value, String label) => ChoiceChip(
      label: Text(label),
      selected: _answers[id] == value,
      showCheckmark: false,
      onSelected: (_) => setState(() {
        if (value == null) {
          _answers.remove(id);
        } else {
          _answers[id] = value;
        }
      }),
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("Com'è questo luogo?", style: textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Rispondi solo a ciò che sai: basta una domanda.',
              style: textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final part in parts) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 12, bottom: 4),
                        child: Semantics(
                          header: true,
                          child: Text(
                            part.label,
                            style: textTheme.labelLarge?.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                      for (final q in questions.where((q) => q.part == part))
                        Padding(
                          key: ValueKey('domanda_${q.id}'),
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(q.text, style: textTheme.bodyMedium),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 8,
                                children: [
                                  choice(q.id, 'si', 'Sì'),
                                  choice(q.id, 'no', 'No'),
                                  choice(q.id, null, 'Non so'),
                                ],
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: widget.onCancel,
                  child: const Text('Annulla'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: answers.isEmpty
                      ? null
                      : () => widget.onSave(answers),
                  child: const Text('Salva le risposte'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
