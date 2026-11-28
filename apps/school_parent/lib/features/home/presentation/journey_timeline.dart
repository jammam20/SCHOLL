import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

import '../../trips/domain/journey_stage.dart';
import 'journey_stage_visuals.dart';

/// The nine steps of [mainJourneyPath], in the words a parent would use.
/// Index-aligned with [mainJourneyPath] and with [reachedStepCount]'s
/// return value, which is the whole reason this list is a constant here
/// rather than built per-render.
const _stepLabels = [
  S(
    'Trip scheduled',
    'الرحلة متجدولة',
    fr: 'Trajet programmé',
    es: 'Viaje programado',
  ),
  S('Trip started', 'الرحلة بدأت', fr: 'Trajet commencé', es: 'Viaje iniciado'),
  S(
    'Bus is on the way',
    'الأتوبيس في الطريق',
    fr: 'Le bus est en route',
    es: 'El autobús está en camino',
  ),
  S(
    'Bus approaching your stop',
    'الأتوبيس قرّب من محطتك',
    fr: 'Le bus approche de votre arrêt',
    es: 'El autobús se acerca a su parada',
  ),
  S(
    'Bus arrived at your stop',
    'الأتوبيس وصل محطتك',
    fr: 'Le bus est arrivé à votre arrêt',
    es: 'El autobús llegó a su parada',
  ),
  S(
    'Child boarded',
    'الطفل ركب',
    fr: "L'enfant est monté à bord",
    es: 'El niño subió al autobús',
  ),
  S(
    'Bus continuing to school',
    'الأتوبيس مكمّل للمدرسة',
    fr: "Le bus continue vers l'école",
    es: 'El autobús continúa hacia la escuela',
  ),
  S(
    'Arrived at school',
    'وصل المدرسة',
    fr: "Arrivé à l'école",
    es: 'Llegó a la escuela',
  ),
  S(
    'Trip completed',
    'الرحلة خلصت',
    fr: 'Trajet terminé',
    es: 'Viaje finalizado',
  ),
];

/// The return-trip equivalent of [_stepLabels] — see returnJourneyPath's
/// doc comment for why this is shorter and in a different order (boarding
/// happens before departure, so the meaningful last step is drop-off, not
/// a shared "arrived" moment).
const _returnStepLabels = [
  S(
    'Return trip scheduled',
    'رحلة العودة متجدولة',
    fr: 'Trajet de retour programmé',
    es: 'Viaje de regreso programado',
  ),
  S(
    'Leaving school',
    'طالع من المدرسة',
    fr: "Départ de l'école",
    es: 'Saliendo de la escuela',
  ),
  S(
    'Bus is on the way home',
    'الأتوبيس في الطريق للبيت',
    fr: 'Le bus est en route vers la maison',
    es: 'El autobús va camino a casa',
  ),
  S(
    'Bus approaching home',
    'الأتوبيس قرّب من البيت',
    fr: 'Le bus approche de la maison',
    es: 'El autobús se acerca a casa',
  ),
  S(
    'Bus arrived near home',
    'الأتوبيس وصل قريب من البيت',
    fr: 'Le bus est arrivé près de la maison',
    es: 'El autobús llegó cerca de casa',
  ),
  S(
    'Dropped off at home',
    'اتسلّم في البيت',
    fr: 'Déposé à la maison',
    es: 'Dejado en casa',
  ),
];

/// The index in [_stepLabels] of the step that *is* this child's own stop —
/// the one place where "stop N of M" from the real stop order belongs.
/// Coincidentally the same index in [_returnStepLabels] ("arrived near
/// home") — both are the 5th step of their respective paths.
const _ownStopStepIndex = 4;

/// The index of the school's arrival step — the trip's fixed final stop.
/// Outbound only: a return trip starts at the school rather than arriving
/// at it, so this detail never applies there.
const _schoolStepIndex = 7;

/// How far along today's trip is, step by step, for one child.
///
/// Everything up to [reachedStepCount] renders as done, the next one as
/// current, the rest as still to come. On [JourneyStage.cancelled] the
/// remaining steps are struck through instead of left as plain upcoming,
/// so "this didn't happen" reads differently from "this hasn't happened
/// yet" — and paused/emergency mark the step they interrupted rather than
/// silently freezing on a "current" step that is not, in fact, in progress.
///
/// [stopNumber]/[totalStops] come from the trip's real `stopOrder` (via
/// `computeParentTripEta`) and annotate the child's own stop with its true
/// position in today's run. A parent only ever sees their own child's
/// position plus the school as the final stop: firestore.rules makes the
/// other students on the bus unreadable here, so there is deliberately no
/// per-sibling stop list to draw.
class JourneyTimeline extends StatelessWidget {
  const JourneyTimeline({
    super.key,
    required this.stage,
    required this.hasBoarded,
    this.direction = TripDirection.outbound,
    this.isDroppedOff = false,
    this.stopNumber,
    this.totalStops,
  });

