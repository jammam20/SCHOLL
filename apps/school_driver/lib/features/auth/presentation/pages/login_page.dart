import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:school_shared/school_shared.dart';

import '../../../../design/driver_design.dart';

import '../../../home/presentation/driver_home_page.dart';
import '../../data/firebase_auth_repository.dart';
import '../auth_failure_message.dart';
import '../cubit/auth_cubit.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _schoolCode = TextEditingController();
  bool _registering = false;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _schoolCode.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_form.currentState?.validate() ?? false)) return;
    final auth = context.read<AuthCubit>();
    _registering
        ? auth.register(
            _name.text,
            _email.text,
            _password.text,
            _schoolCode.text,
          )
        : auth.signIn(_email.text, _password.text);
  }

  @override
  Widget build(BuildContext context) => BlocBuilder<AuthCubit, AuthState>(
    builder: (context, state) {
      // DriverHomePage brings its own full-screen Scaffold (app bar + trip
      // list), so it must not be nested inside the sign-in form's centered,
      // width-constrained box below — it needs the whole screen.
      if (state is AuthSignedIn) {
        return DriverHomePage(
          user: state.user,
          onSignOut: context.read<AuthCubit>().signOut,
        );
      }

      final colors = Theme.of(context).colorScheme;

      return Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      colors.primary.withValues(alpha: 0.10),
                      Theme.of(context).scaffoldBackgroundColor,
                    ],
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpacing.xl2),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: DriverSurface(
                      elevated: true,
                      padding: const EdgeInsets.all(AppSpacing.xl2),
                      child: switch (state) {
                        AuthPendingApproval() => _StatusCard(
                          icon: Icons.hourglass_top,
                          tone: StatusTone.warning,
                          badgeLabel: const S(
                            'Pending approval',
                            'قيد الموافقة',
                            fr: 'Approbation en attente',
                            es: 'Aprobación pendiente',
                          ).of(context),
                          title: const S(
                            'Waiting for approval',
                            'في انتظار الموافقة',
                            fr: "En attente d'approbation",
                            es: 'Esperando aprobación',
                          ).of(context),
                          message: const S(
                            'Your driver account is registered but still '
                                'needs to be approved by your school '
                                'administrator. Check back soon.',
                            'حسابك مسجل بس لسه محتاج موافقة من أدمن '
                                'مدرستك. ارجع تشيك تاني كمان شوية.',
                            fr:
                                'Votre compte chauffeur est enregistré, '
                                "mais doit encore être approuvé par "
                                "l'administrateur de votre école. "
                                'Revenez bientôt.',
                            es:
                                'Tu cuenta de conductor está registrada, '
                                'pero aún debe ser aprobada por el '
                                'administrador de tu escuela. Vuelve a '
                                'consultar pronto.',
                          ).of(context),
                          onSignOut: context.read<AuthCubit>().signOut,
                        ),
                        AuthRejected(:final user) => _StatusCard(
                          icon: Icons.block,
                          tone: StatusTone.error,
                          badgeLabel: const S(
                            'Rejected',
                            'مرفوض',
                            fr: 'Rejeté',
                            es: 'Rechazado',
                          ).of(context),
                          title: const S(
                            'Registration rejected',
                            'تم رفض التسجيل',
                            fr: 'Inscription refusée',
                            es: 'Registro rechazado',
                          ).of(context),
                          message: user.rejectionReason?.isNotEmpty == true
                              ? S(
                                  'Your school administrator did not '
                                      'approve this account: '
                                      '${user.rejectionReason}',
                                  'أدمن مدرستك متمش موافقته على الحساب '
                                      'ده: ${user.rejectionReason}',
                                  fr:
                                      "L'administrateur de votre école "
                                      "n'a pas approuvé ce compte : "
                                      '${user.rejectionReason}',
                                  es:
                                      'El administrador de tu escuela no '
                                      'aprobó esta cuenta: '
                                      '${user.rejectionReason}',
                                ).of(context)
                              : const S(
                                  'Your school administrator did not '
                                      'approve this account. Contact '
                                      'your school for help.',
                                  'أدمن مدرستك متمش موافقته على الحساب '
                                      'ده. كلّم مدرستك.',
                                  fr:
                                      "L'administrateur de votre école "
                                      "n'a pas approuvé ce compte. "
                                      'Contactez votre école pour '
                                      "obtenir de l'aide.",
                                  es:
                                      'El administrador de tu escuela no '
                                      'aprobó esta cuenta. Contacta a tu '
                                      'escuela para obtener ayuda.',
                                ).of(context),
                          onSignOut: context.read<AuthCubit>().signOut,
                        ),
                        AuthDisabled() => _StatusCard(
                          icon: Icons.pause_circle_outline,
                          tone: StatusTone.neutral,
                          badgeLabel: const S(
                            'Disabled',
                            'متوقف',
                            fr: 'Désactivé',
                            es: 'Desactivada',
                          ).of(context),
                          title: const S(
                            'Account disabled',
                            'الحساب متوقف',
                            fr: 'Compte désactivé',
                            es: 'Cuenta desactivada',
                          ).of(context),
                          message: const S(
                            'Your account has been disabled. Contact your '
                                'school administrator for help.',
                            'حسابك متوقف. كلّم أدمن مدرستك.',
                            fr:
                                'Votre compte a été désactivé. Contactez '
                                "l'administrateur de votre école pour "
                                "obtenir de l'aide.",
                            es:
                                'Tu cuenta ha sido desactivada. Contacta '
                                'al administrador de tu escuela para '
                                'obtener ayuda.',
                          ).of(context),
                          onSignOut: context.read<AuthCubit>().signOut,
                        ),
                        _ => _SignInForm(
                          formKey: _form,
                          name: _name,
                          email: _email,
                          password: _password,
                          schoolCode: _schoolCode,
                          registering: _registering,
                          state: state,
                          onSubmit: _submit,
                          onToggleRegistering: () =>
                              setState(() => _registering = !_registering),
                        ),
                      },
                    ),
                  ),
                ),
              ),
            ),
            // A sibling of the SafeArea above, not a child of it — a fixed
            // `top: AppSpacing.md` offset from the Stack's own edge, not
            // from the status bar, so this floated under/behind the status
            // bar on any device whose bar is taller than that offset. Its
            // own SafeArea (top only; the corner already clears the sides)
            // keeps it below the bar regardless of device.
            PositionedDirectional(
              top: 0,
              end: AppSpacing.md,
              child: SafeArea(
                bottom: false,
                left: false,
                right: false,
                minimum: const EdgeInsets.only(top: AppSpacing.md),
                child: const _TopControls(),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _TopControls extends StatelessWidget {
  const _TopControls();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton.filledTonal(
          tooltip: const S(
            'Language',
            'اللغة',
            fr: 'Langue',
            es: 'Idioma',
          ).of(context),
          onPressed: () => showLanguagePickerSheet(context),
          icon: const Icon(Icons.translate),
        ),
        const SizedBox(width: AppSpacing.sm),
        ValueListenableBuilder<ThemeMode>(
          valueListenable: AppSettings.themeMode,
          builder: (context, mode, _) => IconButton.filledTonal(
            tooltip: const S(
              'Theme',
              'المظهر',
              fr: 'Thème',
              es: 'Tema',
            ).of(context),
            onPressed: AppSettings.toggleTheme,
            icon: Icon(
              mode == ThemeMode.dark ? Icons.light_mode : Icons.dark_mode,
            ),
          ),
        ),
      ],
    );
  }
}

