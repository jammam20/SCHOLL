import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

import '../../../app/language_sync.dart';
import '../../../design/driver_design.dart';

import '../../legal/presentation/legal_page.dart';
import '../data/profile_repository.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, required this.user, required this.onSignOut});

  final AppUser user;
  final VoidCallback onSignOut;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  // See parent app's ProfilePage for why this exists: an edit here
  // previously only showed up on every *other* screen, since those read a
  // fresh live stream of their own — this exact page had to wait for the
  // auth stream to round-trip back down through a rebuild from above,
  // which only actually happened after an app restart.
  late String _displayName = widget.user.name;

  @override
  void didUpdateWidget(covariant ProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.user.name != oldWidget.user.name) {
      _displayName = widget.user.name;
    }
  }

  AppUser get user => widget.user;
  VoidCallback get onSignOut => widget.onSignOut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final appColors = context.appColors;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          const S(
            'Profile',
            'الملف الشخصي',
            fr: 'Profil',
            es: 'Perfil',
          ).of(context),
        ),
      ),
      body: ListView(
        // No bottom bar on this page to already clear the gesture-nav
        // inset for it (contrast DriverActionBar's own screens, which add
        // it themselves) — the sign-out button at the end of this list is
        // otherwise the one control on this app most likely to end up
        // sitting under a gesture pill.
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.xl2 + MediaQuery.viewPaddingOf(context).bottom,
        ),
        children: [
          // Identity in a card rather than floating on the page, so this
          // screen is built from the same surface as every other screen in
          // the app instead of being the one page with a bare header.
          DriverSurface(
            elevated: true,
            child: Row(
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [colors.primary, colors.tertiary],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    _displayName.isEmpty ? '?' : _displayName[0].toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (user.email.isNotEmpty)
                        Text(
                          user.email,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: appColors.textSecondary,
                          ),
                        ),
                      const SizedBox(height: AppSpacing.sm),
                      DriverStatusPill(
                        label: const S(
                          'Driver',
                          'سائق',
                          fr: 'Chauffeur',
                          es: 'Conductor',
                        ).of(context),
                        tone: StatusTone.info,
                        icon: Icons.badge_outlined,
                      ),
                    ],
                  ),
                ),
                // A full tap target rather than a 18dp pencil tucked beside
                // the name — this is the only editable thing on the screen.
                SizedBox(
                  width: DriverSizes.tapTarget,
                  height: DriverSizes.tapTarget,
                  child: IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    tooltip: const S(
                      'Edit name',
                      'تعديل الاسم',
                      fr: 'Modifier le nom',
                      es: 'Editar nombre',
                    ).of(context),
                    onPressed: () => _editName(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          DriverSection(
            title: const S(
              'Preferences',
              'التفضيلات',
              fr: 'Préférences',
              es: 'Preferencias',
            ).of(context),
          ),
          const SizedBox(height: AppSpacing.sm),
          DriverSurface(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _SettingRow(
                  icon: Icons.translate_rounded,
                  label: const S(
                    'Language',
                    'اللغة',
                    fr: 'Langue',
                    es: 'Idioma',
                  ).of(context),
                  value: ValueListenableBuilder<Locale>(
                    valueListenable: AppSettings.locale,
                    builder: (context, locale, _) => Text(
                      AppLanguage.fromCode(locale.languageCode).nativeName,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: appColors.textSecondary,
                      ),
                    ),
                  ),
                  onTap: () => showLanguagePickerSheet(
                    context,
                    onChanged: LanguageSync.save,
                  ),
                ),
                const Divider(height: 1),
                _SettingRow(
                  icon: Icons.dark_mode_outlined,
                  label: const S(
                    'Dark mode',
                    'الوضع الليلي',
                    fr: 'Mode sombre',
                    es: 'Modo oscuro',
                  ).of(context),
                  trailing: ValueListenableBuilder<ThemeMode>(
                    valueListenable: AppSettings.themeMode,
                    builder: (context, mode, _) => Switch(
                      value: mode == ThemeMode.dark,
                      onChanged: (_) => AppSettings.toggleTheme(),
                    ),
                  ),
                  onTap: AppSettings.toggleTheme,
                ),
                const Divider(height: 1),
                _SettingRow(
                  icon: Icons.privacy_tip_outlined,
                  label: const S(
                    'Privacy & Terms',
                    'الخصوصية والشروط',
                    fr: 'Confidentialité et conditions',
                    es: 'Privacidad y términos',
                  ).of(context),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const LegalPage()),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          // Signing out ends live tracking for whoever is on the bus, so it
          // is deliberately the quietest control here rather than a filled
          // red slab competing with the trip actions on the other tab.
          SizedBox(
            width: double.infinity,
            child: DriverSecondaryAction(
              label: const S(
                'Sign out',
                'تسجيل الخروج',
                fr: 'Se déconnecter',
                es: 'Cerrar sesión',
              ).of(context),
              icon: Icons.logout_rounded,
              tone: appColors.error,
              onPressed: onSignOut,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editName(BuildContext context) async {
    final controller = TextEditingController(text: _displayName);
    var isSaving = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StatefulBuilder(
        builder: (dialogContext, setState) => AlertDialog(
          title: Text(
            const S(
              'Edit name',
              'تعديل الاسم',
              fr: 'Modifier le nom',
              es: 'Editar nombre',
            ).of(dialogContext),
          ),
          content: TextField(
            controller: controller,
            autofocus: true,
            enabled: !isSaving,
          ),
          actions: [
            TextButton(
              onPressed: isSaving
                  ? null
                  : () => Navigator.pop(dialogContext, false),
              child: Text(
                const S(
                  'Cancel',
                  'إلغاء',
                  fr: 'Annuler',
                  es: 'Cancelar',
                ).of(dialogContext),
              ),
            ),
            AppButton.primary(
              label: const S(
                'Save',
                'حفظ',
                fr: 'Enregistrer',
                es: 'Guardar',
              ).of(dialogContext),
              loading: isSaving,
              onPressed: () async {
                final name = controller.text.trim();
                if (name.isEmpty) return;
                setState(() => isSaving = true);
                try {
                  await ProfileRepository().updateName(
                    schoolId: user.schoolId,
                    name: name,
                  );
                  if (dialogContext.mounted) {
                    Navigator.pop(dialogContext, true);
                  }
                } catch (_) {
                  if (dialogContext.mounted) {
                    setState(() => isSaving = false);
                    AppSnackbar.error(
                      dialogContext,
                      const S(
                        "Couldn't save your name — try again.",
                        'تعذّر حفظ اسمك — حاول مرة أخرى.',
                        fr:
                            "Impossible d'enregistrer votre nom — "
                            'réessayez.',
                        es:
                            'No se pudo guardar tu nombre — inténtalo '
                            'de nuevo.',
                      ).of(dialogContext),
                    );
                  }
                }
              },
            ),
          ],
        ),
      ),
    );

    final savedName = controller.text.trim();
    controller.dispose();
    if (saved == true && context.mounted) {
      setState(() => _displayName = savedName);
      AppSnackbar.success(
        context,
        const S(
          'Name updated',
          'تم تحديث الاسم',
          fr: 'Nom mis à jour',
          es: 'Nombre actualizado',
        ).of(context),
      );
    }
  }
}

/// One settings row, at the height every other list row in this app uses.
///
/// Replaces `ListTile`, whose default height is tuned for a phone held
/// still: [DriverSizes.listRow] is the floor used across the driver app so
/// a row is hittable from the driver's seat.
class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.value,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// The current setting, shown under the label.
  final Widget? value;

  /// Replaces the default chevron — a switch, for a row that toggles.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;

    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: DriverSizes.listRow),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              Icon(icon, color: colors.textSecondary),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    ?value,
                  ],
                ),
              ),
              trailing ??
                  Icon(Icons.chevron_right_rounded, color: colors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}
