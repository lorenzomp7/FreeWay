import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/camera_motion.dart' show PanDirection;
import '../services/map_announcements.dart' show markerSemanticsLabel;
import '../services/map_tiles.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';

/// Attribuzione obbligatoria dei dati (OpenStreetMap) e delle tile.
class OsmAttribution extends StatelessWidget {
  const OsmAttribution({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        const MapTiles().attribution,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(fontSize: 9.5, letterSpacing: 0.1),
      ),
    );
  }
}

/// Pulsanti di zoom e posizione sul lato destro della mappa.
class MapControls extends StatelessWidget {
  const MapControls({
    super.key,
    required this.onZoomIn,
    required this.onZoomOut,
    this.zoomLevel,
    required this.onLocate,
    required this.isLocating,
    this.onReport,
    this.onToggleParking,
    this.showsParking = false,
    this.isLoadingParking = false,
    this.onVoiceReport,
    this.isListening = false,
    this.compass,
    this.canZoomIn = true,
    this.canZoomOut = true,
    this.showPanArrows = false,
    this.compactPanArrows = false,
    this.onPan,
    this.mapRotation = 0,
  });

  /// Mostra o nasconde i parcheggi per disabili della zona inquadrata.
  final VoidCallback? onToggleParking;
  final bool showsParking;
  final bool isLoadingParking;

  /// Pulsante della bussola, sopra lo zoom; `null` per nasconderlo.
  final Widget? compass;

  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;

  /// Livello di zoom arrotondato, letto dal lettore di schermo con i
  /// pulsanti + e − (e dalla prova nel browser).
  final int? zoomLevel;
  final VoidCallback onLocate;
  final bool isLocating;

  /// Segnala un ostacolo senza dover tenere premuto sulla mappa.
  final VoidCallback? onReport;

  /// Segnala un ostacolo dicendone il tipo; `null` se il browser non ha il
  /// riconoscimento vocale.
  final VoidCallback? onVoiceReport;

  /// Il microfono sta ascoltando.
  final bool isListening;

  /// Falso allo zoom massimo (minimo): il pulsante + (−) è disattivato e il
  /// lettore di schermo lo dice.
  final bool canZoomIn;
  final bool canZoomOut;

  /// Frecce per spostare la mappa senza trascinarla, a sinistra dello zoom.
  final bool showPanArrows;

  /// Frecce in una riga invece che a croce (vedi [placePanPad]).
  final bool compactPanArrows;
  final ValueChanged<PanDirection>? onPan;