/// Sign-in and registration, sharing one form because the driver switches
/// between them with a single toggle.
///
/// Stateful only to own the password's show/hide state: a driver typing an
/// obscured password on a phone keyboard with no way to check it is the
/// most common reason a correct password is entered wrong three times.
class _SignInForm extends StatefulWidget {
  const _SignInForm({
    required this.formKey,
    required this.name,
    required this.email,
    required this.password,
    required this.schoolCode,
    required this.registering,
    required this.state,
    required this.onSubmit,
    required this.onToggleRegistering,
  });

  final GlobalKey<FormState> formKey;
  final TextEditingController name;
  final TextEditingController email;
  final TextEditingController password;
  final TextEditingController schoolCode;
  final bool registering;
  final AuthState state;
  final VoidCallback onSubmit;
  final VoidCallback onToggleRegistering;

  @override
  State<_SignInForm> createState() => _SignInFormState();
}

class _SignInFormState extends State<_SignInForm> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final registering = widget.registering;
    final state = widget.state;
    final loading = state is AuthLoading;

    return Form(
      key: widget.formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [theme.colorScheme.primary, theme.colorScheme.tertiary],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(AppRadius.lg),
            ),
            child: const Icon(
              Icons.local_shipping,
              color: Colors.white,
              size: 32,
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          Text(
            const S(
              'Jammam Driver',
              'تطبيق السواق',
              fr: 'Jammam Driver',
              es: 'Jammam Driver',
            ).of(context),
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            registering
                ? const S(
                    'Create your driver account',
                    'اعمل حسابك كسواق',
                    fr: 'Créez votre compte chauffeur',
                    es: 'Crea tu cuenta de conductor',
                  ).of(context)
                : const S(
                    'Welcome back',
                    'أهلاً بيك تاني',
                    fr: 'Content de vous revoir',
                    es: 'Bienvenido de nuevo',
                  ).of(context),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xl2),
          if (registering) ...[
            TextFormField(
              controller: widget.name,
              autofocus: true,
              decoration: InputDecoration(
                labelText: const S(
                  'Full name',
                  'الاسم بالكامل',
                  fr: 'Nom complet',
                  es: 'Nombre completo',
                ).of(context),
                prefixIcon: const Icon(Icons.person_outline),
              ),
              validator: (v) => (v ?? '').trim().isEmpty
                  ? const S(
                      'Enter your name',
                      'اكتب اسمك',
                      fr: 'Entrez votre nom',
                      es: 'Ingresa tu nombre',
                    ).of(context)
                  : null,
            ),
            const SizedBox(height: AppSpacing.lg),
            TextFormField(
              controller: widget.schoolCode,
              decoration: InputDecoration(
                labelText: const S(
                  'School code',
                  'كود المدرسة',
                  fr: "Code de l'école",
                  es: 'Código de la escuela',
                ).of(context),
                prefixIcon: const Icon(Icons.badge_outlined),
              ),
              validator: (v) => (v ?? '').trim().isEmpty
                  ? const S(
                      'Enter your school code',
                      'اكتب كود مدرستك',
                      fr: "Entrez le code de votre école",
                      es: 'Ingresa el código de tu escuela',
                    ).of(context)
                  : null,
            ),
            const SizedBox(height: AppSpacing.lg),
          ],
          TextFormField(
            controller: widget.email,
            autofocus: !registering,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              labelText: const S(
                'Email',
                'الإيميل',
                fr: 'E-mail',
                es: 'Correo electrónico',
              ).of(context),
              prefixIcon: const Icon(Icons.mail_outline),
            ),
            validator: (v) => (v ?? '').contains('@')
                ? null
                : const S(
                    'Enter a valid email',
                    'اكتب إيميل صحيح',
                    fr: 'Entrez un e-mail valide',
                    es: 'Ingresa un correo válido',
                  ).of(context),
          ),
          const SizedBox(height: AppSpacing.lg),
          TextFormField(
            controller: widget.password,
            obscureText: _obscure,
            decoration: InputDecoration(
              labelText: const S(
                'Password',
                'كلمة السر',
                fr: 'Mot de passe',
                es: 'Contraseña',
              ).of(context),
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(
                  _obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                tooltip: _obscure
                    ? const S(
                        'Show password',
                        'إظهار كلمة السر',
                        fr: 'Afficher le mot de passe',
                        es: 'Mostrar contraseña',
                      ).of(context)
                    : const S(
                        'Hide password',
                        'إخفاء كلمة السر',
                        fr: 'Masquer le mot de passe',
                        es: 'Ocultar contraseña',
                      ).of(context),
              ),
            ),
            validator: (v) => registering
                ? ((v ?? '').length >= 8
                      ? null
                      : const S(
                          'Use at least 8 characters',
                          'لازم 8 حروف على الأقل',
                          fr: 'Utilisez au moins 8 caractères',
                          es: 'Usa al menos 8 caracteres',
                        ).of(context))
                : ((v ?? '').isEmpty
                      ? const S(
                          'Enter your password',
                          'اكتب كلمة السر',
                          fr: 'Entrez votre mot de passe',
                          es: 'Ingresa tu contraseña',
                        ).of(context)
                      : null),
          ),
          // The failure is said above the button that caused it rather than
          // below the two link-buttons at the bottom, where a driver who
          // just tapped "Sign in" was not looking.
          if (state is AuthSignedOut && state.code != null) ...[
            const SizedBox(height: AppSpacing.lg),
            DriverAlertBanner(
              level: DriverAlertLevel.critical,
              title: const S(
                "Couldn't sign you in",
                'متعرفناش ندخّلك',
                fr: 'Connexion impossible',
                es: 'No pudimos iniciar tu sesión',
              ).of(context),
              message: authFailureMessage(
                state.code!,
                context,
                fromRegistration: state.fromRegistration,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.xl),
          DriverPrimaryAction(
            label: registering
                ? const S(
                    'Create account',
                    'إنشاء الحساب',
                    fr: 'Créer le compte',
                    es: 'Crear cuenta',
                  ).of(context)
                : const S(
                    'Sign in',
                    'تسجيل الدخول',
                    fr: 'Se connecter',
                    es: 'Iniciar sesión',
                  ).of(context),
            icon: registering ? Icons.person_add_alt_1 : Icons.login_rounded,
            loading: loading,
            onPressed: widget.onSubmit,
          ),
          if (!registering)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: loading
                    ? null
                    : () =>
                          _showForgotPasswordDialog(context, widget.email.text),
                child: Text(
                  const S(
                    'Forgot password?',
                    'نسيت كلمة السر؟',
                    fr: 'Mot de passe oublié ?',
                    es: '¿Olvidaste tu contraseña?',
                  ).of(context),
                ),
              ),
            ),
          const SizedBox(height: AppSpacing.xs),
          TextButton(
            onPressed: loading ? null : widget.onToggleRegistering,
            child: Text(
              registering
                  ? const S(
                      'I already have an account',
                      'عندي حساب بالفعل',
                      fr: "J'ai déjà un compte",
                      es: 'Ya tengo una cuenta',
                    ).of(context)
                  : const S(
                      'Create a driver account',
                      'اعمل حساب سواق',
                      fr: 'Créer un compte chauffeur',
                      es: 'Crear una cuenta de conductor',
                    ).of(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.icon,
    required this.tone,
    required this.badgeLabel,
    required this.title,
    required this.message,
    required this.onSignOut,
  });

  final IconData icon;
  final StatusTone tone;
  final String badgeLabel;
  final String title;
  final String message;
  final VoidCallback onSignOut;

  Color _toneColor(AppColorTokens colors) => switch (tone) {
    StatusTone.success => colors.success,
    StatusTone.warning => colors.warning,
    StatusTone.error => colors.error,
    StatusTone.info => colors.info,
    StatusTone.emergency => colors.emergency,
    StatusTone.neutral => colors.textMuted,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final toneColor = _toneColor(colors);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: toneColor.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 34, color: toneColor),
        ),
        const SizedBox(height: AppSpacing.lg),
        StatusBadge(label: badgeLabel, tone: tone),
        const SizedBox(height: AppSpacing.md),
        Text(
          title,
          style: theme.textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          message,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.textSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xl2),
        AppButton.secondary(
          label: const S(
            'Sign out',
            'تسجيل الخروج',
            fr: 'Se déconnecter',
            es: 'Cerrar sesión',
          ).of(context),
          onPressed: onSignOut,
        ),
      ],
    );
  }
}