  final JourneyStage stage;
  final bool hasBoarded;
  final TripDirection direction;

  /// True once this child was actually dropped off — the only fact that
  /// lets a paused/emergency/cancelled timeline on a return trip mark
  /// its last step done (see [reachedStepCount]).
  final bool isDroppedOff;

  /// This child's 1-based position in the trip's full stop order, or null
  /// when the driver hasn't computed today's order yet (or this child
  /// isn't on it, e.g. marked absent).
  final int? stopNumber;

  /// How many stops today's order holds, including the school's own final
  /// stop. Null/zero before the order exists.
  final int? totalStops;

  bool get _hasStopPosition =>
      stopNumber != null && totalStops != null && totalStops! > 0;

  bool get _isReturn => direction == TripDirection.returnTrip;

  List<S> get _labels => _isReturn ? _returnStepLabels : _stepLabels;

  @override
  Widget build(BuildContext context) {
    final reached = reachedStepCount(
      stage,
      hasBoarded: hasBoarded,
      direction: direction,
      isDroppedOff: isDroppedOff,
    );
    final labels = _labels;
    final tone = stageTone(stage);
    final accent = toneColor(context.appColors, tone);
    final isCancelled = stage == JourneyStage.cancelled;
    final isPaused = stage == JourneyStage.paused;
    final isEmergency = stage == JourneyStage.emergency;

    _StepState stateFor(int index) {
      if (index < reached) return _StepState.done;
      if (index > reached) {
        return isCancelled ? _StepState.cancelled : _StepState.upcoming;
      }
      if (isCancelled) return _StepState.cancelled;
      if (isPaused) return _StepState.paused;
      if (isEmergency) return _StepState.emergency;
      return _StepState.current;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < labels.length; i++)
          _TimelineStep(
            index: i,
            label: labels[i].of(context),
            detail: _detailFor(context, i),
            state: stateFor(i),
            // The connector below a step is "travelled" once that step
            // itself is behind us — so the filled line runs right up to
            // the current node and stops there, never past it.
            connectorDone: i < reached,
            isLast: i == labels.length - 1,
            accent: accent,
          ),
      ],
    );
  }

  /// The one extra line a step is allowed to carry — and only when it is a
  /// real fact from the trip document, never a filler subtitle.
  String? _detailFor(BuildContext context, int index) {
    if (index == _ownStopStepIndex && _hasStopPosition) {
      return S(
        'Stop $stopNumber of $totalStops on today’s route',
        'المحطة رقم $stopNumber من $totalStops في خط النهاردة',
        fr: 'Arrêt $stopNumber sur $totalStops du trajet du jour',
        es: 'Parada $stopNumber de $totalStops en la ruta de hoy',
      ).of(context);
    }
    if (!_isReturn && index == _schoolStepIndex && _hasStopPosition) {
      return const S(
        'The final stop on every trip',
        'آخر محطة في كل رحلة',
        fr: 'Le dernier arrêt de chaque trajet',
        es: 'La última parada de cada viaje',
      ).of(context);
    }
    return null;
  }
}

enum _StepState { done, current, upcoming, paused, emergency, cancelled }

class _TimelineStep extends StatelessWidget {
  const _TimelineStep({
    required this.index,
    required this.label,
    required this.detail,
    required this.state,
    required this.connectorDone,
    required this.isLast,
    required this.accent,
  });

  final int index;
  final String label;
  final String? detail;
  final _StepState state;
  final bool connectorDone;
  final bool isLast;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tones = context.appColors;

    final (nodeColor, glyph) = switch (state) {
      _StepState.done => (tones.success, Icons.check_rounded),
      _StepState.current => (accent, null),
      _StepState.upcoming => (tones.border, null),
      _StepState.paused => (tones.warning, Icons.pause_rounded),
      _StepState.emergency => (tones.emergency, Icons.priority_high_rounded),
      _StepState.cancelled => (tones.disabled, Icons.close_rounded),
    };