  /// Rotazione della mappa in gradi: le frecce indicano i punti cardinali
  /// veri, come l'ago della bussola.
  final double mapRotation;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    BoxDecoration decoration() => BoxDecoration(
      color: colors.surface,
      border: Border.all(color: colors.border),
      borderRadius: BorderRadius.circular(8),
      boxShadow: softShadow(colors),
    );
    final Widget zoom = Container(
      clipBehavior: Clip.antiAlias,
      decoration: decoration(),
      child: Semantics(
        container: true,
        label: zoomLevel == null ? null : 'Livello di zoom $zoomLevel',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MapControlButton(
              icon: Icons.add_rounded,
              onPressed: canZoomIn ? onZoomIn : null,
              tooltip: canZoomIn ? 'Ingrandisci' : 'Ingrandisci (zoom massimo)',
              semanticLabel: 'Ingrandisci',
            ),
            Divider(height: 1, thickness: 1, color: colors.border),
            MapControlButton(
              icon: Icons.remove_rounded,
              onPressed: canZoomOut ? onZoomOut : null,
              tooltip: canZoomOut ? 'Riduci' : 'Riduci (zoom minimo)',
              semanticLabel: 'Riduci',
            ),
          ],
        ),
      ),
    );
    final pan = onPan;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (compass != null) ...[compass!, const SizedBox(height: 8)],
        if (showPanArrows && pan != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MapPanPad(
                onPan: pan,
                mapRotation: mapRotation,
                compact: compactPanArrows,
              ),
              const SizedBox(width: 8),
              zoom,
            ],
          )
        else
          zoom,
        const SizedBox(height: 8),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: decoration(),
          child: MapControlButton(
            icon: Icons.my_location_rounded,
            onPressed: onLocate,
            tooltip: 'La mia posizione',
            isLoading: isLocating,
            color: AppPalette.primary,
          ),
        ),
        if (onToggleParking != null) ...[
          const SizedBox(height: 8),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: decoration().copyWith(
              color: showsParking ? AppPalette.parkingBlue : null,
            ),
            child: MapControlButton(
              icon: Icons.local_parking_rounded,
              onPressed: onToggleParking!,
              tooltip: showsParking
                  ? 'Nascondi i parcheggi per disabili'
                  : 'Mostra i parcheggi per disabili',
              isLoading: isLoadingParking,
              color: showsParking ? Colors.white : AppPalette.parkingBlue,
            ),
          ),
        ],
        if (onReport != null) ...[
          const SizedBox(height: 8),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: decoration(),
            child: MapControlButton(
              icon: Icons.add_location_alt_outlined,
              onPressed: onReport!,
              tooltip: 'Segnala un ostacolo qui',
            ),
          ),
        ],
        if (onVoiceReport != null) ...[
          const SizedBox(height: 8),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: decoration(),
            child: MapControlButton(
              icon: Icons.mic_none_rounded,
              onPressed: onVoiceReport!,
              tooltip: 'Segnala un ostacolo a voce',
              isLoading: isListening,
              color: AppPalette.primary,
            ),
          ),
        ],
      ],
    );
  }
}

class MapControlButton extends StatelessWidget {
  const MapControlButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.isLoading = false,
    this.color,
    this.size = 32,
    this.iconSize = 20,
    this.iconAngle = 0,
    this.semanticLabel,
  });

  final IconData icon;

  /// `null` per disattivare il pulsante: l'icona si spegne e il lettore di
  /// schermo lo annuncia come disattivato.
  final VoidCallback? onPressed;
  final String tooltip;
  final bool isLoading;
  final Color? color;

  /// Lato del pulsante in pixel logici.
  final double size;
  final double iconSize;

  /// Rotazione dell'icona in radianti.
  final double iconAngle;

  /// Etichetta per il lettore di schermo, se diversa dal [tooltip].
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final enabled = onPressed != null;
    final foreground = enabled
        ? (color ?? colors.textPrimary)
        : colors.textTertiary;
    final Widget child = isLoading
        ? SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: foreground),
          )
        : iconAngle == 0
        ? Icon(icon, color: foreground, size: iconSize)
        : Transform.rotate(
            angle: iconAngle,
            child: Icon(icon, color: foreground, size: iconSize),
          );
    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticLabel ?? tooltip,
      excludeSemantics: true,
      onTap: onPressed,
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Center(child: child),
          ),
        ),
      ),
    );
  }
}

/// Quattro frecce a croce per spostare la mappa a nord, sud, est e ovest
/// senza trascinarla: utili con un tremore, con una mano sola o con Switch
/// Access. Ogni freccia è grande 48 x 48 dp, la misura minima dei tocchi.
/// Nessuna animazione: lo spostamento della mappa segue «Riduci movimento».
class MapPanPad extends StatelessWidget {
  const MapPanPad({
    super.key,
    required this.onPan,
    this.mapRotation = 0,
    this.compact = false,
  });

  final ValueChanged<PanDirection> onPan;

  /// Rotazione della mappa in gradi (quella di flutter_map).
  final double mapRotation;

  /// Le quattro frecce in una riga (ovest, nord, sud, est), alta una sola
  /// freccia: per gli schermi dove la croce non ci sta.
  final bool compact;

