import 'package:flutter/material.dart';

import '../models/info_page.dart';
import '../theme/app_theme.dart';
import 'account_sheet.dart';
import 'common.dart';
import 'info_sheet.dart';

/// Barra superiore della mappa: logo, menu informazioni e logout.
class TopBar extends StatelessWidget {
  const TopBar({
    super.key,
    this.onLogout,
    this.onOpenContributions,
    this.onOpenMapAccessibility,
    this.onOpenModeration,
    this.onOpenAccessRequests,
    this.pendingRequests = 0,
    this.onSignIn,
  });

  /// "Esci"; senza (nessun servizio dati, quindi nessun account) mancano
  /// sia "Esci" sia "I tuoi dati".
  final VoidCallback? onLogout;

  /// "Le tue segnalazioni"; senza, il pulsante non c'è.
  final VoidCallback? onOpenContributions;

  /// "Accessibilità della mappa" nel menu; senza, la voce non c'è.
  final VoidCallback? onOpenMapAccessibility;

  /// «Da controllare» nel menu, solo per l'amministratore; senza, la voce
  /// non c'è.
  final VoidCallback? onOpenModeration;

  /// «Richieste di accesso» nel menu, solo per l'amministratore (punto 95);
  /// senza, la voce non c'è.
  final VoidCallback? onOpenAccessRequests;

  /// Quante richieste aspettano: il numero compare nella voce se è > 0.
  final int pendingRequests;

  /// «Accedi» per l'ospite senza account: torna alla schermata di accesso.
  /// Con questo non ci sono "Esci" e "I tuoi dati".
  final VoidCallback? onSignIn;

  /// Valore della voce "Accessibilità della mappa" nel menu.
  static const String mapAccessibilityValue = 'map-a11y';

  /// Valore della voce «Da controllare» nel menu.
  static const String moderationValue = 'moderation';

  /// Valore della voce «Richieste di accesso» nel menu.
  static const String accessRequestsValue = 'access-requests';

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(999),
        boxShadow: softShadow(colors),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const LogoBadge(),
          const SizedBox(width: 8),
          const Wordmark(),
          const SizedBox(width: 12),
          PopupMenuButton<Object>(
            tooltip: 'Informazioni',
            elevation: 8,
            offset: const Offset(0, 44),
            color: colors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: colors.border),
            ),
            onSelected: (value) {
              if (value is InfoPage) {
                showInfoSheet(context, value);
              } else if (value == mapAccessibilityValue) {
                onOpenMapAccessibility?.call();
              } else if (value == moderationValue) {
                onOpenModeration?.call();
              } else if (value == accessRequestsValue) {
                onOpenAccessRequests?.call();
              } else {
                showAccountSheet(context);
              }
            },
            itemBuilder: (context) => [
              for (final page in infoPages)
                PopupMenuItem<Object>(
                  value: page,
                  height: 46,
                  child: _MenuRow(icon: page.icon, text: page.title),
                ),
              if (onOpenMapAccessibility != null)
                PopupMenuItem<Object>(
                  value: mapAccessibilityValue,
                  height: 46,
                  child: const _MenuRow(
                    icon: Icons.accessibility_new_rounded,
                    text: 'Accessibilità della mappa',
                  ),
                ),
              if (onOpenModeration != null)
                PopupMenuItem<Object>(
                  value: moderationValue,
                  height: 46,
                  child: const _MenuRow(
                    icon: Icons.flag_outlined,
                    text: 'Da controllare',
                  ),
                ),
              if (onOpenAccessRequests != null)
                PopupMenuItem<Object>(
                  value: accessRequestsValue,
                  height: 46,
                  child: _MenuRow(
                    icon: Icons.how_to_reg_outlined,
                    text: pendingRequests > 0
                        ? 'Richieste di accesso ($pendingRequests)'
                        : 'Richieste di accesso',
                  ),
                ),
              if (onLogout != null) const PopupMenuDivider(),
              if (onLogout != null)
                PopupMenuItem<Object>(
                  value: 'account',
                  height: 46,
                  child: const _MenuRow(
                    icon: Icons.manage_accounts_outlined,
                    text: 'I tuoi dati',
                  ),
                ),
            ],
            child: CircleIconBadge(
              icon: Icons.info_outline_rounded,
              background: colors.surfaceMuted,
              foreground: colors.textSecondary,
            ),
          ),
          if (onOpenContributions != null) ...[
            const SizedBox(width: 4),
            Tooltip(
              message: 'Le tue segnalazioni',
              child: Semantics(
                button: true,
                label: 'Le tue segnalazioni',
                excludeSemantics: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: onOpenContributions,
                  child: CircleIconBadge(
                    icon: Icons.emoji_events_outlined,
                    background: colors.surfaceMuted,
                    foreground: colors.textSecondary,
                  ),
                ),
              ),
            ),
          ],
          if (onSignIn != null) ...[
            const SizedBox(width: 4),
            Tooltip(
              message: 'Accedi',
              child: Semantics(
                button: true,
                label: 'Accedi',
                excludeSemantics: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: onSignIn,
                  child: CircleIconBadge(
                    icon: Icons.login_rounded,
                    background: colors.surfaceMuted,
                    foreground: colors.textSecondary,
                  ),
                ),
              ),
            ),
          ],
          if (onLogout != null) ...[
            const SizedBox(width: 4),
            Tooltip(
              message: 'Esci',
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: onLogout,
                child: CircleIconBadge(
                  icon: Icons.logout_rounded,
                  background: colors.surfaceMuted,
                  foreground: colors.textSecondary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Voce del menu: icona e testo. Il testo va a capo (al massimo due righe)
/// invece di uscire dal menu con caratteri grandi o schermi stretti.
class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: AppPalette.primary, size: 18),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
      ],
    );
  }
}
