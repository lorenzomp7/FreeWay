import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/obstacle.dart';
import '../services/moderation_service.dart';
import '../services/obstacle_reliability.dart';
import '../services/obstacle_service.dart';
import '../services/photo_checklist.dart';
import '../services/photo_privacy.dart';
import '../services/vote_band.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import 'common.dart';
import 'photo_checklist_sheet.dart';

/// Tipo di ostacolo scelto e, se ci sono, la foto e la risposta a «Si
/// passa?».
class ReportDraft {
  const ReportDraft(this.type, {this.photo, this.impact});

  final String type;
  final Uint8List? photo;

  /// Risposta di chi segnala a «Si passa?»: solo se l'ha scelta lui
  /// ([ObstacleImpact.blocks] o [ObstacleImpact.slows]), altrimenti `null`.
  final ObstacleImpact? impact;
}

/// Risposta a «Si passa?» proposta per [type]: la gravità tipica del tipo,
/// `null` per gli ostacoli che non ostacolano il passaggio.
ObstacleImpact? initialImpactFor(String type) {
  final impact = obstacleImpactOf(type);
  return impact == ObstacleImpact.informs ? null : impact;
}

/// Scatta o sceglie una foto; `null` se annullato.
typedef PhotoPicker = Future<Uint8List?> Function(ImageSource source);

/// Foto pronta per l'invio: ridotta a 1280 px dal selettore e poi ripulita da
/// [cleanPhoto] (raddrizzata, senza metadati, JPEG qualità 80). Se la foto
/// non si legge lancia un errore: la scheda dice «Non è stato possibile
/// aprire la foto.».
Future<Uint8List?> pickReportPhoto(ImageSource source) async {
  final file = await ImagePicker().pickImage(
    source: source,
    maxWidth: 1280,
    maxHeight: 1280,
  );
  if (file == null) return null;
  final cleaned = await compute(cleanPhoto, await file.readAsBytes());
  if (cleaned == null) throw const FormatException('Foto non leggibile');
  return cleaned;
}

/// Invia la segnalazione [draft]: `true` se è fatta (il foglio si chiude),
/// `false` se non è partita (il foglio resta aperto e si può riprovare).
typedef ReportSubmit = Future<bool> Function(ReportDraft draft);

/// Chiede il tipo di ostacolo da segnalare e una foto facoltativa;
/// restituisce `null` se annullato. Con [onSubmit] il foglio resta aperto
/// durante l'invio («Invio…», pulsanti disattivati) e si chiude solo se
/// [onSubmit] dà `true`; senza, si chiude subito con la bozza.
Future<ReportDraft?> showReportObstacleSheet(
  BuildContext context, {
  PhotoPicker pickPhoto = pickReportPhoto,
  ReportSubmit? onSubmit,
  ChecklistGate checklist = photoChecklistGate,
}) {
  return showAppBottomSheet<ReportDraft>(
    context,
    (_) => ReportObstacleSheet(
      pickPhoto: pickPhoto,
      onSubmit: onSubmit,
      checklist: checklist,
    ),
  );
}

/// Carica la foto di una segnalazione.
typedef PhotoLoader = Future<Uint8List?> Function(Obstacle obstacle);

/// Azione scelta nella scheda di un ostacolo.
enum ObstacleAction {
  confirm,

  /// "L'ostacolo non c'è più": la segnalazione diventa risolta.
  remove,

  /// "Elimina la segnalazione" (solo la propria, se era sbagliata): si
  /// cancella e non conta più nei punti.
  delete,
  thank,

  /// «Segnala un problema»: foto o segnalazione non affidabile.
  flag,
  passYes,
  passHard,
  passNo;

  /// La risposta a "Si riesce a passare?", per le azioni che lo sono.
  PassVote? get passVote => switch (this) {
    ObstacleAction.passYes => PassVote.yes,
    ObstacleAction.passHard => PassVote.hard,
    ObstacleAction.passNo => PassVote.no,
    _ => null,
  };

