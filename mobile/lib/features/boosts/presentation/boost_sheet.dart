import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/failure.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/labels.dart';
import '../../../shared/models/models.dart';
import '../../subscriptions/application/entitlements_controller.dart';
import '../data/boosts_repository_impl.dart';

/// "1 d 4 h" / "3 h 20 min" / "12:05" — the largest two units.
String boostDuration(AppLocalizations l, Duration d) {
  if (d.isNegative) d = Duration.zero;
  if (d.inDays > 0) return l.durDaysHours(d.inDays, d.inHours % 24);
  if (d.inHours > 0) return l.durHoursMinutes(d.inHours, d.inMinutes % 60);
  final m = d.inMinutes, s = d.inSeconds % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// The bolt at the top of Explore: how many boosts you hold (badge), burgundy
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

Future<void> showBoostSheet(BuildContext context) => showModalBottomSheet<void>(context: context, isScrollControlled: true, useSafeArea: true, builder: (_) => const BoostSheet());

/// Boosts and exposure, explained with the member's own numbers:
/// the running boost (countdown, shown, likes) · boosts held and when each
/// expires · when the next one arrives · today's exposure against the daily
/// share · how each plan earns boosts · the last boost's result.
class BoostSheet extends ConsumerStatefulWidget {
  const BoostSheet({super.key});
  @override
  ConsumerState<BoostSheet> createState() => _BoostSheetState();
}

class _BoostSheetState extends ConsumerState<BoostSheet> {
  Timer? _tick;
  bool _busy = false;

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
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    final l = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(boostsRepositoryProvider).start();
      ref.invalidate(boostStatusProvider);
      if (mounted) showToast(context, l.boostStarted);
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
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.86,
      maxChildSize: 0.95,
      builder: (context, scroll) => AsyncView<BoostStatus>(
        value: status,
        onRetry: () => ref.invalidate(boostStatusProvider),
        data: (s) {
          final now = DateTime.now();
          final active = s.isActive ? s.active : null;
          return ListView(
            controller: scroll,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
            children: [
              Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: OlfaColors.primary, borderRadius: OlfaRadius.all(14)),
                  child: const Icon(Icons.bolt_rounded, color: OlfaColors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.boost, style: t.h3),
                    Text(l.boostWhat(s.durationMinutes), style: t.caption),
                  ]),
                ),
              ]),
              const SizedBox(height: 16),
              if (active != null) _ActiveBoost(w: active, left: active.endsAt.difference(now), total: Duration(minutes: s.durationMinutes)) else _Held(s: s, now: now),
              const SizedBox(height: 14),
              PrimaryButton(
                label: active != null ? l.boostRunning(boostDuration(l, active.endsAt.difference(now))) : (s.available > 0 ? l.boostNow(s.durationMinutes) : l.boostNoneLeft),
                loading: _busy,
                onPressed: active == null && s.available > 0 && !_busy ? _start : null,
              ),
              if (active == null && s.available == 0 && s.nextGrantAt != null)
                Padding(padding: const EdgeInsets.only(top: 8), child: Text(l.boostNextIn(boostDuration(l, s.nextGrantAt!.difference(now))), style: t.caption, textAlign: TextAlign.center)),
              const SizedBox(height: 22),
              _Exposure(shown: s.shown24h, share: s.dailyShare),
              const SizedBox(height: 22),
              _PlanRules(current: s.plan, expiryHours: s.expiryHours),
              if (s.last != null) ...[
                const SizedBox(height: 22),
                Text(l.boostLastResult, style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: _Stat(value: s.last!.shown, label: l.boostStatShown)),
                  const SizedBox(width: 10),
                  Expanded(child: _Stat(value: s.last!.likes, label: l.boostStatLikes)),
                ]),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ActiveBoost extends StatelessWidget {
  const _ActiveBoost({required this.w, required this.left, required this.total});
  final BoostWindow w;
  final Duration left;
  final Duration total;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final done = total.inSeconds == 0 ? 1.0 : (1 - left.inSeconds / total.inSeconds).clamp(0.0, 1.0);
    return OlfaCard(
      color: OlfaColors.black,
      borderColor: OlfaColors.black,
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(l.boostActiveTitle, style: t.bodyLarge.copyWith(color: OlfaColors.white, fontWeight: FontWeight.w700))),
          Semantics(liveRegion: true, label: l.boostTimeLeft(boostDuration(l, left)), excludeSemantics: true, child: Text(boostDuration(l, left), textDirection: TextDirection.ltr, style: t.h3.copyWith(color: OlfaColors.white))),
        ]),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: OlfaRadius.all(6),
          child: LinearProgressIndicator(value: done, minHeight: 6, color: OlfaColors.primary, backgroundColor: OlfaColors.white.withValues(alpha: 0.15)),
        ),
        const SizedBox(height: 12),
        Text(l.boostSoFar(w.shown, w.likes), style: t.caption.copyWith(color: OlfaColors.white.withValues(alpha: 0.85))),
      ]),
    );
  }
}