  /// Lato di una freccia in pixel logici.
  static const double cell = 48;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final angle = mapRotation * math.pi / 180;
    Widget arrow(PanDirection direction, IconData icon) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        boxShadow: softShadow(colors),
      ),
      child: Material(
        color: colors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: colors.border),
        ),
        child: MapControlButton(
          icon: icon,
          size: cell,
          iconSize: 24,
          iconAngle: angle,
          onPressed: () => onPan(direction),
          tooltip: 'Sposta a ${direction.label}',
          semanticLabel: 'Sposta la mappa a ${direction.label}',
        ),
      ),
    );

    if (compact) {
      return Semantics(
        container: true,
        label: 'Spostamento della mappa',
        child: SizedBox(
          width: cell * 4,
          height: cell,
          child: Row(
            children: [
              for (final (direction, icon) in const [
                (PanDirection.west, Icons.keyboard_arrow_left_rounded),
                (PanDirection.north, Icons.keyboard_arrow_up_rounded),
                (PanDirection.south, Icons.keyboard_arrow_down_rounded),
                (PanDirection.east, Icons.keyboard_arrow_right_rounded),
              ])
                SizedBox(
                  width: cell,
                  height: cell,
                  child: arrow(direction, icon),
                ),
            ],
          ),
        ),
      );
    }

    // Ordine di lettura: nord, ovest, est, sud (dall'alto in basso e da
    // sinistra a destra, come sono sullo schermo).
    return Semantics(
      container: true,
      label: 'Spostamento della mappa',
      child: SizedBox(
        width: cell * 3,
        height: cell * 3,
        child: Stack(
          children: [
            Positioned(
              left: cell,
              top: 0,
              width: cell,
              height: cell,
              child: arrow(
                PanDirection.north,
                Icons.keyboard_arrow_up_rounded,
              ),
            ),
            Positioned(
              left: 0,
              top: cell,
              width: cell,
              height: cell,
              child: arrow(
                PanDirection.west,
                Icons.keyboard_arrow_left_rounded,
              ),
            ),
            Positioned(
              left: cell * 2,
              top: cell,
              width: cell,
              height: cell,
              child: arrow(
                PanDirection.east,
                Icons.keyboard_arrow_right_rounded,
              ),
            ),
            Positioned(
              left: cell,
              top: cell * 2,
              width: cell,
              height: cell,
              child: arrow(
                PanDirection.south,
                Icons.keyboard_arrow_down_rounded,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Forma delle frecce sulla mappa: a croce, in una riga o nascoste.
enum PanPadLayout { cross, row, hidden }

/// Misure dei controlli a destra della mappa ([MapControls]), per sapere
/// quanto spazio occupano senza disegnarli.
abstract final class MapControlsMetrics {
  /// Spazio tra un gruppo e l'altro.
  static const double gap = 8;

  /// Un pulsante da 32 dp con il bordo di 1 dp.
  static const double button = 34;

  /// I pulsanti + e −, il divisore e il bordo.
  static const double zoomGroup = 67;

  /// Il pulsante della bussola.
  static const double compass = 44;

  /// La croce delle frecce (3 x 48 dp).
  static const double cross = MapPanPad.cell * 3;

  /// Le frecce in una riga (4 x 48 dp).
  static const double row = MapPanPad.cell * 4;

  /// Altezza della colonna senza frecce: bussola (se c'è), zoom e
  /// [buttons] pulsanti sotto lo zoom.
  static double columnHeight({required bool compass, required int buttons}) =>
      (compass ? MapControlsMetrics.compass + gap : 0.0) +
      zoomGroup +
      belowZoom(buttons);

  /// Altezza dei [buttons] pulsanti sotto lo zoom, spazi compresi.
  static double belowZoom(int buttons) => buttons * (gap + button);
}

/// Dove mettere le frecce e quanto spazio lasciare a destra alle schede in
/// basso a sinistra (avvisi, «Riprendi il viaggio») perché non le coprano.
class PanPadPlacement {
  const PanPadPlacement(this.layout, this.cardRightInset);

  final PanPadLayout layout;
  final double cardRightInset;

  @override
  String toString() => 'PanPadPlacement($layout, $cardRightInset)';
}

/// Sceglie la forma delle frecce che ci sta nello schermo [screen].
///
/// La colonna dei controlli parte da [controlsBottom] (distanza dal fondo)
/// e non deve salire oltre [topReserved] (il fondo della barra in alto e
/// della ricerca). La croce aggiunge altezza alla colonna; la riga di
/// quattro frecce sta accanto allo zoom senza alzarla ma è più larga. Se
/// nessuna delle due ci sta, le frecce si nascondono: mai bersagli sotto i
/// 48 dp.
///
/// Con le frecce visibili, una scheda in basso a sinistra che sale fino
/// all'altezza delle frecce ([bottomCardTop], dall'alto dello schermo) si
/// stringe a sinistra delle frecce, ma resta larga almeno [minCardWidth]:
/// se con la croce non ci sta si prova la riga, e se non basta neanche
/// quella le frecce si nascondono finché la scheda è visibile.
PanPadPlacement placePanPad({
  required Size screen,
  required double topReserved,
  required double controlsBottom,
  required bool compass,
  required int buttons,
  double? bottomCardTop,
  double margin = 12,
  double defaultCardInset = 64,
  double minCardWidth = 280,
}) {
  const gap = MapControlsMetrics.gap;
  const zoomWidth = MapControlsMetrics.button;
  const crossWidth = MapControlsMetrics.cross + gap + zoomWidth;
  const rowWidth = MapControlsMetrics.row + gap + zoomWidth;
  const crossExtra = MapControlsMetrics.cross - MapControlsMetrics.zoomGroup;
  final base = MapControlsMetrics.columnHeight(
    compass: compass,
    buttons: buttons,
  );
  final available = screen.height - topReserved - controlsBottom;
  // Il fondo della riga con frecce e zoom, dall'alto dello schermo.
  final padBottom =
      screen.height - controlsBottom - MapControlsMetrics.belowZoom(buttons);
  final card = bottomCardTop;
  final cardReachesPad = card != null && card < padBottom;

  // Prima la croce, poi la riga: la prima che ci sta in altezza e in
  // larghezza e lascia alla scheda in basso abbastanza spazio.
  for (final (layout, width, height) in const [
    (PanPadLayout.cross, crossWidth, crossExtra),
    (PanPadLayout.row, rowWidth, 0.0),
  ]) {
    if (base + height > available || width + 2 * margin > screen.width) {
      continue;
    }
    if (!cardReachesPad) return PanPadPlacement(layout, defaultCardInset);
    final inset = math.max(defaultCardInset, margin + width + gap);
    if (screen.width - margin - inset >= minCardWidth) {
      return PanPadPlacement(layout, inset);
    }
  }
  return PanPadPlacement(PanPadLayout.hidden, defaultCardInset);
}

/// Etichette brevi dei filtri per categoria.
const Map<String, String> _shortCategoryLabels = {
  'Dislivello e pavimentazione': 'Dislivelli',
  'Ingresso e passaggio': 'Passaggi',
  'Ostacoli temporanei': 'Temporanei',
};

const Map<String, IconData> _filterIcons = {
  'Tutti': Icons.tune_rounded,
  'Dislivello e pavimentazione': Icons.stairs_rounded,
  'Ingresso e passaggio': Icons.meeting_room_outlined,
  'Sicurezza': Icons.shield_outlined,
  'Ostacoli temporanei': Icons.construction_rounded,
};

/// Filtri orizzontali per mostrare solo una categoria di ostacoli.
class CategoryFilterBar extends StatelessWidget {
  const CategoryFilterBar({
    super.key,
    required this.categories,
    required this.selected,
    required this.countFor,
    required this.onSelected,
  });

  final List<String> categories;
  final String selected;
  final int Function(String category) countFor;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return SizedBox(
      height: 32,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.zero,
        itemCount: categories.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final category = categories[index];
          final isSelected = category == selected;
          final count = countFor(category);
          final label = _shortCategoryLabels[category] ?? category;
          return GestureDetector(
            onTap: () => onSelected(category),
            child: AnimatedContainer(
              duration: AppMotion.of(context, AppMotion.quick),
              curve: AppMotion.curve,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: isSelected ? AppPalette.primary : colors.surface,
                border: Border.all(
                  color: isSelected ? AppPalette.primary : colors.border,
                ),
                borderRadius: BorderRadius.circular(999),
                boxShadow: [
                  BoxShadow(
                    color: colors.shadow,
                    offset: const Offset(0, 4),
                    blurRadius: 12,
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _filterIcons[category] ?? Icons.place_outlined,
                    color: isSelected ? Colors.white : colors.textSecondary,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: textTheme.titleSmall?.copyWith(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: isSelected ? Colors.white : colors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? Colors.white.withValues(alpha: 0.22)
                          : colors.surfaceMuted,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$count',
                      style: textTheme.labelSmall?.copyWith(
                        color: isSelected ? Colors.white : colors.textSecondary,
                        letterSpacing: 0,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Suggerimento "Tieni premuto sulla mappa per segnalare un ostacolo".
class ReportHint extends StatelessWidget {
  const ReportHint({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      constraints: const BoxConstraints(maxWidth: 440),
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(999),
        boxShadow: softShadow(colors),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: colors.primarySoft,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.touch_app_rounded,
              size: 15,
              color: AppPalette.primary,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              'Tieni premuto sulla mappa per segnalare un ostacolo',
              maxLines: 2,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors.textSecondary),
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: onClose,
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: Icon(
                Icons.close_rounded,
                color: colors.textTertiary,
                size: 16,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Segnaposto di partenza/arrivo con la punta a forma di goccia.
class RouteEndpointMarker extends StatelessWidget {
  const RouteEndpointMarker({
    super.key,
    required this.color,
    required this.icon,
    required this.label,
    this.selected = false,
    this.saved = false,
  });

  final Color color;
  final IconData icon;

  /// "Partenza" o "Arrivo", per i lettori di schermo.
  final String label;

  /// Il luogo aperto nella sua scheda: il lettore di schermo dice
  /// «selezionato».
  final bool selected;

  /// Il punto è tra i luoghi salvati: il lettore di schermo dice «salvato».
  final bool saved;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: markerSemanticsLabel(label, selected: selected, saved: saved),
      selected: selected ? true : null,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  offset: const Offset(0, 3),
                  blurRadius: 8,
                ),
              ],
            ),
            child: Icon(icon, color: Colors.white, size: 17),
          ),
          Transform.translate(
            offset: const Offset(0, -3),
            child: CustomPaint(
              size: const Size(12, 9),
              painter: _PinTipPainter(color),
            ),
          ),
        ],
      ),
    );
  }
}

class _PinTipPainter extends CustomPainter {
  _PinTipPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final outer = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width / 2, size.height)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawShadow(outer, Colors.black.withValues(alpha: 0.4), 2, false);
    canvas.drawPath(outer, Paint()..color = Colors.white);

    final inner = Path()
      ..moveTo(2.5, 0)
      ..lineTo(size.width / 2, size.height - 3)
      ..lineTo(size.width - 2.5, 0)
      ..close();
    canvas.drawPath(inner, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_PinTipPainter oldDelegate) => oldDelegate.color != color;
}

/// Punto blu pulsante con la posizione dell'utente.
class UserLocationDot extends StatefulWidget {
  const UserLocationDot({super.key, this.heading});

  /// Dove si guarda, in gradi dal nord: disegna il cono azzurro come in
  /// Google Maps. Il segnaposto gira con la mappa, quindi il cono punta
  /// sempre nella direzione giusta anche a mappa ruotata.
  final double? heading;

  @override
  State<UserLocationDot> createState() => _UserLocationDotState();
}

class _UserLocationDotState extends State<UserLocationDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Niente pulsazione se l'utente ha chiesto di ridurre le animazioni.
    if (MediaQuery.of(context).disableAnimations) {
      _controller
        ..stop()
        ..value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final heading = widget.heading;
    return Semantics(
      label: heading == null
          ? 'La tua posizione'
          : 'La tua posizione, guardi verso ${compassPointName(heading)}',
      excludeSemantics: true,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final t = _controller.value;
          final size = 12 + 28 * t;
          return Stack(
            alignment: Alignment.center,
            children: [
              if (heading != null)
                Transform.rotate(
                  angle: heading * math.pi / 180,
                  child: const CustomPaint(
                    size: Size(72, 72),
                    painter: _HeadingConePainter(AppPalette.userBlue),
                  ),
                ),
              Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: AppPalette.userBlue.withValues(alpha: (1 - t) * 0.28),
                  shape: BoxShape.circle,
                ),
              ),
              child!,
            ],
          );
        },
        child: Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: AppPalette.userBlue,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.3),
                offset: const Offset(0, 2),
                blurRadius: 6,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cono che parte dal centro e si apre verso l'alto (il nord prima della
/// rotazione), sfumando verso l'esterno.
class _HeadingConePainter extends CustomPainter {
  const _HeadingConePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width / 2;
    const half = 32 * math.pi / 180;
    final path = Path()
      ..moveTo(center.dx, center.dy)
      ..arcTo(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2 - half,
        2 * half,
        false,
      )
      ..close();
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [color.withValues(alpha: 0.45), color.withValues(alpha: 0)],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_HeadingConePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// "nord", "nord-est"… per i lettori di schermo.
String compassPointName(double heading) {
  const names = [
    'nord',
    'nord-est',
    'est',
    'sud-est',
    'sud',
    'sud-ovest',
    'ovest',
    'nord-ovest',
  ];
  final index = (((heading % 360) + 360) % 360 / 45).round() % 8;
  return names[index];
}

/// Pulsante della bussola: l'ago indica il nord della mappa. Toccandolo la
/// mappa passa da "nord in alto" a "direzione in alto" e viceversa.
class CompassButton extends StatelessWidget {
  const CompassButton({
    super.key,
    required this.mapRotation,
    required this.headingUp,
    this.rotated = false,
    required this.onPressed,
  });

  /// Rotazione della mappa in gradi (quella di flutter_map).
  final double mapRotation;
  final bool headingUp;

  /// Mappa girata a mano, senza seguire la direzione dell'utente: il tocco
  /// riporta il nord in alto.
  final bool rotated;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final label = headingUp
        ? 'Mappa orientata nella tua direzione. Tocca per tenere il nord in alto'
        : rotated
        ? 'Mappa ruotata. Tocca per riportare il nord in alto'
        : 'Mappa con il nord in alto. Tocca per orientarla nella tua direzione';
    return Semantics(
      button: true,
      toggled: headingUp,
      label: label,
      excludeSemantics: true,
      onTap: onPressed,
      child: Tooltip(
        message: headingUp || rotated
            ? 'Nord in alto'
            : 'Orienta nella tua direzione',
        child: Material(
          color: colors.surface,
          shape: CircleBorder(side: BorderSide(color: colors.border)),
          elevation: 2,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Transform.rotate(
                angle: mapRotation * math.pi / 180,
                child: CustomPaint(
                  painter: _CompassNeedlePainter(
                    north: AppPalette.primary,
                    south: colors.textTertiary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CompassNeedlePainter extends CustomPainter {
  const _CompassNeedlePainter({required this.north, required this.south});

  final Color north;
  final Color south;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    const w = 6.0, h = 14.0;
    canvas.drawPath(
      Path()
        ..moveTo(c.dx, c.dy - h)
        ..lineTo(c.dx + w, c.dy)
        ..lineTo(c.dx - w, c.dy)
        ..close(),
      Paint()..color = north,
    );
    canvas.drawPath(
      Path()
        ..moveTo(c.dx, c.dy + h)
        ..lineTo(c.dx + w, c.dy)
        ..lineTo(c.dx - w, c.dy)
        ..close(),
      Paint()..color = south,
    );
  }

  @override
  bool shouldRepaint(_CompassNeedlePainter oldDelegate) =>
      oldDelegate.north != north || oldDelegate.south != south;
}

/// Icona di un ostacolo sulla mappa.
class ObstacleMarker extends StatelessWidget {
  const ObstacleMarker({
    super.key,
    required this.color,
    required this.icon,
    required this.onTap,
    this.label = 'Ostacolo',
    this.count = 1,
  });

  final Color color;
  final IconData icon;
  final VoidCallback onTap;

  /// Descrizione letta dai lettori di schermo.
  final String label;

  /// Quante persone hanno segnalato l'ostacolo: da 2 in su un pallino col
  /// numero sull'icona.
  final int count;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      hint: 'Apri i dettagli',
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: color,
              border: Border.all(color: Colors.white, width: 2),
              borderRadius: BorderRadius.circular(11),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.25),
                  offset: const Offset(0, 2),
                  blurRadius: 6,
                ),
              ],
            ),
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Icon(icon, color: Colors.white, size: 16),
                if (count >= 2)
                  Positioned(
                    top: -9,
                    right: -9,
                    child: Container(
                      constraints: const BoxConstraints(
                        minWidth: 16,
                        minHeight: 16,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: color, width: 1.5),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        count > 9 ? '9+' : '$count',
                        style: TextStyle(
                          color: color,
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          height: 1.1,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Raggruppamento di più ostacoli vicini (ogni gruppo di segnalazioni conta
/// come un ostacolo).
class ClusterBadge extends StatelessWidget {
  const ClusterBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$count ostacoli vicini',
      excludeSemantics: true,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border.all(color: Colors.white, width: 2.5),
          boxShadow: [
            BoxShadow(
              color: AppPalette.primary.withValues(alpha: 0.35),
              offset: const Offset(0, 3),
              blurRadius: 10,
            ),
          ],
          gradient: AppPalette.brandGradient,
          shape: BoxShape.circle,
        ),
        child: Text(
          '$count',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// Numero di segnalazioni di una cella: sotto lo zoom minimo la mappa lo
/// mostra al posto dei singoli ostacoli.
class CellCountMarker extends StatelessWidget {
  const CellCountMarker({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: count == 1
          ? '1 segnalazione in questa zona'
          : '$count segnalazioni in questa zona',
      excludeSemantics: true,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border.all(color: Colors.white, width: 2.5),
          boxShadow: [
            BoxShadow(
              color: AppPalette.primary.withValues(alpha: 0.35),
              offset: const Offset(0, 3),
              blurRadius: 10,
            ),
          ],
          gradient: AppPalette.brandGradient,
          shape: BoxShape.circle,
        ),
        child: Text(
          '$count',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// Segnaposto blu di un parcheggio per persone con disabilità.
class ParkingMarker extends StatelessWidget {
  const ParkingMarker({
    super.key,
    required this.label,
    this.onTap,
    this.isSelected = false,
  });

  final String label;
  final VoidCallback? onTap;

  /// Il parcheggio del percorso scelto, un po' più evidente.
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final marker = Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: AppPalette.parkingBlue,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: isSelected ? AppPalette.offRouteBanner : Colors.white,
          width: isSelected ? 3 : 2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: const Icon(
        Icons.accessible_rounded,
        color: Colors.white,
        size: 17,
      ),
    );
    return Tooltip(
      message: label,
      child: Semantics(
        button: onTap != null,
        selected: isSelected ? true : null,
        label: markerSemanticsLabel(label, selected: isSelected),
        excludeSemantics: true,
        child: onTap == null
            ? marker
            : GestureDetector(onTap: onTap, child: marker),
      ),
    );
  }
}
