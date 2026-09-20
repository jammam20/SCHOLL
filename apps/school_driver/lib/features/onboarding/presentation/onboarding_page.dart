import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:school_shared/school_shared.dart';

import '../../../design/driver_design.dart';

const _seenKey = 'onboarding_seen';

/// True once this device has swiped through (or skipped) the walkthrough.
Future<bool> hasSeenOnboarding() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getBool(_seenKey) ?? false;
}

/// Wraps [child] with a one-time walkthrough: shows [OnboardingPage] until
/// the flag is set, then shows [child] on every launch after. Kept as a
/// gate around the existing widget tree (rather than a route pushed from
/// main.dart) so sign-in state, deep links, etc. are untouched — this is
/// purely a first-launch overlay.
class OnboardingGate extends StatefulWidget {
  const OnboardingGate({super.key, required this.child});

  final Widget child;

  @override
  State<OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends State<OnboardingGate> {
  bool? _seen;

  @override
  void initState() {
    super.initState();
    hasSeenOnboarding().then((seen) {
      if (mounted) setState(() => _seen = seen);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_seen == null) return const SizedBox.shrink();
    if (_seen == true) return widget.child;
    return OnboardingPage(onDone: () => setState(() => _seen = true));
  }
}

class _Slide {
  const _Slide(this.icon, this.title, this.subtitle);
  final IconData icon;
  final S title;
  final S subtitle;
}

const _slides = [
  _Slide(
    Icons.route_outlined,
    S(
      "See today's route, in order",
      'شوف خط سيرك النهاردة بالترتيب',
      fr: "Voyez votre itinéraire du jour, dans l'ordre",
      es: 'Mira tu ruta de hoy, en orden',
    ),
    S(
      'Your pickup order is worked out for you automatically, stop by '
          'stop — and you can still reorder it by hand if the road tells '
          'you otherwise.',
      'ترتيب الاستلام بيتحسب لك تلقائيًا محطة محطة — وتقدر تغيّره بإيدك '
          'لو الطريق قال حاجة تانية.',
      fr:
          'Votre ordre de ramassage est calculé automatiquement, arrêt '
          'par arrêt — et vous pouvez toujours le réorganiser à la main '
          'si la route en décide autrement.',
      es:
          'Tu orden de recogida se calcula automáticamente, parada por '
          'parada — y aún puedes reordenarlo a mano si la carretera '
          'dice lo contrario.',
    ),
  ),
  _Slide(
    Icons.how_to_reg_outlined,
    S(
      'Tap when a student boards',
      'دوس لما الطالب يركب',
      fr: 'Appuyez quand un élève monte',
      es: 'Toca cuando un alumno sube',
    ),
    S(
      "One tap marks a student picked up and lets their parent know "
          'instantly — no calls, no guessing.',
      'ضغطة واحدة تحدد إن الطالب ركب وتوصل لولي أمره فورًا — من غير '
          'مكالمات ولا تخمين.',
      fr:
          "Un seul geste marque l'élève comme récupéré et informe "
          'aussitôt son parent — sans appel, sans supposition.',
      es:
          'Un solo toque marca al alumno como recogido y avisa a su '
          'padre al instante — sin llamadas, sin adivinar.',
    ),
  ),
  _Slide(
    Icons.event_busy_outlined,
    S(
      'Absent students are skipped',
      'الطلاب الغايبين يتخطوا تلقائي',
      fr: 'Les élèves absents sont sautés',
      es: 'Los alumnos ausentes se omiten',
    ),
    S(
      "If a parent marks their child absent for the day, that stop drops "
          "out of your route automatically — no wasted detour.",
      'لو ولي الأمر حدد إن ابنه غايب النهاردة، المحطة دي بتتشال من خط '
          'سيرك تلقائي — من غير لف فاضي.',
      fr:
          "Si un parent signale l'absence de son enfant pour la "
          'journée, cet arrêt disparaît automatiquement de votre '
          'itinéraire — aucun détour inutile.',
      es:
          'Si un padre marca a su hijo como ausente por el día, esa '
          'parada desaparece automáticamente de tu ruta — sin '
          'desvíos innecesarios.',
    ),
  ),
];

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final _controller = PageController();
  int _index = 0;

  Future<void> _finish() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_seenKey, true);
    widget.onDone();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final isLast = _index == _slides.length - 1;
    // One source of truth for "does this device want animation", shared
    // with every other animated surface in the app.
    final motion = DriverMotion.of(context);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: AlignmentDirectional.topEnd,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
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
                    TextButton(
                      onPressed: _finish,
                      child: Text(
                        const S(
                          'Skip',
                          'تخطي',
                          fr: 'Passer',
                          es: 'Omitir',
                        ).of(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _controller,
                itemCount: _slides.length,
                onPageChanged: (value) => setState(() => _index = value),
                itemBuilder: (context, index) {
                  final slide = _slides[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xl3,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 96,
                          height: 96,
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary,
                            borderRadius: BorderRadius.circular(AppRadius.xl),
                          ),
                          child: Icon(
                            slide.icon,
                            color: Colors.white,
                            size: 44,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xl3),
                        Text(
                          slide.title.of(context),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Text(
                          slide.subtitle.of(context),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < _slides.length; i++)
                  AnimatedContainer(
                    duration: motion(DriverDurations.statusChange),
                    curve: motion.curve,
                    margin: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xs,
                    ),
                    width: i == _index ? 22 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: i == _index
                          ? theme.colorScheme.primary
                          : colors.border,
                      borderRadius: BorderRadius.circular(AppRadius.sm / 2),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.xl2),
              child: DriverPrimaryAction(
                label: isLast
                    ? const S(
                        'Get started',
                        'يلا نبدأ',
                        fr: 'Commencer',
                        es: 'Comenzar',
                      ).of(context)
                    : const S(
                        'Next',
                        'التالي',
                        fr: 'Suivant',
                        es: 'Siguiente',
                      ).of(context),
                icon: isLast
                    ? Icons.check_rounded
                    : Icons.arrow_forward_rounded,
                onPressed: isLast
                    ? _finish
                    : () => _controller.nextPage(
                        duration: motion(DriverDurations.pageChange),
                        curve: motion.curve,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
