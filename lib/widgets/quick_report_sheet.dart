import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

import '../models/obstacle.dart';
import '../services/camera_motion.dart';
import '../services/obstacle_service.dart';
import '../services/photo_checklist.dart';
import '../services/quick_report_types.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import 'common.dart';
import 'map_widgets.dart';
import 'obstacle_sheets.dart';
import 'photo_checklist_sheet.dart';

/// Invia la segnalazione rapida: [draft] (tipo e, se c'è, la foto) nel punto
/// confermato [point]. `true` se è partita (la scheda si chiude), `false` se
/// no (la scheda resta aperta e si può riprovare).
typedef QuickReportSubmit =
    Future<bool> Function(ReportDraft draft, LatLng point);

/// Apre la scheda rapida: si sceglie il tipo, poi si controlla il punto su
/// una mappa piccola e si tocca «Conferma». [types] sono i tipi della griglia
/// (vedi `quickReportTypes`); [tileLayer] è lo strato di tile della mappa
/// piccola (senza, la mappa è vuota). «Tutti i dettagli» chiude la scheda e
/// chiama [onFullDetails] (la scheda completa di sempre).
Future<bool?> showQuickReportSheet(
  BuildContext context, {
  required List<String> types,
  required LatLng point,
  required QuickReportSubmit onSubmit,
  required VoidCallback onFullDetails,
  Widget? tileLayer,
  bool showPanArrows = false,
  PhotoPicker pickPhoto = pickReportPhoto,
  ChecklistGate checklist = photoChecklistGate,
}) {
  return showAppBottomSheet<bool>(
    context,
    (_) => QuickReportSheet(
      types: types,
      point: point,
      onSubmit: onSubmit,
      onFullDetails: onFullDetails,
      tileLayer: tileLayer,
      showPanArrows: showPanArrows,
      pickPhoto: pickPhoto,
      checklist: checklist,
    ),
  );
}

enum _Step { types, others, confirmPoint }

class QuickReportSheet extends StatefulWidget {
  const QuickReportSheet({
    super.key,
    required this.types,
    required this.point,
    required this.onSubmit,
    required this.onFullDetails,
    this.tileLayer,
    this.showPanArrows = false,
    this.pickPhoto = pickReportPhoto,
    this.checklist = photoChecklistGate,
  });

  final List<String> types;
  final LatLng point;
  final QuickReportSubmit onSubmit;
  final VoidCallback onFullDetails;
  final Widget? tileLayer;

  /// Frecce sotto la mappa (lettore di schermo o «Frecce sulla mappa»).
  final bool showPanArrows;
  final PhotoPicker pickPhoto;
  final ChecklistGate checklist;

  @override
  State<QuickReportSheet> createState() => _QuickReportSheetState();
}

