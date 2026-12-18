import 'package:flutter/material.dart';

import '../services/approval_service.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// «Richieste di accesso» (solo amministratori, punto 95): chi si è
/// registrato e aspetta di essere approvato. [onDecide] approva (true) o
/// rifiuta (false) la richiesta di un [uid].
Future<void> showAccessRequestsSheet(
  BuildContext context, {
  required Stream<List<AccessRequest>> requests,
  required Future<void> Function(String uid, bool approve) onDecide,
}) {
  return showAppBottomSheet<void>(
    context,
    (_) => AccessRequestsSheet(requests: requests, onDecide: onDecide),
  );
}

/// «gg/mm/aaaa hh:mm», o un trattino se la data non c'è ancora.
String accessRequestDate(DateTime? at) {
  if (at == null) return '—';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(at.day)}/${two(at.month)}/${at.year} ${two(at.hour)}:${two(at.minute)}';
}

class AccessRequestsSheet extends StatefulWidget {
  const AccessRequestsSheet({
    super.key,
    required this.requests,
    required this.onDecide,
  });

  final Stream<List<AccessRequest>> requests;
  final Future<void> Function(String uid, bool approve) onDecide;

  @override
  State<AccessRequestsSheet> createState() => _AccessRequestsSheetState();
}

class _AccessRequestsSheetState extends State<AccessRequestsSheet> {
  /// Richieste già decise in questa scheda: spariscono subito, senza
  /// aspettare l'aggiornamento dell'elenco.
  final Set<String> _decided = {};

  Future<void> _decide(AccessRequest request, bool approve) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _decided.add(request.uid));
    try {
      await widget.onDecide(request.uid, approve);
    } catch (_) {
      if (!mounted) return;
      setState(() => _decided.remove(request.uid));
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Non è stato possibile completare. Riprova.'),
        ),
      );
    }
  }

  Widget _row(BuildContext context, AccessRequest request) {
    final textTheme = Theme.of(context).textTheme;
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            request.email.isEmpty ? 'Senza email' : request.email,
            style: textTheme.titleSmall,
          ),
          Text(
            'Richiesta del ${accessRequestDate(request.createdAt)}',
            style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Semantics(
                label: 'Approva ${request.email}',
                button: true,
                excludeSemantics: true,
                child: FilledButton(
                  onPressed: () => _decide(request, true),
                  child: const Text('Approva'),
                ),
              ),
              Semantics(
                label: 'Rifiuta ${request.email}',
                button: true,
                excludeSemantics: true,
                child: OutlinedButton(
                  onPressed: () => _decide(request, false),
                  child: const Text('Rifiuta'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _empty(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: AppColors.of(context).textSecondary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: StreamBuilder<List<AccessRequest>>(
        stream: widget.requests,
        builder: (context, snapshot) {
          final pending = [
            for (final r in snapshot.data ?? const <AccessRequest>[])
              if (!_decided.contains(r.uid)) r,
          ];
          final Widget body;
          if (snapshot.hasError) {
            body = _empty(context, 'Non è stato possibile leggere le richieste.');
          } else if (!snapshot.hasData) {
            body = const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            );
          } else if (pending.isEmpty) {
            body = _empty(context, 'Nessuna richiesta in attesa.');
          } else {
            body = ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 16),
              children: [for (final r in pending) _row(context, r)],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Center(child: DragHandle()),
              SheetHeader(
                title: 'Richieste di accesso',
                subtitle: pending.length == 1
                    ? '1 richiesta'
                    : '${pending.length} richieste',
                icon: Icons.how_to_reg_outlined,
              ),
              Flexible(child: body),
            ],
          );
        },
      ),
    );
  }
}
