import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/failure.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/models/models.dart';
import '../data/boosts_repository_impl.dart';

/// "1 d 4 h" / "3 h 20 min" / "12:05" — the largest two units.
String boostDuration(AppLocalizations l, Duration d) {
  if (d.isNegative) d = Duration.zero;
  if (d.inDays > 0) return l.durDaysHours(d.inDays, d.inHours % 24);
  if (d.inHours > 0) return l.durHoursMinutes(d.inHours, d.inMinutes % 60);
  final m = d.inMinutes, s = d.inSeconds % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// The bolt at the top of Explore: how many boosts you hold (badge), black
/// while a boost runs. Opens the boost sheet.
class BoostButton extends ConsumerWidget {
  const BoostButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final s = ref.watch(boostStatusProvider).valueOrNull;
    final active = s?.isActive ?? false;
    final n = s?.available ?? 0;
    final tip = active ? l.boostActiveShort : (n > 0 ? l.boostAvailableN(n) : l.boost);
    return Stack(clipBehavior: Clip.none, children: [
      OlfaIconButton(icon: Icons.bolt_rounded, tooltip: tip, style: active ? OlfaIconStyle.filled : OlfaIconStyle.soft, onPressed: () => showBoostSheet(context)),
      if (!active && n > 0) PositionedDirectional(top: -4, end: -4, child: CountBadge(count: n)),
    ]);
  }
}

Future<void> showBoostSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: OlfaColors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => const BoostSheet(),
    );

/// Boost, kept short: an animated bolt in the middle, one title, one line,
/// the boosts held as dots, one button — and a quiet upgrade link.
/// While a boost runs, a ring around the bolt counts down.
class BoostSheet extends ConsumerStatefulWidget {
  const BoostSheet({super.key});
  @override
  ConsumerState<BoostSheet> createState() => _BoostSheetState();
}

class _BoostSheetState extends ConsumerState<BoostSheet> with SingleTickerProviderStateMixin {
  Timer? _tick;
  bool _busy = false;
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void initState() {
    super.initState();
    // countdowns; the status itself is re-read when a boost ends or a credit arrives
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final s = ref.read(boostStatusProvider).valueOrNull;
      final now = DateTime.now();
      if (s != null && ((s.active != null && !s.active!.endsAt.isAfter(now)) || (s.nextGrantAt != null && !s.nextGrantAt!.isAfter(now)) || s.credits.any((c) => !c.isAfter(now)))) {
        ref.invalidate(boostStatusProvider);
      }
      setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // the pulse stops for people who turned motion down
    if (reduceMotion(context)) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat();
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final l = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(boostsRepositoryProvider).start();
      ref.invalidate(boostStatusProvider);
      HapticFeedback.mediumImpact();
    } on Failure catch (e) {
      if (!mounted) return;
      showToast(context, switch (e) {
        ServerFailure(code: 'boost_active') => l.boostAlreadyActive,
        ServerFailure(code: 'incognito_on') => l.boostIncognito,
        ServerFailure(code: 'account_not_active') => l.boostNeedsApproval,
        QuotaExceededFailure() => l.boostNoneLeft,
        _ => failureMessage(context, e),
      });
      ref.invalidate(boostStatusProvider);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final status = ref.watch(boostStatusProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      child: AsyncView<BoostStatus>(
        value: status,
        onRetry: () => ref.invalidate(boostStatusProvider),
        data: (s) {
          final now = DateTime.now();
          final active = s.isActive ? s.active : null;
          final left = active?.endsAt.difference(now) ?? Duration.zero;
          final total = Duration(minutes: s.durationMinutes);
          final progress = active == null || total.inSeconds == 0 ? null : (left.inSeconds / total.inSeconds).clamp(0.0, 1.0);
          final title = active != null ? l.boostLiveTitle : (s.available > 0 ? l.boostReadyTitle : l.boostEmptyTitle);
          final line = active != null
              ? l.boostLiveLine(boostDuration(l, left), active.shown)
              : s.available > 0
                  // v0.68: a boost lasts an hour — said in hours when it is whole hours
                  ? (s.durationMinutes % 60 == 0 ? l.boostReadyHours(s.durationMinutes ~/ 60) : l.boostReadyLine(s.durationMinutes))
                  : (s.nextGrantAt == null ? l.boostNoneLeft : l.boostNextIn(boostDuration(l, s.nextGrantAt!.difference(now))));
          return Column(mainAxisSize: MainAxisSize.min, children: [
            _BoltEmblem(pulse: _pulse, progress: progress, live: active != null),
            const SizedBox(height: 18),
            Semantics(header: true, child: Text(title, style: t.h2, textAlign: TextAlign.center)),
            const SizedBox(height: 6),
            Semantics(liveRegion: active != null, child: Text(line, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted), textAlign: TextAlign.center)),
            const SizedBox(height: 16),
            // boosts held: one dot per slot
            Semantics(
              label: l.boostHeld(s.available),
              excludeSemantics: true,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var i = 0; i < s.maxHeld; i++)
                  AnimatedContainer(
                    duration: motion(context, const Duration(milliseconds: 250)),
                    width: i < s.available ? 22 : 8,
                    height: 8,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(color: i < s.available ? OlfaColors.primary : OlfaColors.gray, borderRadius: OlfaRadius.all(4)),
                  ),
              ]),
            ),
            const SizedBox(height: 22),
            PrimaryButton(
              label: active != null ? l.boostRunningShort : l.boostNowShort,
              icon: Icons.bolt_rounded,
              loading: _busy,
              onPressed: active == null && s.available > 0 && !_busy ? _start : null,
            ),
            if (s.plan != PlanCode.premium)
              TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  context.push(Routes.plans);
                },
                child: Text(l.boostMoreShort('Premium')),
              ),
          ]);
        },
      ),
    );
  }
}

/// The bolt in a black disc with soft rings spreading out (idle), or a
/// ring counting down around it (live).
class _BoltEmblem extends StatelessWidget {
  const _BoltEmblem({required this.pulse, required this.progress, required this.live});
  final Animation<double> pulse;
  final double? progress;
  final bool live;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        width: 132,
        height: 132,
        child: AnimatedBuilder(
          animation: pulse,
          builder: (context, _) {
            final v = pulse.value;
            return Stack(alignment: Alignment.center, children: [
              // two rings, half a cycle apart
              for (final phase in const [0.0, 0.5])
                Builder(builder: (_) {
                  final x = (v + phase) % 1.0;
                  return Container(
                    width: 84 + 48 * x,
                    height: 84 + 48 * x,
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: OlfaColors.primary.withValues(alpha: (1 - x) * 0.35), width: 2)),
                  );
                }),
              if (progress != null)
                SizedBox(
                  width: 104,
                  height: 104,
                  child: CircularProgressIndicator(value: progress, strokeWidth: 4, color: OlfaColors.primary, backgroundColor: OlfaColors.gray),
                ),
              Transform.scale(
                scale: live ? 1 : 1 + 0.06 * (1 - (2 * v - 1).abs()),
                child: Container(
                  width: 84,
                  height: 84,
                  decoration: const BoxDecoration(color: OlfaColors.primary, shape: BoxShape.circle),
                  child: const Icon(Icons.bolt_rounded, color: OlfaColors.white, size: 46),
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }
}