class _QuickReportSheetState extends State<QuickReportSheet>
    with SingleTickerProviderStateMixin {
  static const double _mapHeight = 220;

  _Step _step = _Step.types;
  String? _type;
  Uint8List? _photo;
  bool _pickingPhoto = false;
  bool _sending = false;
  bool _sendFailed = false;
  final MapController _map = MapController();
  AnimationController? _panAnimation;

  @override
  void dispose() {
    _panAnimation?.dispose();
    _map.dispose();
    super.dispose();
  }

  void _go(_Step step) => setState(() => _step = step);

  void _choose(String type) {
    setState(() {
      _type = type;
      _sendFailed = false;
      _step = _Step.confirmPoint;
    });
  }

  void _snack(String text) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _startWithPhoto() async {
    if (!await widget.checklist(context) || !mounted) return;
    setState(() => _pickingPhoto = true);
    Uint8List? bytes;
    try {
      bytes = await widget.pickPhoto(ImageSource.camera);
    } catch (_) {
      bytes = null;
      if (mounted) _snack('Non è stato possibile aprire la foto.');
    }
    if (!mounted) return;
    if (bytes != null && !ObstacleService.photoFits(bytes)) {
      _snack("La foto è troppo grande: prova con un'altra.");
      bytes = null;
    }
    setState(() {
      _pickingPhoto = false;
      if (bytes != null) _photo = bytes;
    });
  }

  LatLng _currentPoint() {
    try {
      return _map.camera.center;
    } catch (_) {
      return widget.point; // La mappa non è ancora pronta.
    }
  }

  Future<void> _confirm() async {
    final type = _type;
    if (type == null || _sending) return;
    final point = _currentPoint();
    setState(() {
      _sending = true;
      _sendFailed = false;
    });
    var done = false;
    try {
      done = await widget.onSubmit(ReportDraft(type, photo: _photo), point);
    } catch (_) {
      done = false;
    }
    if (!mounted) return;
    if (done) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _sending = false;
        _sendFailed = true;
      });
    }
  }

  void _pan(PanDirection direction) {
    MapCamera camera;
    try {
      camera = _map.camera;
    } catch (_) {
      return;
    }
    final size = camera.nonRotatedSize;
    final to = panCenter(
      camera.center,
      camera.zoom,
      direction,
      size.width,
      size.height,
    );
    _panAnimation?.dispose();
    _panAnimation = null;
    final duration = AppMotion.of(context, AppMotion.camera);
    if (duration == Duration.zero) {
      _map.move(to, camera.zoom);
      return;
    }
    final from = CameraStep(camera.center, camera.zoom);
    final target = CameraStep(to, camera.zoom);
    final controller = AnimationController(vsync: this, duration: duration);
    final progress = CurvedAnimation(
      parent: controller,
      curve: AppMotion.curve,
    );
    controller.addListener(() {
      final step = interpolateCamera(from, target, progress.value);
      _map.move(step.center, step.zoom);
    });
    _panAnimation = controller;
    controller.forward();
  }

  // --- Passi -----------------------------------------------------------

  Widget _typeTile(BuildContext context, String type, int index) {
    final colors = AppColors.of(context);
    return Semantics(
      button: true,
      label: '$type. Tocca per segnalare qui.',
      excludeSemantics: true,
      onTap: () => _choose(type),
      child: Material(
        key: ValueKey('tipo-$index'),
        color: colors.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _choose(type),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 96),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    obstacleIconOf(type),
                    size: 40,
                    color: colors.textPrimary,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    type,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: Theme.of(
                      context,
                    ).textTheme.labelLarge?.copyWith(color: colors.textPrimary),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _photoStart(BuildContext context, AppColors colors) {
    final photo = _photo;
    if (photo != null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                photo,
                width: 72,
                height: 72,
                fit: BoxFit.cover,
                semanticLabel: "Foto dell'ostacolo",
              ),
            ),
            const SizedBox(width: 12),
            TextButton.icon(
              onPressed: () => setState(() => _photo = null),
              icon: const Icon(Icons.close_rounded, size: 18),
              label: const Text('Togli la foto'),
            ),
          ],
        ),
      );
    }
    if (_pickingPhoto) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            onPressed: _startWithPhoto,
            icon: const Icon(Icons.photo_camera_outlined, size: 18),
            label: const Text('Inizia con una foto'),
          ),
          TextButton(
            onPressed: () => recallPhotoChecklist(context),
            child: const Text('Lista di controllo della foto'),
          ),
        ],
      ),
    );
  }

  Widget _typesStep(BuildContext context) {
    final colors = AppColors.of(context);
    final rows = <Widget>[];
    for (var i = 0; i < widget.types.length; i += 2) {
      final second = i + 1 < widget.types.length;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _typeTile(context, widget.types[i], i)),
                const SizedBox(width: 8),
                Expanded(
                  child: second
                      ? _typeTile(context, widget.types[i + 1], i + 1)
                      : const SizedBox(),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Column(
      key: const ValueKey('passo-tipi'),
      mainAxisSize: MainAxisSize.min,
      children: [
        // Tutto scorre insieme (intestazione e pulsanti compresi): con testo
        // grande su schermo stretto niente sfora.
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetHeader(
                  title: _photo == null
                      ? 'Segnala un ostacolo'
                      : 'Che ostacolo è?',
                  subtitle: 'Tocca il tipo che vedi qui.',
                  icon: Icons.report_problem_outlined,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: _photoStart(context, colors),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Semantics(
                    container: true,
                    label: 'Tipi più segnalati in questa zona',
                    child: Column(children: rows),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Semantics(
                    button: true,
                    label: 'Altri tipi di ostacolo',
                    excludeSemantics: true,
                    onTap: () => _go(_Step.others),
                    child: Material(
                      color: colors.surfaceMuted,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => _go(_Step.others),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 56),
                          child: Center(
                            child: Text(
                              'Altro',
                              style: Theme.of(context).textTheme.labelLarge
                                  ?.copyWith(color: colors.textPrimary),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onFullDetails();
                        },
                        child: const Text('Tutti i dettagli'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Annulla'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _othersStep(BuildContext context) {
    final others = otherReportTypes(widget.types);
    return Column(
      key: const ValueKey('passo-altri'),
      mainAxisSize: MainAxisSize.min,
      children: [
        const SheetHeader(
          title: 'Altri tipi',
          subtitle: 'Scegli il tipo di ostacolo.',
          icon: Icons.report_problem_outlined,
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            children: [
              for (final type in others)
                ObstacleOption(
                  label: type,
                  isSelected: false,
                  onTap: () => _choose(type),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => _go(_Step.types),
              child: const Text('Indietro'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _confirmStep(BuildContext context) {
    final colors = AppColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Column(
      key: const ValueKey('passo-punto'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetHeader(
                  title: 'Controlla il punto',
                  subtitle: _type ?? '',
                  icon: Icons.place_outlined,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        container: true,
                        label:
                            'Mappa del punto da segnalare. Trascina la mappa o usa '
                            'le frecce per correggerlo, poi tocca Conferma.',
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: SizedBox(
                            key: const ValueKey('mappa-punto'),
                            height: _mapHeight,
                            child: Stack(
                              children: [
                                FlutterMap(
                                  mapController: _map,
                                  options: MapOptions(
                                    initialCenter: widget.point,
                                    initialZoom: 18,
                                    maxZoom: 19,
                                    interactionOptions:
                                        const InteractionOptions(
                                          flags:
                                              InteractiveFlag.drag |
                                              InteractiveFlag.pinchZoom |
                                              InteractiveFlag.doubleTapZoom,
                                        ),
                                  ),
                                  children: [?widget.tileLayer],
                                ),
                                // Segnaposto fisso: la punta è al centro della mappa.
                                Center(
                                  child: ExcludeSemantics(
                                    child: IgnorePointer(
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 40,
                                        ),
                                        child: Icon(
                                          Icons.location_on_rounded,
                                          size: 40,
                                          color: AppPalette.primary,
                                          shadows: const [
                                            Shadow(
                                              blurRadius: 4,
                                              color: Colors.black38,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Trascina la mappa per spostare il punto.',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.textTertiary,
                        ),
                      ),
                      if (widget.showPanArrows)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Center(
                            child: MapPanPad(compact: true, onPan: _pan),
                          ),
                        ),
                      if (_sendFailed)
                        Semantics(
                          liveRegion: true,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              'La segnalazione non è stata inviata. '
                              'Riprova oppure annulla.',
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.danger,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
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
                  onPressed: _sending ? null : () => _go(_Step.types),
                  child: const Text('Indietro'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: Semantics(
                  liveRegion: true,
                  label: _sending
                      ? 'Invio in corso'
                      : 'Conferma il punto e invia la segnalazione',
                  excludeSemantics: true,
                  button: true,
                  enabled: !_sending,
                  onTap: _sending ? null : _confirm,
                  child: FilledButton.icon(
                    onPressed: _sending ? null : _confirm,
                    icon: Icon(
                      _sending
                          ? Icons.hourglass_top_rounded
                          : Icons.check_rounded,
                      size: 18,
                    ),
                    label: Text(_sending ? 'Invio…' : 'Conferma'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.of(context).size;
    final body = switch (_step) {
      _Step.types => _typesStep(context),
      _Step.others => _othersStep(context),
      _Step.confirmPoint => _confirmStep(context),
    };
    return PopScope(
      // Durante l'invio la scheda non si chiude con «indietro».
      canPop: !_sending,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: screen.height * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Center(child: DragHandle()),
            Flexible(
              child: AnimatedSwitcher(
                duration: AppMotion.of(context, AppMotion.standard),
                switchInCurve: AppMotion.curve,
                child: body,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