  static ObstacleAction forVote(PassVote vote) => switch (vote) {
    PassVote.yes => ObstacleAction.passYes,
    PassVote.hard => ObstacleAction.passHard,
    PassVote.no => ObstacleAction.passNo,
  };
}

/// Mostra i dettagli di un ostacolo e restituisce l'azione scelta.
///
/// [band] e [distance] dicono se chi guarda è lontano dall'ostacolo (vedi
/// `vote_band.dart`): da lontano le risposte si vedono ma non contano.
Future<ObstacleAction?> showObstacleDetailsSheet(
  BuildContext context,
  Obstacle obstacle, {
  String? currentUserId,
  PhotoLoader? loadPhoto,
  VoteBand? band,
  double? distance,
  bool isAdmin = false,
}) {
  return showAppBottomSheet<ObstacleAction>(
    context,
    (_) => ObstacleDetailsSheet(
      obstacle: obstacle,
      currentUserId: currentUserId,
      loadPhoto: loadPhoto,
      band: band,
      distance: distance,
      isAdmin: isAdmin,
    ),
  );
}

/// «Cosa non va?»: chiede il motivo della segnalazione di contenuti. I
/// motivi della foto ci sono solo con [canFlagPhoto]; `null` se annullato.
Future<FlagReason?> showFlagSheet(
  BuildContext context, {
  required bool canFlagPhoto,
  required bool canFlagReport,
}) {
  return showAppBottomSheet<FlagReason>(
    context,
    (_) => FlagSheet(canFlagPhoto: canFlagPhoto, canFlagReport: canFlagReport),
  );
}

class FlagSheet extends StatefulWidget {
  const FlagSheet({
    super.key,
    required this.canFlagPhoto,
    this.canFlagReport = true,
  });

  final bool canFlagPhoto;
  final bool canFlagReport;

  @override
  State<FlagSheet> createState() => _FlagSheetState();
}

class _FlagSheetState extends State<FlagSheet> {
  FlagReason? _selected;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final reasons = [
      for (final reason in FlagReason.values)
        if (reason.photo ? widget.canFlagPhoto : widget.canFlagReport) reason,
    ];
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Center(child: DragHandle()),
          const SheetHeader(
            title: 'Cosa non va?',
            subtitle: 'Scegli il motivo: la segnalazione la controlla il team.',
            icon: Icons.flag_outlined,
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Semantics(
                container: true,
                label: 'Motivo della segnalazione',
                child: RadioGroup<FlagReason>(
                  groupValue: _selected,
                  onChanged: (value) => setState(() => _selected = value),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final reason in reasons)
                        RadioListTile<FlagReason>(
                          value: reason,
                          title: Text(reason.label),
                        ),
                    ],
                  ),
                ),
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
                  child: FilledButton(
                    onPressed: _selected == null
                        ? null
                        : () => Navigator.of(context).pop(_selected),
                    child: const Text('Invia'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _people(int n) => n == 1 ? '1 persona' : '$n persone';

/// Riga dei voti «non c'è più»: con voti da lontano li conta a parte
/// («Non c'è più: 1 persona sul posto, 2 da lontano»).
String? notThereText(int onSite, int remote) {
  if (onSite == 0 && remote == 0) return null;
  if (remote == 0) {
    return onSite == 1
        ? "1 persona dice che non c'è più"
        : "$onSite persone dicono che non c'è più";
  }
  if (onSite == 0) return "Non c'è più: ${_people(remote)} da lontano";
  return "Non c'è più: ${_people(onSite)} sul posto, $remote da lontano";
}

/// Le risposte a «Si passa?», con quelle date da lontano contate a parte.
String? passText(Obstacle obstacle) {
  final label = obstacle.passLabel;
  final remote = obstacle.remotePassVoteCount;
  if (remote == 0) return label;
  final answers = remote == 1 ? '1 risposta' : '$remote risposte';
  return label == null
      ? 'In sedia a rotelle: $answers da lontano'
      : '$label · $answers da lontano';
}

/// Scelta davanti a una segnalazione uguale già presente lì vicino.
enum DuplicateChoice { confirmExisting, reportAnyway }

/// Avvisa che c'è già una segnalazione dello stesso tipo a [distance] metri.
Future<DuplicateChoice?> showDuplicateDialog(
  BuildContext context,
  Obstacle existing,
  double distance, {
  required bool canConfirm,
}) {
  final when = existing.reportedAt == null
      ? ''
      : ' (${timeAgo(existing.reportedAt!)})';
  return showDialog<DuplicateChoice>(
    context: context,
    animationStyle: AppMotion.routeStyle(context),
    builder: (context) => AlertDialog(
      title: const Text('Ostacolo già segnalato'),
      content: Text(
        'A ${distance.round()} m da qui c\'è già la segnalazione '
        '"${existing.type}"$when. '
        '${canConfirm ? 'Puoi confermarla invece di crearne una nuova.' : ''}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annulla'),
        ),
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(DuplicateChoice.reportAnyway),
          child: const Text('Segnala comunque'),
        ),
        if (canConfirm)
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(DuplicateChoice.confirmExisting),
            child: const Text('Conferma quella'),
          ),
      ],
    ),
  );
}