/// Boosts held, each with the time left before it expires.
class _Held extends StatelessWidget {
  const _Held({required this.s, required this.now});
  final BoostStatus s;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    return OlfaCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(l.boostHeld(s.available), style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700))),
          Text('${s.available} / ${s.maxHeld}', textDirection: TextDirection.ltr, style: t.bodyLarge.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 10),
        // one pill per slot: filled = held
        Row(children: [
          for (var i = 0; i < s.maxHeld; i++) ...[
            Expanded(child: Container(height: 8, decoration: BoxDecoration(color: i < s.available ? OlfaColors.primary : OlfaColors.gray, borderRadius: OlfaRadius.all(4)))),
            if (i < s.maxHeld - 1) const SizedBox(width: 6),
          ],
        ]),
        const SizedBox(height: 10),
        for (final e in s.credits)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(children: [
              const Icon(Icons.bolt_rounded, size: 16, color: OlfaColors.primary),
              const SizedBox(width: 6),
              Expanded(child: Text(l.boostExpiresIn(boostDuration(l, e.difference(now))), style: t.caption)),
            ]),
          ),
        if (s.nextGrantAt != null && s.available > 0)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(s.available >= s.maxHeld ? l.boostFull : l.boostNextIn(boostDuration(l, s.nextGrantAt!.difference(now))), style: t.caption)),
      ]),
    );
  }
}

/// Today's exposure: shown in Explore over the last 24 h, against the plan's share.
class _Exposure extends StatelessWidget {
  const _Exposure({required this.shown, required this.share});
  final int shown;
  final int share;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final ratio = share <= 0 ? 0.0 : (shown / share).clamp(0.0, 1.0);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(l.exposureTitle, style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700))),
        if (share > 0) Text('$shown / $share', textDirection: TextDirection.ltr, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w700)),
      ]),
      const SizedBox(height: 8),
      if (share > 0)
        ClipRRect(
          borderRadius: OlfaRadius.all(6),
          child: LinearProgressIndicator(value: ratio, minHeight: 8, color: OlfaColors.primary, backgroundColor: OlfaColors.gray),
        ),
      const SizedBox(height: 8),
      Text(share > 0 && shown >= share ? l.exposureOver(share) : l.exposureBody(share), style: t.caption),
    ]);
  }
}

/// How each plan earns boosts (values from the dashboard), current plan marked.
class _PlanRules extends ConsumerWidget {
  const _PlanRules({required this.current, required this.expiryHours});
  final PlanCode current;
  final int expiryHours;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final plans = (ref.watch(plansProvider).valueOrNull ?? const <PlanInfo>[]).where((p) => !p.code.isPro).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(l.boostHowTitle, style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      for (final p in plans)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: OlfaRadius.all(14),
            border: Border.all(color: p.code == current ? OlfaColors.primary : OlfaColors.gray, width: p.code == current ? 1.6 : 1.2),
          ),
          child: Row(children: [
            Expanded(
              child: Text.rich(TextSpan(children: [
                TextSpan(text: l.planLabel(p.code), style: t.bodyMedium.copyWith(fontWeight: FontWeight.w700)),
                if (p.code == current) TextSpan(text: '  · ${l.currentPlanShort}', style: t.caption.copyWith(color: OlfaColors.primary)),
              ])),
            ),
            Text(p.boostIntervalHours > 0 ? l.boostEveryHours(p.boostIntervalHours) : '—', style: t.bodyMedium),
          ]),
        ),
      Text(l.boostRules(expiryHours ~/ 24), style: t.caption),
      if (current != PlanCode.premium) ...[
        const SizedBox(height: 10),
        SecondaryButton(label: l.boostMoreWithPlans, onPressed: () => context.push(Routes.plans)),
      ],
    ]);
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});
  final int value;
  final String label;
  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return OlfaCard(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$value', textDirection: TextDirection.ltr, style: t.h3.copyWith(color: OlfaColors.primary)),
        Text(label, style: t.caption),
      ]),
    );
  }
}