    final isFilled = state != _StepState.upcoming;
    final isEmphasized =
        state == _StepState.current ||
        state == _StepState.paused ||
        state == _StepState.emergency;
    final isMuted =
        state == _StepState.upcoming || state == _StepState.cancelled;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              children: [
                _StepNode(
                  color: nodeColor,
                  glyph: glyph,
                  filled: isFilled,
                  pulsing: state == _StepState.current,
                  // Only an unmarked upcoming/current node shows its
                  // number; a done/paused/cancelled node shows the glyph
                  // that says what happened to it instead.
                  number: glyph == null ? index + 1 : null,
                  surface: tones.surface,
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 2),
                      decoration: BoxDecoration(
                        color: connectorDone ? tones.success : tones.border,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: isEmphasized
                          ? FontWeight.w800
                          : (state == _StepState.done
                                ? FontWeight.w600
                                : FontWeight.w500),
                      color: isMuted ? tones.textMuted : tones.textPrimary,
                      decoration: state == _StepState.cancelled
                          ? TextDecoration.lineThrough
                          : null,
                      height: 1.2,
                    ),
                  ),
                  if (detail != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        detail!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tones.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A single node on the rail. The current step gets a slow breathing halo
/// so the eye lands on "where we are now" without needing to read — turned
/// off (rendered as a plain static ring) whenever the platform asks for
/// reduced motion, per `design-system/MASTER.md` §10/§12.
class _StepNode extends StatefulWidget {
  const _StepNode({
    required this.color,
    required this.glyph,
    required this.filled,
    required this.pulsing,
    required this.number,
    required this.surface,
  });

  final Color color;
  final IconData? glyph;
  final bool filled;
  final bool pulsing;
  final int? number;
  final Color surface;

  @override
  State<_StepNode> createState() => _StepNodeState();
}

class _StepNodeState extends State<_StepNode>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.of(context).disableAnimations;
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _StepNode oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  void _syncAnimation() {
    final shouldRun = widget.pulsing && !_reduceMotion;
    if (shouldRun && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!shouldRun && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final core = Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: widget.filled ? widget.color : widget.surface,
        border: Border.all(color: widget.color, width: 2),
      ),
      alignment: Alignment.center,
      child: widget.glyph != null
          ? Icon(widget.glyph, size: 13, color: Colors.white)
          : Text(
              '${widget.number ?? ''}',
              style: TextStyle(
                fontSize: 10,
                height: 1,
                fontWeight: FontWeight.w800,
                color: widget.filled ? Colors.white : widget.color,
              ),
            ),
    );

    if (!widget.pulsing) return core;

    if (_reduceMotion) {
      return Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: widget.color.withValues(alpha: 0.18),
        ),
        child: core,
      );
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: widget.color.withValues(
            alpha: 0.10 + _controller.value * 0.18,
          ),
        ),
        child: child,
      ),
      child: core,
    );
  }
}

/// The same nine-step progress, collapsed to one horizontal rail plus a
/// single line of text. Used wherever a full stepper would drown the
/// content — the multi-child home list, where four of these stack.
class JourneyProgressRail extends StatelessWidget {
  const JourneyProgressRail({
    super.key,
    required this.stage,
    required this.hasBoarded,
    this.direction = TripDirection.outbound,
    this.isDroppedOff = false,
  });

  final JourneyStage stage;
  final bool hasBoarded;
  final TripDirection direction;

  /// See [JourneyTimeline.isDroppedOff].
  final bool isDroppedOff;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tones = context.appColors;
    final reached = reachedStepCount(
      stage,
      hasBoarded: hasBoarded,
      direction: direction,
      isDroppedOff: isDroppedOff,
    );
    final total = direction == TripDirection.returnTrip
        ? returnJourneyPath.length
        : mainJourneyPath.length;
    final tone = stageTone(stage);
    final accent = toneColor(tones, tone);
    final isCancelled = stage == JourneyStage.cancelled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (var i = 0; i < total; i++)
              Expanded(
                child: Padding(
                  padding: EdgeInsetsDirectional.only(
                    end: i == total - 1 ? 0 : 3,
                  ),
                  child: Container(
                    height: 5,
                    decoration: BoxDecoration(
                      color: isCancelled
                          ? (i < reached
                                ? tones.disabled
                                : tones.border.withValues(alpha: 0.6))
                          : i < reached
                          ? tones.success
                          : i == reached
                          ? accent.withValues(alpha: 0.55)
                          : tones.border,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          // A cancelled trip has no meaningful "step N of 9" left to
          // report — it stopped being a sequence the moment it was called
          // off, so it just says what it is.
          isCancelled
              ? stageBadgeLabel(stage, direction: direction).of(context)
              : S(
                  'Step ${reached.clamp(1, total)} of $total · '
                      '${stageBadgeLabel(stage, direction: direction).of(context)}',
                  'الخطوة ${reached.clamp(1, total)} من $total · '
                      '${stageBadgeLabel(stage, direction: direction).of(context)}',
                  fr:
                      'Étape ${reached.clamp(1, total)} sur $total · '
                      '${stageBadgeLabel(stage, direction: direction).of(context)}',
                  es:
                      'Paso ${reached.clamp(1, total)} de $total · '
                      '${stageBadgeLabel(stage, direction: direction).of(context)}',
                ).of(context),
          style: theme.textTheme.bodySmall?.copyWith(
            color: tones.textSecondary,
          ),
        ),
      ],
    );
  }
}