/// Tempo trascorso da [date] in forma breve ("3 giorni fa").
String timeAgo(DateTime date, {DateTime? now}) {
  final elapsed = (now ?? DateTime.now()).difference(date);
  if (elapsed.inMinutes < 1) return 'proprio ora';
  if (elapsed.inMinutes < 60) return '${elapsed.inMinutes} min fa';
  if (elapsed.inHours < 24) return '${elapsed.inHours} h fa';
  final days = elapsed.inDays;
  if (days == 1) return 'ieri';
  if (days < 30) return '$days giorni fa';
  final months = days ~/ 30;
  return months == 1 ? 'un mese fa' : '$months mesi fa';
}

class ReportObstacleSheet extends StatefulWidget {
  const ReportObstacleSheet({
    super.key,
    this.pickPhoto = pickReportPhoto,
    this.onSubmit,
    this.checklist = photoChecklistGate,
  });

  final PhotoPicker pickPhoto;

  /// Le tre conferme prima di aprire fotocamera o galleria.
  final ChecklistGate checklist;

  /// Vedi [showReportObstacleSheet]; `null`: si chiude subito con la bozza.
  final ReportSubmit? onSubmit;

  @override
  State<ReportObstacleSheet> createState() => _ReportObstacleSheetState();
}

class _ReportObstacleSheetState extends State<ReportObstacleSheet> {
  String? _selected;
  Uint8List? _photo;
  bool _pickingPhoto = false;

  /// Invio in corso: i pulsanti sono disattivati finché [ReportSubmit] non
  /// risponde.
  bool _sending = false;

  /// L'ultimo invio non è partito: il foglio dice di riprovare.
  bool _sendFailed = false;

  /// Risposta a «Si passa?»: proposta dal tipo finché non la si tocca.
  ObstacleImpact? _impact;
  bool _impactTouched = false;

  void _selectType(String type) {
    setState(() {
      _selected = type;
      // Cambiare tipo azzera la risposta.
      _impact = initialImpactFor(type);
      _impactTouched = false;
    });
  }

