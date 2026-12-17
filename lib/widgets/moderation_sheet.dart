import 'package:flutter/material.dart';

import '../models/obstacle.dart';
import '../services/moderation_service.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'obstacle_sheets.dart';

/// «Da controllare»: le segnalazioni con la foto nascosta o segnalata e
/// quelle dette non affidabili da almeno due persone (vedi
/// [ModerationService.toReview]). Solo per l'amministratore.
Future<void> showModerationSheet(
  BuildContext context, {
  required List<Obstacle> reports,
  required ModerationService service,
  required String adminUid,
  PhotoLoader? loadPhoto,
}) {
  return showAppBottomSheet<void>(
    context,
    (_) => ModerationSheet(
      reports: reports,
      service: service,
      adminUid: adminUid,
      loadPhoto: loadPhoto,
    ),
  );
}

/// Riassunto di cosa è stato segnalato in [r], per l'elenco.
String moderationSummary(Obstacle r) {
  final parts = [
    if (r.photoHidden) 'foto nascosta',
    if (r.photoFlaggedBy.isNotEmpty)
      r.photoFlaggedBy.length == 1
          ? '1 segnalazione della foto'
          : '${r.photoFlaggedBy.length} segnalazioni della foto',
    if (r.unreliableBy.isNotEmpty)
      r.unreliableBy.length == 1
          ? '1 persona la dice non affidabile'
          : '${r.unreliableBy.length} persone la dicono non affidabile',
  ];
  if (parts.isEmpty) return 'Niente da controllare';
  final text = parts.join(' · ');
  return text[0].toUpperCase() + text.substring(1);
}

class ModerationSheet extends StatefulWidget {
  const ModerationSheet({
    super.key,
    required this.reports,
    required this.service,
    required this.adminUid,
    this.loadPhoto,
  });

  final List<Obstacle> reports;
  final ModerationService service;
  final String adminUid;
  final PhotoLoader? loadPhoto;

  @override
  State<ModerationSheet> createState() => _ModerationSheetState();
}

class _ModerationSheetState extends State<ModerationSheet> {
  Obstacle? _open;
  Future<List<ModerationFlag>>? _flags;
  bool _busy = false;

  void _select(Obstacle? report) {
    setState(() {
      _open = report;
      _flags = report == null ? null : widget.service.flagsFor(report.id);
    });
  }

  /// Esegue [action] e mostra [done]; se [warning] restituisce un testo,
  /// mostra quello (l'azione è riuscita ma con un avviso).
  Future<void> _run(
    Future<void> Function() action,
    String done, {
    String? Function()? warning,
  }) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.of(context);
    try {
      await action();
      messenger?.showSnackBar(
        SnackBar(content: Text(warning?.call() ?? done)),
      );
      navigator.pop();
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Non è stato possibile completare. Riprova.'),
        ),
      );
    }
  }

  Widget _list(BuildContext context) {
    final colors = AppColors.of(context);
    if (widget.reports.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'Niente da controllare.',
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: colors.textSecondary),
        ),
      );
    }
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        for (final r in widget.reports)
          ListTile(
            leading: Icon(r.icon, color: r.color),
            title: Text(r.type, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              moderationSummary(r),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _select(r),
          ),
      ],
    );
  }

  Widget _details(BuildContext context, Obstacle r) {
    final textTheme = Theme.of(context).textTheme;
    final loadPhoto = widget.loadPhoto;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy ? null : () => _select(null),
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: const Text("Torna all'elenco"),
            ),
          ),
          Text(r.type, style: textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(moderationSummary(r), style: textTheme.bodySmall),
          const SizedBox(height: 12),
          if (r.hasPhoto && loadPhoto != null) ...[
            ObstaclePhoto(load: () => loadPhoto(r)),
            const SizedBox(height: 12),
          ],
          Text('Motivi', style: textTheme.titleSmall),
          const SizedBox(height: 4),
          FutureBuilder<List<ModerationFlag>>(
            future: _flags,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(12),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final flags = snapshot.data;
              if (flags == null || flags.isEmpty) {
                return Text(
                  snapshot.hasError
                      ? 'Non è stato possibile leggere i motivi.'
                      : 'Nessun motivo salvato.',
                  style: textTheme.bodySmall,
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final f in flags)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '• ${f.reason?.label ?? 'Motivo sconosciuto'}'
                        ' (${f.guest ? 'ospite' : 'account'}'
                        '${f.at == null ? '' : ', ${timeAgo(f.at!)}'})',
                        style: textTheme.bodySmall,
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          if (r.hasPhoto) ...[
            FilledButton.icon(
              onPressed: _busy
                  ? null
                  : () => _run(
                      () => widget.service.keepPhoto(r.id),
                      'La foto è di nuovo visibile.',
                    ),
              icon: const Icon(Icons.visibility_outlined, size: 18),
              label: const Text('Mostra di nuovo la foto'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () {
                      var fileDeleted = true;
                      _run(
                        () async {
                          fileDeleted = await widget.service.deletePhoto(
                            r.id,
                            onServer: r.photoFile != null,
                          );
                        },
                        'Foto eliminata.',
                        warning: () => fileDeleted
                            ? null
                            : 'Foto tolta, ma il file sul server non è stato '
                                  'cancellato: riprova',
                      );
                    },
              icon: const Icon(Icons.hide_image_outlined, size: 18),
              label: const Text('Elimina la foto'),
            ),
            const SizedBox(height: 8),
          ],
          OutlinedButton.icon(
            onPressed: _busy
                ? null
                : () => _run(
                    () => widget.service.dismissReport(r.id, widget.adminUid),
                    'Segnalazione tolta dalla mappa.',
                  ),
            icon: const Icon(Icons.wrong_location_outlined, size: 18),
            label: const Text('Togli la segnalazione dalla mappa'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _busy
                ? null
                : () => _run(
                    () => widget.service.clearFlags(r),
                    'Segnalazioni archiviate.',
                  ),
            icon: const Icon(Icons.archive_outlined, size: 18),
            label: const Text('Archivia le segnalazioni'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final open = _open;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Center(child: DragHandle()),
          SheetHeader(
            title: 'Da controllare',
            subtitle: widget.reports.length == 1
                ? '1 segnalazione'
                : '${widget.reports.length} segnalazioni',
            icon: Icons.flag_outlined,
          ),
          Flexible(
            child: open == null ? _list(context) : _details(context, open),
          ),
        ],
      ),
    );
  }
}