Future<void> _showForgotPasswordDialog(
  BuildContext context,
  String initialEmail,
) async {
  final controller = TextEditingController(text: initialEmail);
  final email = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(
        const S(
          'Reset password',
          'استعادة كلمة السر',
          fr: 'Réinitialiser le mot de passe',
          es: 'Restablecer contraseña',
        ).of(dialogContext),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            const S(
              "We'll email you a link to reset your password.",
              'هنبعتلك لينك على إيميلك عشان تغيّر كلمة السر.',
              fr:
                  'Nous vous enverrons un e-mail avec un lien pour '
                  'réinitialiser votre mot de passe.',
              es:
                  'Te enviaremos un correo con un enlace para restablecer '
                  'tu contraseña.',
            ).of(dialogContext),
          ),
          const SizedBox(height: AppSpacing.lg),
          TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              labelText: const S(
                'Email',
                'الإيميل',
                fr: 'E-mail',
                es: 'Correo electrónico',
              ).of(dialogContext),
              prefixIcon: const Icon(Icons.mail_outline),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(
            const S(
              'Cancel',
              'إلغاء',
              fr: 'Annuler',
              es: 'Cancelar',
            ).of(dialogContext),
          ),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, controller.text),
          child: Text(
            const S(
              'Send',
              'إرسال',
              fr: 'Envoyer',
              es: 'Enviar',
            ).of(dialogContext),
          ),
        ),
      ],
    ),
  );
  // Deliberately not disposed here: the dialog's own TextField is still
  // mounted and mid-exit-transition when this Future resolves (showDialog
  // completes as soon as Navigator.pop is called, before the reverse
  // animation finishes), so an immediate dispose() crashes with "A
  // TextEditingController was used after being disposed" the next time
  // that still-animating TextField rebuilds. A short-lived, unowned
  // controller with no other resources is safe to just let the GC
  // collect once this closure returns.
  if (email == null || !email.contains('@') || !context.mounted) return;

  try {
    await FirebaseAuthRepository().sendPasswordResetEmail(email);
    if (!context.mounted) return;
    AppSnackbar.success(
      context,
      S(
        "If $email has an account, we've sent a reset link.",
        'لو $email ليه حساب، بعتنالك لينك استعادة كلمة السر.',
        fr:
            'Si $email a un compte, nous avons envoyé un lien de '
            'réinitialisation.',
        es:
            'Si $email tiene una cuenta, hemos enviado un enlace de '
            'restablecimiento.',
      ).of(context),
    );
  } catch (_) {
    if (!context.mounted) return;
    AppSnackbar.error(
      context,
      const S(
        "Couldn't send the reset email — try again.",
        'معرفناش نبعت إيميل الاستعادة — جرب تاني.',
        fr:
            "Impossible d'envoyer l'e-mail de réinitialisation — "
            'réessayez.',
        es:
            'No se pudo enviar el correo de restablecimiento — '
            'inténtalo de nuevo.',
      ).of(context),
    );
  }
}