  Widget _impactQuestion(BuildContext context, AppColors colors) {
    final textTheme = Theme.of(context).textTheme;
    Widget choice(ObstacleImpact value, IconData icon) => ChoiceChip(
      showCheckmark: false,
      avatar: Icon(icon, size: 18),
      label: Text(value.label),
      selected: _impact == value,
      onSelected: (selected) => setState(() {
        if (!_impactTouched && value == _impact) {
          // Il primo tocco sul valore proposto lo conferma; solo un tocco
          // successivo sulla risposta scelta la toglie.
          _impactTouched = true;
          return;
        }
        _impact = selected ? value : null;
        _impactTouched = true;
      }),
    );
    // Raggruppa domanda e risposte per i lettori di schermo; la domanda la
    // legge già il testo «Si passa? (facoltativo)».
    return Semantics(
      container: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Si passa? (facoltativo)', style: textTheme.titleSmall),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                choice(ObstacleImpact.blocks, Icons.block_rounded),
                choice(ObstacleImpact.slows, Icons.speed_rounded),
              ],
            ),
            if (!_impactTouched && _impact != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Valore tipico per questo ostacolo',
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

  Future<void> _submit() async {
    final type = _selected;
    if (type == null || _sending) return;
    final draft = ReportDraft(
      type,
      photo: _photo,
      // Solo una risposta data davvero.
      impact: _impactTouched ? _impact : null,
    );
    final onSubmit = widget.onSubmit;
    if (onSubmit == null) {
      Navigator.of(context).pop(draft);
      return;
    }
    setState(() {
      _sending = true;
      _sendFailed = false;
    });
    var done = false;
    try {
      done = await onSubmit(draft);
    } catch (_) {
      done = false;
    }
    if (!mounted) return;
    if (done) {
      Navigator.of(context).pop(draft);
    } else {
      setState(() {
        _sending = false;
        _sendFailed = true;
      });
    }
  }

  Future<void> _addPhoto(ImageSource source) async {
    // Prima le tre conferme della lista di controllo (una volta sola).
    if (!await widget.checklist(context) || !mounted) return;
    setState(() => _pickingPhoto = true);
    Uint8List? bytes;
    try {
      bytes = await widget.pickPhoto(source);
    } catch (_) {
      bytes = null;
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('Non è stato possibile aprire la foto.'),
          ),
        );
      }
    }
    if (!mounted) return;
    if (bytes != null && !ObstacleService.photoFits(bytes)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('La foto è troppo grande: prova con un\'altra.'),
        ),
      );
      bytes = null;
    }
    setState(() {
      _pickingPhoto = false;
      if (bytes != null) _photo = bytes;
    });
  }

  Widget _photoSection(BuildContext context, AppColors colors) {
    final textTheme = Theme.of(context).textTheme;
    final photo = _photo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              Icon(
                Icons.photo_camera_outlined,
                color: colors.textTertiary,
                size: 16,
              ),
              const SizedBox(width: 8),
              Text('FOTO (FACOLTATIVA)', style: textTheme.labelSmall),
            ],
          ),
        ),
        if (photo != null)
          Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.memory(
                  photo,
                  height: 160,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  semanticLabel: 'Foto dell\'ostacolo',
                ),
              ),
              Positioned(
                top: 6,
                right: 6,
                child: IconButton.filledTonal(
                  tooltip: 'Togli la foto',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => setState(() => _photo = null),
                ),
              ),
            ],
          )
        else if (_pickingPhoto)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Center(child: CircularProgressIndicator()),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _addPhoto(ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined, size: 18),
                label: const Text('Scatta una foto'),
              ),
              OutlinedButton.icon(
                onPressed: () => _addPhoto(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: const Text('Scegli dalla galleria'),
              ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'Aiuta gli altri a capire l\'ostacolo. Non inquadrare persone '
            'né targhe: la foto è visibile a chi usa FreeWay.',
            style: textTheme.bodySmall?.copyWith(color: colors.textTertiary),
          ),
        ),
        TextButton(
          onPressed: () => recallPhotoChecklist(context),
          child: const Text('Lista di controllo della foto'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final screen = MediaQuery.of(context).size;

    final items = <Widget>[];
    for (final entry in obstacleTypesByCategory.entries) {
      items.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              Icon(
                obstacleCategoryIcons[entry.key] ?? Icons.place_outlined,
                color: colors.textTertiary,
                size: 16,
              ),
              const SizedBox(width: 8),
              Text(
                entry.key.toUpperCase(),
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ),
      );
      for (final type in entry.value) {
        items.add(
          ObstacleOption(
            label: type,
            isSelected: _selected == type,
            onTap: () => _selectType(type),
          ),
        );
      }
      items.add(const SizedBox(height: 12));
    }
    items.add(_photoSection(context, colors));

    return PopScope(
      // Durante l'invio il foglio non si chiude con «indietro» o toccando fuori.
      canPop: !_sending,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: screen.height * 0.85),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Center(child: DragHandle()),
            const SheetHeader(
              title: 'Segnala un ostacolo',
              subtitle: 'Cosa rende difficile il passaggio in questo punto?',
              icon: Icons.report_problem_outlined,
            ),
            Flexible(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                children: items,
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              decoration: BoxDecoration(
                color: colors.surface,
                border: Border(top: BorderSide(color: colors.border)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_selected != null) _impactQuestion(context, colors),
                  if (_sendFailed)
                    Semantics(
                      liveRegion: true,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          'La segnalazione non è stata inviata. '
                          'Riprova oppure annulla.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.danger),
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _sending
                              ? null
                              : () => Navigator.of(context).pop(),
                          child: const Text('Annulla'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: Semantics(
                          liveRegion: true,
                          child: FilledButton.icon(
                            onPressed: _selected == null ||
                                    _pickingPhoto ||
                                    _sending
                                ? null
                                : _submit,
                            icon: Icon(
                              _sending
                                  ? Icons.hourglass_top_rounded
                                  : Icons.send_rounded,
                              size: 18,
                            ),
                            label: Text(
                              _sending ? 'Invio…' : 'Invia segnalazione',
                            ),
                          ),
                        ),
                      ),
                    ],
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

class ObstacleOption extends StatelessWidget {
  const ObstacleOption({
    super.key,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.quick),
          curve: AppMotion.curve,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: isSelected ? colors.primarySoft : colors.surfaceMuted,
            border: Border.all(
              color: isSelected ? AppPalette.primary : Colors.transparent,
              width: 1.5,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: isSelected && !isDark
                        ? AppPalette.primaryDark
                        : colors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              AnimatedContainer(
                duration: AppMotion.of(context, AppMotion.quick),
                curve: AppMotion.curve,
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: isSelected ? AppPalette.primary : Colors.transparent,
                  border: Border.all(
                    color: isSelected
                        ? AppPalette.primary
                        : colors.borderStrong,
                    width: 2,
                  ),
                  shape: BoxShape.circle,
                ),
                child: isSelected
                    ? const Icon(
                        Icons.check_rounded,
                        size: 13,
                        color: Colors.white,
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ObstacleDetailsSheet extends StatelessWidget {
  const ObstacleDetailsSheet({
    super.key,
    required this.obstacle,
    this.currentUserId,
    this.loadPhoto,
    this.band,
    this.distance,
    this.isAdmin = false,
  });

  final Obstacle obstacle;
  final String? currentUserId;

  /// L'amministratore vede anche le foto nascoste.
  final bool isAdmin;

  /// Per leggere la foto, se la segnalazione ne ha una.
  final PhotoLoader? loadPhoto;

  /// Se chi guarda è vicino o lontano dall'ostacolo, quando si sa.
  final VoteBand? band;

  /// Distanza in metri di chi guarda dall'ostacolo, quando si sa.
  final double? distance;

  bool get _remote => band == VoteBand.remote;

  /// Riga dei «grazie»: chi ha segnalato vede solo quelli ricevuti dalle
  /// proprie segnalazioni del gruppo, gli altri tutti.
  String? get _thanksLine {
    final uid = currentUserId;
    if (obstacle.hasReportBy(uid)) {
      final mine = {
        for (final d in obstacle.documents)
          if (d.userId == uid) ...d.thankedBy,
      };
      return mine.isEmpty ? null : thanksText(mine.length, mine: true);
    }
    final count = obstacle.thankedBy.length;
    return count == 0 ? null : thanksText(count, mine: false);
  }

  Widget _infoRow(BuildContext context, IconData icon, String text) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: colors.textTertiary, size: 15),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }

  String get _formattedDate {
    final date = obstacle.reportedAt;
    if (date == null) return 'Data non disponibile';
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year} '
        'alle ${two(date.hour)}:${two(date.minute)}';
  }

  String get _timeAgo {
    final date = obstacle.reportedAt;
    return date == null ? '' : timeAgo(date);
  }

  /// Data di scadenza; per gli ostacoli che durano pochi giorni (un'auto in
  /// sosta) anche l'ora.
  static String _formatExpiry(Obstacle obstacle) {
    final expiry = obstacle.expiresAt!;
    final short =
        (obstacle.lifetime ?? Duration.zero) < const Duration(days: 3);
    if (!short) return _formatDay(expiry);
    String two(int value) => value.toString().padLeft(2, '0');
    return '${_formatDay(expiry)} alle ${two(expiry.hour)}:${two(expiry.minute)}';
  }

  static String _formatDay(DateTime date) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year}';
  }

  String get _confirmationText {
    final count = obstacle.confirmationCount;
    final remote = obstacle.confirmedRemoteBy.length;
    if (count == 0) return 'Confermato da lontano da ${_people(remote)}';
    final last = obstacle.lastConfirmedAt;
    final text = last == null
        ? 'Confermato da ${_people(count)}'
        : 'Confermato da ${_people(count)} · ultima volta ${timeAgo(last)}';
    return remote == 0 ? text : '$text · $remote da lontano';
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final when = _timeAgo.isEmpty
        ? _formattedDate
        : '$_formattedDate · $_timeAgo';

    final photoDoc = obstacle.photoDocument;
    // Una foto nascosta in attesa di controllo la vedono solo chi l'ha
    // scattata e l'amministratore: agli altri non si carica nemmeno.
    final photoHiddenForMe =
        photoDoc != null &&
        photoDoc.photoHidden &&
        !photoDoc.isReportedBy(currentUserId) &&
        !isAdmin;
    final canFlag =
        !obstacle.isReportedBy(currentUserId) &&
        (obstacle.canFlagPhotoBy(currentUserId) ||
            obstacle.canFlagReportBy(currentUserId));

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.9,
      ),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Center(child: DragHandle()),
              SheetHeader(
                title: 'Ostacolo segnalato',
                subtitle: obstacle.category,
                icon: obstacle.icon,
                color: obstacle.color,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: colors.surfaceMuted,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (photoDoc != null && loadPhoto != null) ...[
                            if (photoHiddenForMe)
                              const HiddenPhotoPlaceholder()
                            else ...[
                              ObstaclePhoto(load: () => loadPhoto!(photoDoc)),
                              if (photoLicenseText(photoDoc) case final text?)
                                _infoRow(
                                  context,
                                  Icons.copyright_outlined,
                                  text,
                                ),
                              if (photoDoc.photoHidden)
                                _infoRow(
                                  context,
                                  Icons.visibility_off_outlined,
                                  photoDoc.isReportedBy(currentUserId)
                                      ? 'La tua foto è in revisione: gli altri '
                                            'non la vedono'
                                      : 'Foto nascosta agli altri in attesa di '
                                            'controllo',
                                ),
                            ],
                            const SizedBox(height: 12),
                          ],
                          Text(obstacle.type, style: textTheme.titleMedium),
                          if (obstacle.pending)
                            _infoRow(
                              context,
                              Icons.cloud_upload_outlined,
                              'In attesa di invio',
                            ),
                          if (obstacle.reporterCount >= 2)
                            _infoRow(
                              context,
                              Icons.groups_outlined,
                              'Segnalato da ${obstacle.reporterCount} persone',
                            ),
                          if (obstacle.otherTypes.isNotEmpty)
                            _infoRow(
                              context,
                              Icons.layers_outlined,
                              'Anche: ${obstacle.otherTypes.join('; ')}',
                            ),
                          _infoRow(
                            context,
                            Icons.fact_check_outlined,
                            'Affidabilità: '
                            '${reliabilityOf(obstacle, DateTime.now()).level.label}',
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Icon(
                                Icons.schedule_rounded,
                                color: colors.textTertiary,
                                size: 15,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(when, style: textTheme.bodySmall),
                              ),
                            ],
                          ),
                          if (obstacle.expiresAt != null) ...[
                            const SizedBox(height: 6),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.hourglass_bottom_rounded,
                                  color: colors.textTertiary,
                                  size: 15,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Ostacolo temporaneo: sparisce dalla mappa il '
                                    '${_formatExpiry(obstacle)} se nessuno '
                                    "conferma che c'è ancora.",
                                    style: textTheme.bodySmall,
                                  ),
                                ),
                              ],
                            ),
                          ],
                          if (obstacle.isRemoteUnconfirmed)
                            _infoRow(
                              context,
                              Icons.travel_explore_rounded,
                              'Segnalata da remoto: manca una conferma sul posto',
                            ),
                          if (notThereText(
                                obstacle.notThereBy.length,
                                obstacle.notThereRemoteBy.length,
                              )
                              case final text?)
                            _infoRow(context, Icons.remove_done_rounded, text),
                          if (_thanksLine case final text?)
                            _infoRow(
                              context,
                              Icons.favorite_border_rounded,
                              text,
                            ),
                          if (obstacle.reportedImpact case final reported?) ...[
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Icon(
                                  reported == ObstacleImpact.blocks
                                      ? Icons.block_rounded
                                      : Icons.speed_rounded,
                                  color: colors.textTertiary,
                                  size: 15,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    reported == ObstacleImpact.blocks
                                        ? "Secondo chi l'ha segnalato: blocca il "
                                              'passaggio'
                                        : "Secondo chi l'ha segnalato: si passa, "
                                              'ma rallenta',
                                    style: textTheme.bodySmall,
                                  ),
                                ),
                              ],
                            ),
                          ],
                          for (final note in obstacle.notes)
                            _infoRow(
                              context,
                              Icons.notes_rounded,
                              "Nota di chi l'ha segnalato: $note",
                            ),
                          if (passText(obstacle) case final text?)
                            _infoRow(context, Icons.accessible_rounded, text),
                          if (obstacle.confirmationCount > 0 ||
                              obstacle.confirmedRemoteBy.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Icon(
                                  Icons.verified_outlined,
                                  color: colors.textTertiary,
                                  size: 15,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    _confirmationText,
                                    style: textTheme.bodySmall,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (_remote &&
                        distance != null &&
                        !obstacle.isReportedBy(currentUserId)) ...[
                      Text(
                        'Sei a ${distanceText(distance!)}: le tue risposte si '
                        'vedono, ma contano solo quelle date sul posto.',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (obstacle.canVotePassBy(currentUserId, remote: _remote)) ...[
                      Text(
                        'Si riesce a passare in sedia a rotelle?',
                        style: textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final vote in PassVote.values)
                            OutlinedButton(
                              onPressed: () => Navigator.of(
                                context,
                              ).pop(ObstacleAction.forVote(vote)),
                              child: Text(vote.label),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (obstacle.canBeThankedBy(currentUserId)) ...[
                      OutlinedButton.icon(
                        onPressed: () =>
                            Navigator.of(context).pop(ObstacleAction.thank),
                        icon: const Icon(Icons.favorite_border_rounded, size: 19),
                        label: const Text("Grazie a chi l'ha segnalato"),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (!obstacle.isReportedBy(currentUserId)) ...[
                      OutlinedButton.icon(
                        onPressed:
                            obstacle.canBeConfirmedBy(
                              currentUserId,
                              remote: _remote,
                            )
                            ? () =>
                                  Navigator.of(context).pop(ObstacleAction.confirm)
                            : null,
                        icon: const Icon(Icons.visibility_outlined, size: 19),
                        label: Text(
                          obstacle.canBeConfirmedBy(currentUserId, remote: _remote)
                              ? (obstacle.isOutOfService
                                    ? 'Confermo, è ancora fermo'
                                    : "Confermo, c'è ancora")
                              : 'Hai già confermato questo ostacolo',
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    FilledButton.icon(
                      onPressed: () =>
                          Navigator.of(context).pop(ObstacleAction.remove),
                      icon: const Icon(
                        Icons.check_circle_outline_rounded,
                        size: 19,
                      ),
                      label: Text(
                        obstacle.isOutOfService
                            ? 'Funziona di nuovo'
                            : "L'ostacolo non c'è più",
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.successSoft,
                        foregroundColor: colors.success,
                      ),
                    ),
                    if (obstacle.hasReportBy(currentUserId)) ...[
                      const SizedBox(height: 4),
                      TextButton.icon(
                        onPressed: () =>
                            Navigator.of(context).pop(ObstacleAction.delete),
                        icon: const Icon(Icons.delete_outline_rounded, size: 19),
                        label: const Text('Elimina la segnalazione: era sbagliata'),
                        style: TextButton.styleFrom(
                          foregroundColor: colors.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      'Rimuovendolo aiuti le altre persone a ricevere percorsi aggiornati.',
                      textAlign: TextAlign.center,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.textTertiary,
                      ),
                    ),
                    if (canFlag) ...[
                      const SizedBox(height: 4),
                      TextButton.icon(
                        onPressed: () =>
                            Navigator.of(context).pop(ObstacleAction.flag),
                        icon: const Icon(Icons.flag_outlined, size: 19),
                        label: const Text('Segnala un problema'),
                        style: TextButton.styleFrom(
                          foregroundColor: colors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Al posto di una foto nascosta in attesa di controllo (non si carica).
class HiddenPhotoPlaceholder extends StatelessWidget {
  const HiddenPhotoPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      height: 180,
      width: double.infinity,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.visibility_off_outlined, color: colors.textTertiary),
          const SizedBox(height: 8),
          Text(
            'Foto nascosta in attesa di controllo',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// Foto della segnalazione, caricata solo quando si apre la scheda.
class ObstaclePhoto extends StatefulWidget {
  const ObstaclePhoto({super.key, required this.load});

  final Future<Uint8List?> Function() load;

  @override
  State<ObstaclePhoto> createState() => _ObstaclePhotoState();
}

class _ObstaclePhotoState extends State<ObstaclePhoto> {
  late final Future<Uint8List?> _photo = widget.load();

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    Widget placeholder(Widget child) => Container(
      height: 180,
      width: double.infinity,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: child,
    );
    final unavailable = placeholder(
      Text('Foto non disponibile', style: textTheme.bodySmall),
    );
    return FutureBuilder<Uint8List?>(
      future: _photo,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return placeholder(const CircularProgressIndicator());
        }
        final bytes = snapshot.data;
        if (bytes == null) return unavailable;
        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.memory(
            bytes,
            height: 180,
            width: double.infinity,
            fit: BoxFit.cover,
            semanticLabel: 'Foto dell\'ostacolo segnalato',
            errorBuilder: (_, _, _) => unavailable,
          ),
        );
      },
    );
  }
}

/// Riga dei ringraziamenti: chi ha segnalato vede "ti hanno ringraziato".
String thanksText(int count, {required bool mine}) {
  final people = count == 1 ? '1 persona' : '$count persone';
  if (mine) {
    return count == 1
        ? '1 persona ti ha ringraziato per questa segnalazione'
        : '$people ti hanno ringraziato per questa segnalazione';
  }
  return 'Ringraziato da $people';
}
