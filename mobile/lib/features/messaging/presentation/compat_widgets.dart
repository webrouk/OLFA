import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/failure.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/models/models.dart';
import '../application/chat_controller.dart';
import '../data/messaging_repository_impl.dart';

String compatDomainLabel(AppLocalizations l, CompatDomain d) => switch (d) {
      CompatDomain.finance => l.compatDomainFinance,
      CompatDomain.future => l.compatDomainFuture,
      CompatDomain.familyRoles => l.compatDomainFamily,
      CompatDomain.lifestyle => l.compatDomainLifestyle,
      CompatDomain.marriage => l.compatDomainMarriage,
    };

IconData compatDomainIcon(CompatDomain d) => switch (d) {
      CompatDomain.finance => Icons.account_balance_wallet_outlined,
      CompatDomain.future => Icons.flag_outlined,
      CompatDomain.familyRoles => Icons.diversity_3_outlined,
      CompatDomain.lifestyle => Icons.local_cafe_outlined,
      CompatDomain.marriage => Icons.favorite_border_rounded,
    };

/// One slim line under the chat header: start, my progress and the other
/// person's progress (never their answers). Hidden once the result is out —
/// the result card is in the thread itself.
class CompatStrip extends ConsumerWidget {
  const CompatStrip({super.key, required this.conversationId, required this.peerName});
  final String conversationId;
  final String peerName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final s = ref.watch(compatControllerProvider(conversationId)).valueOrNull;
    if (s == null || !s.enabled) return const SizedBox.shrink();
    if (s.status == CompatStatus.result) {
      // a released pack with new questions: one line to start the next round
      if (!s.nextReady) return const SizedBox.shrink();
      return _StripShell(
        onTap: () => showCompatSheet(context, conversationId: conversationId, peerName: peerName),
        title: l.compatNextReady(s.next!.title[Localizations.localeOf(context).languageCode] ?? s.next!.title['ar'] ?? ''),
        subtitle: l.compatNoRepeat,
        action: l.compatStartRound(s.round + 1),
      );
    }
    final started = s.status == CompatStatus.inProgress;
    final peer = s.peerCompleted ? l.compatPeerDone(peerName) : (s.peerStarted ? l.compatPeerAnswering(peerName) : l.compatPeerNotStarted(peerName));
    return Material(
      color: OlfaColors.white,
      child: InkWell(
        onTap: () => showCompatSheet(context, conversationId: conversationId, peerName: peerName),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 10, 6),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: OlfaColors.gray))),
          child: Row(children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(color: OlfaColors.primaryTint(), shape: BoxShape.circle),
              child: const Icon(Icons.join_inner_rounded, size: 17, color: OlfaColors.primary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(l.compatTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall.copyWith(fontWeight: FontWeight.w700)),
                Text(
                  started ? '${l.compatMyProgress(s.myAnswered, s.myTotal)} · $peer' : (s.peerStarted ? peer : l.compatPrivate),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.caption,
                ),
              ]),
            ),
            const SizedBox(width: 8),
            Text(
              s.iCompleted ? l.compatView : (started ? l.compatContinue : l.compatStart),
              style: t.bodySmall.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w700),
            ),
            const Icon(Icons.chevron_right_rounded, color: OlfaColors.primary, size: 20), // mirrors in RTL
          ]),
        ),
      ),
    );
  }
}

class _StripShell extends StatelessWidget {
  const _StripShell({required this.onTap, required this.title, required this.subtitle, required this.action});
  final VoidCallback onTap;
  final String title;
  final String subtitle;
  final String action;

  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Material(
      color: OlfaColors.white,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 10, 6),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: OlfaColors.gray))),
          child: Row(children: [
            Container(
              width: 30,
              height: 30,
              decoration: const BoxDecoration(color: OlfaColors.primary, shape: BoxShape.circle),
              child: const Icon(Icons.auto_awesome_rounded, size: 16, color: OlfaColors.white),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall.copyWith(fontWeight: FontWeight.w700)),
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
              ]),
            ),
            const SizedBox(width: 8),
            Text(action, style: t.bodySmall.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w700)),
            const Icon(Icons.chevron_right_rounded, color: OlfaColors.primary, size: 20),
          ]),
        ),
      ),
    );
  }
}

/// One sheet for everything, chosen by where the pair is: a short intro, one
/// question at a time, a calm "done" while the other person answers, then the
/// shared report (which also holds the round history and the next round).
/// [reportRound] opens the report of that round directly.
Future<void> showCompatSheet(BuildContext context, {required String conversationId, required String peerName, int? reportRound}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: OlfaColors.white,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.92,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (context, scroll) => _CompatSheetBody(conversationId: conversationId, peerName: peerName, scroll: scroll, reportRound: reportRound),
      ),
    );

/// The shared report of one round (from the result card in the thread).
Future<void> showCompatReport(BuildContext context, {required String conversationId, int? round, String peerName = ''}) =>
    showCompatSheet(context, conversationId: conversationId, peerName: peerName, reportRound: round ?? 0);

class _CompatSheetBody extends ConsumerStatefulWidget {
  const _CompatSheetBody({required this.conversationId, required this.peerName, required this.scroll, this.reportRound});
  final String conversationId;
  final String peerName;
  final ScrollController scroll;
  final int? reportRound;
  @override
  ConsumerState<_CompatSheetBody> createState() => _CompatSheetBodyState();
}

class _CompatSheetBodyState extends ConsumerState<_CompatSheetBody> {
  bool _starting = false;
  int? _reportRound;

  @override
  void initState() {
    super.initState();
    _reportRound = widget.reportRound;
  }

  Future<void> _start() async {
    setState(() => _starting = true);
    try {
      await ref.read(compatControllerProvider(widget.conversationId).notifier).start();
      if (mounted) setState(() => _reportRound = null); // the new round's first question
    } on Failure catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final async = ref.watch(compatControllerProvider(widget.conversationId));
    return async.when(
      skipLoadingOnReload: true,
      loading: () => const Center(child: CircularProgressIndicator(color: OlfaColors.primary)),
      error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(compatControllerProvider(widget.conversationId))),
      data: (s) {
        if (!s.enabled) return Padding(padding: const EdgeInsets.all(24), child: Text(l.compatOff, style: t.bodyMedium));
        if (_reportRound != null || s.status == CompatStatus.result) {
          return _ReportView(
            conversationId: widget.conversationId,
            state: s,
            initialRound: (_reportRound ?? 0) > 0 ? _reportRound : null,
            scroll: widget.scroll,
            starting: _starting,
            onStart: _start,
          );
        }
        if (s.status == CompatStatus.notStarted) {
          return _Intro(state: s, scroll: widget.scroll, starting: _starting, onStart: _start);
        }
        return _Stepper(conversationId: widget.conversationId, peerName: widget.peerName, state: s, scroll: widget.scroll);
      },
    );
  }
}

// ───────────── intro ─────────────

class _Intro extends StatelessWidget {
  const _Intro({required this.state, required this.scroll, required this.starting, required this.onStart});
  final CompatState state;
  final ScrollController scroll;
  final bool starting;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    Widget fact(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(children: [
            Icon(icon, size: 20, color: OlfaColors.primary),
            const SizedBox(width: 12),
            Expanded(child: Text(text, style: t.bodyMedium)),
          ]),
        );
    return ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(24, 4, 24, 24), children: [
      Center(
        child: Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(color: OlfaColors.primaryTint(), shape: BoxShape.circle),
          child: const Icon(Icons.join_inner_rounded, size: 30, color: OlfaColors.primary),
        ),
      ),
      const SizedBox(height: 16),
      Text(l.compatTitle, textAlign: TextAlign.center, style: t.h2),
      const SizedBox(height: 8),
      Text(l.compatIntroShort, textAlign: TextAlign.center, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted)),
      const SizedBox(height: 24),
      fact(Icons.schedule_rounded, l.compatFactTime),
      fact(Icons.format_list_numbered_rounded, l.compatFactCount(state.myTotal > 0 ? state.myTotal : 15)),
      fact(Icons.lock_outline_rounded, l.compatFactPrivate),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 6, alignment: WrapAlignment.center, children: [
        for (final d in CompatDomain.values) OlfaTag(compatDomainLabel(l, d), icon: compatDomainIcon(d)),
      ]),
      const SizedBox(height: 28),
      PrimaryButton(label: l.compatStart, loading: starting, onPressed: starting ? null : onStart),
    ]);
  }
}

// ───────────── one question at a time ─────────────

class _Stepper extends ConsumerStatefulWidget {
  const _Stepper({required this.conversationId, required this.peerName, required this.state, required this.scroll});
  final String conversationId;
  final String peerName;
  final CompatState state;
  final ScrollController scroll;
  @override
  ConsumerState<_Stepper> createState() => _StepperState();
}

class _StepperState extends ConsumerState<_Stepper> {
  late int _i;
  bool _review = false;
  bool _forward = true;

  List<CompatQuestionItem> get _qs => widget.state.questions;

  @override
  void initState() {
    super.initState();
    final first = _qs.indexWhere((q) => q.answer == null);
    _i = first < 0 ? 0 : first;
  }

  void _go(int i) {
    if (i < 0 || i >= _qs.length) return;
    setState(() {
      _forward = i > _i;
      _i = i;
    });
  }

  Future<void> _pick(CompatQuestionItem q, String key) async {
    HapticFeedback.selectionClick();
    try {
      await ref.read(compatControllerProvider(widget.conversationId).notifier).answer(q.id, key);
    } on Failure catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
      return;
    }
    if (!mounted) return;
    // a short pause so the choice is seen, then the next unanswered question
    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (!mounted) return;
    final qs = _qs;
    var next = qs.indexWhere((x) => x.answer == null && x.id != q.id, _i + 1);
    if (next < 0) next = qs.indexWhere((x) => x.answer == null && x.id != q.id);
    if (next >= 0) {
      _go(next);
    } else if (_i < qs.length - 1 && _review) {
      _go(_i + 1);
    } else {
      setState(() => _review = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final lang = Localizations.localeOf(context).languageCode;
    final s = widget.state;
    if (_qs.isEmpty) return const SizedBox.shrink();
    final peer = s.peerCompleted ? l.compatPeerDone(widget.peerName) : (s.peerStarted ? l.compatPeerAnswering(widget.peerName) : l.compatPeerNotStarted(widget.peerName));

    if (s.iCompleted && !_review) {
      return ListView(controller: widget.scroll, padding: const EdgeInsets.fromLTRB(24, 24, 24, 24), children: [
        Center(
          child: Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: OlfaColors.primaryTint(), shape: BoxShape.circle),
            child: const Icon(Icons.check_rounded, size: 32, color: OlfaColors.primary),
          ),
        ),
        const SizedBox(height: 16),
        Text(l.compatDoneTitle, textAlign: TextAlign.center, style: t.h2),
        const SizedBox(height: 8),
        Text(l.compatWaiting(widget.peerName), textAlign: TextAlign.center, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted)),
        const SizedBox(height: 16),
        Center(child: OlfaTag(peer, icon: s.peerCompleted ? Icons.check_rounded : Icons.more_horiz_rounded)),
        const SizedBox(height: 28),
        SecondaryButton(label: l.compatReview, icon: Icons.edit_outlined, onPressed: () => setState(() {
              _review = true;
              _i = 0;
            })),
        const SizedBox(height: 14),
        Text(l.compatPrivate, textAlign: TextAlign.center, style: t.caption),
      ]);
    }

    final i = _i.clamp(0, _qs.length - 1);
    final q = _qs[i];
    final reduce = MediaQuery.of(context).disableAnimations;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: OlfaRadius.all(3),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: s.myTotal == 0 ? 0 : s.myAnswered / s.myTotal),
              duration: reduce ? Duration.zero : const Duration(milliseconds: 260),
              builder: (_, v, __) => LinearProgressIndicator(value: v, minHeight: 4, color: OlfaColors.primary, backgroundColor: OlfaColors.gray),
            ),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Icon(compatDomainIcon(q.domain), size: 16, color: OlfaColors.textMuted),
            const SizedBox(width: 6),
            Expanded(child: Text(compatDomainLabel(l, q.domain), style: t.caption)),
            if (s.round > 1) ...[OlfaTag(l.compatRound(s.round), style: OlfaTagStyle.accent), const SizedBox(width: 8)],
            Text('${i + 1} / ${_qs.length}', textDirection: TextDirection.ltr, style: t.caption.copyWith(fontWeight: FontWeight.w600)),
          ]),
        ]),
      ),
      Expanded(
        // one scroll view (the sheet drags through it); only its content changes per question
        child: ListView(controller: widget.scroll, padding: const EdgeInsets.fromLTRB(24, 28, 24, 16), children: [
          AnimatedSwitcher(
          duration: reduce ? Duration.zero : const Duration(milliseconds: 240),
          transitionBuilder: (child, a) {
            final dir = Directionality.of(context) == TextDirection.rtl ? -1.0 : 1.0;
            final dx = (child.key == ValueKey(q.id) ? 0.08 : -0.08) * dir * (_forward ? 1 : -1);
            return FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(a), child: child));
          },
          layoutBuilder: (current, previous) => Stack(alignment: AlignmentDirectional.topStart, children: [...previous, if (current != null) current]),
          child: Column(
            key: ValueKey(q.id),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (q.core)
                Padding(padding: const EdgeInsets.only(bottom: 10), child: Align(alignment: AlignmentDirectional.centerStart, child: OlfaTag(l.compatCoreTag, style: OlfaTagStyle.accent))),
              Semantics(header: true, child: Text(q.text(lang), style: t.h2)),
              const SizedBox(height: 22),
              for (final o in q.options)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _OptionRow(label: o.text(lang), selected: q.answer == o.key, onTap: () => _pick(q, o.key)),
                ),
            ],
          ),
          ),
        ]),
      ),
      const Divider(height: 1),
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 8),
        child: Row(children: [
          TextButton.icon(
            onPressed: i > 0 ? () => _go(i - 1) : null,
            icon: const Icon(Icons.chevron_left_rounded), // mirrors in RTL
            label: Text(l.compatBack),
          ),
          Expanded(child: Text(peer, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption)),
          TextButton(
            onPressed: q.answer != null && i < _qs.length - 1 ? () => _go(i + 1) : null,
            child: Row(mainAxisSize: MainAxisSize.min, children: [Text(l.compatSkipAhead), const Icon(Icons.chevron_right_rounded)]),
          ),
        ]),
      ),
    ]);
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? OlfaColors.primaryTint() : OlfaColors.white,
        shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(16), side: BorderSide(color: selected ? OlfaColors.primary : OlfaColors.gray, width: selected ? 1.4 : 1)),
        child: InkWell(
          customBorder: RoundedRectangleBorder(borderRadius: OlfaRadius.all(16)),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 14, 12),
              child: Row(children: [
                Expanded(child: Text(label, style: t.bodyMedium.copyWith(fontWeight: selected ? FontWeight.w600 : FontWeight.w400))),
                const SizedBox(width: 10),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? OlfaColors.primary : OlfaColors.white,
                    border: Border.all(color: selected ? OlfaColors.primary : OlfaColors.markGray, width: 1.5),
                  ),
                  child: selected ? const Icon(Icons.check_rounded, size: 15, color: OlfaColors.white) : null,
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

// ───────────── the result in the thread ─────────────

/// The result in the middle of the conversation: one number, core and
/// secondary, and the way into the report. Everything else is in the report.
class CompatResultCard extends StatelessWidget {
  const CompatResultCard({super.key, required this.result, this.conversationId});
  final CompatResult result;
  final String? conversationId;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(color: OlfaColors.white, borderRadius: OlfaRadius.all(20), border: Border.all(color: OlfaColors.gray)),
          child: Semantics(
            container: true,
            label: '${l.compatResultTitle}: ${result.score}%',
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Icon(Icons.join_inner_rounded, size: 16, color: OlfaColors.primary),
                    const SizedBox(width: 6),
                    Expanded(child: Text(l.compatResultTitle, style: t.caption.copyWith(fontWeight: FontWeight.w600))),
                    if (result.round > 1) OlfaTag(l.compatRound(result.round), style: OlfaTagStyle.accent),
                  ]),
                  const SizedBox(height: 8),
                  Text('${result.score}%', textDirection: TextDirection.ltr, style: t.number(40, color: OlfaColors.primary)),
                  const SizedBox(height: 10),
                  _MiniBar(label: l.compatCore, value: result.core, strong: true),
                  const SizedBox(height: 6),
                  _MiniBar(label: l.compatSecondary, value: result.secondary),
                  if (result.talkAbout.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(l.compatTalkAbout(result.talkAbout.length), style: t.bodySmall.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w600)),
                  ],
                ]),
              ),
              if (conversationId != null) ...[
                const Divider(height: 1),
                InkWell(
                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(20)),
                  onTap: () => showCompatReport(context, conversationId: conversationId!, round: result.round),
                  child: SizedBox(
                    height: 46,
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text(l.compatOpenReport, style: t.bodySmall.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w700)),
                      const Icon(Icons.chevron_right_rounded, size: 18, color: OlfaColors.primary),
                    ]),
                  ),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class _MiniBar extends StatelessWidget {
  const _MiniBar({required this.label, required this.value, this.strong = false});
  final String label;
  final int? value;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Row(children: [
      SizedBox(width: 64, child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption)),
      Expanded(
        child: ClipRRect(
          borderRadius: OlfaRadius.all(3),
          child: LinearProgressIndicator(value: (value ?? 0) / 100, minHeight: 5, color: strong ? OlfaColors.primary : OlfaColors.black, backgroundColor: OlfaColors.gray),
        ),
      ),
      const SizedBox(width: 8),
      SizedBox(width: 38, child: Text(value == null ? '—' : '$value%', textAlign: TextAlign.end, textDirection: TextDirection.ltr, style: t.caption.copyWith(fontWeight: FontWeight.w700))),
    ]);
  }
}

String _trendText(AppLocalizations l, int d) => d > 0 ? l.compatTrendUp(d) : (d < 0 ? l.compatTrendDown(-d) : l.compatTrendSame);

// ───────────── the shared report ─────────────

final _compatReportProvider = FutureProvider.autoDispose.family<CompatReport, (String, int?)>(
  (ref, k) => ref.watch(messagingRepositoryProvider).compatReport(k.$1, round: k.$2),
);

/// One round's report: the number, three tabs (to discuss · different ·
/// agree) with both answers, the areas, the rounds so far and the next round.
/// The server builds it only once both finished the round.
class _ReportView extends ConsumerStatefulWidget {
  const _ReportView({required this.conversationId, required this.state, required this.initialRound, required this.scroll, required this.starting, required this.onStart});
  final String conversationId;
  final CompatState state;
  final int? initialRound;
  final ScrollController scroll;
  final bool starting;
  final VoidCallback onStart;
  @override
  ConsumerState<_ReportView> createState() => _ReportViewState();
}

class _ReportViewState extends ConsumerState<_ReportView> {
  int? _round;
  CompatVerdict? _tab;

  @override
  void initState() {
    super.initState();
    _round = widget.initialRound;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final s = widget.state;
    final key = (widget.conversationId, _round);
    return ref.watch(_compatReportProvider(key)).when(
          skipLoadingOnReload: true,
          loading: () => const Center(child: CircularProgressIndicator(color: OlfaColors.primary)),
          error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(_compatReportProvider(key))),
          data: (r) {
            final groups = {CompatVerdict.discuss: r.discuss, CompatVerdict.differ: r.differences, CompatVerdict.agree: r.agreements};
            final tab = _tab ?? (r.discuss.isNotEmpty ? CompatVerdict.discuss : (r.differences.isNotEmpty ? CompatVerdict.differ : CompatVerdict.agree));
            final items = groups[tab]!;
            final next = s.next;
            final latest = s.history.isEmpty || r.result.round == s.history.last.round;
            return ListView(controller: widget.scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 28), children: [
              Text(l.compatReportTitle, style: t.h2),
              if (s.history.length > 1) ...[
                const SizedBox(height: 12),
                SizedBox(
                  height: 40,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    for (final h in s.history)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: OlfaChoice(
                          small: true,
                          selected: h.round == r.result.round,
                          label: '${l.compatRound(h.round)} · ${h.score}%',
                          onTap: () => setState(() {
                            _round = h.round;
                            _tab = null;
                          }),
                        ),
                      ),
                  ]),
                ),
              ],
              const SizedBox(height: 18),
              // the number, core and secondary
              Row(children: [
                SizedBox(
                  width: 84,
                  height: 84,
                  child: Stack(alignment: Alignment.center, children: [
                    SizedBox.expand(child: CircularProgressIndicator(value: r.result.score / 100, strokeWidth: 6, color: OlfaColors.primary, backgroundColor: OlfaColors.gray)),
                    Text('${r.result.score}%', textDirection: TextDirection.ltr, style: t.number(22)),
                  ]),
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _MiniBar(label: l.compatCore, value: r.result.core, strong: true),
                    const SizedBox(height: 8),
                    _MiniBar(label: l.compatSecondary, value: r.result.secondary),
                    if (r.trend != null) ...[
                      const SizedBox(height: 8),
                      Text(_trendText(l, r.trend!), style: t.caption.copyWith(fontWeight: FontWeight.w700, color: r.trend! < 0 ? OlfaColors.black : OlfaColors.primary)),
                    ],
                  ]),
                ),
              ]),
              const SizedBox(height: 20),
              _Tabs(
                selected: tab,
                counts: {for (final e in groups.entries) e.key: e.value.length},
                onSelect: (v) => setState(() => _tab = v),
              ),
              if (tab == CompatVerdict.discuss) ...[
                const SizedBox(height: 10),
                Text(l.compatDiscussHint, style: t.caption),
              ],
              const SizedBox(height: 12),
              if (items.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 18), child: Text(l.compatNoneHere, textAlign: TextAlign.center, style: t.bodySmall.copyWith(color: OlfaColors.textMuted))),
              for (final it in items) _TopicCard(item: it),
              const SizedBox(height: 4),
              Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 8),
                  title: Text(l.compatByDomain, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                  children: [
                    for (final d in r.result.domains)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(children: [
                          Icon(compatDomainIcon(d.domain), size: 16, color: OlfaColors.textMuted),
                          const SizedBox(width: 8),
                          Expanded(child: _MiniBar(label: compatDomainLabel(l, d.domain), value: d.score, strong: true)),
                        ]),
                      ),
                  ],
                ),
              ),
              Text(l.compatReportNote, style: t.caption),
              const SizedBox(height: 4),
              Text(l.compatCoreHint, style: t.caption),
              if (latest && next != null && s.status == CompatStatus.result) ...[
                const SizedBox(height: 22),
                if (next.ready) ...[
                  Text(l.compatNextReady(next.title[Localizations.localeOf(context).languageCode] ?? next.title['ar'] ?? ''), style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(l.compatNoRepeat, style: t.caption),
                  const SizedBox(height: 12),
                  PrimaryButton(label: l.compatStartRound(s.round + 1), loading: widget.starting, onPressed: widget.starting ? null : widget.onStart),
                ] else
                  InfoBanner(icon: Icons.event_outlined, text: l.compatNextOn(MaterialLocalizations.of(context).formatMediumDate(next.availableAt))),
              ],
            ]);
          },
        );
  }
}

class _Tabs extends StatelessWidget {
  const _Tabs({required this.selected, required this.counts, required this.onSelect});
  final CompatVerdict selected;
  final Map<CompatVerdict, int> counts;
  final ValueChanged<CompatVerdict> onSelect;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    String label(CompatVerdict v) => switch (v) {
          CompatVerdict.discuss => l.compatTabDiscuss,
          CompatVerdict.differ => l.compatTabDiffer,
          CompatVerdict.agree => l.compatTabAgree,
        };
    return Container(
      height: 44,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: OlfaColors.gray, borderRadius: OlfaRadius.all(22)),
      child: Row(children: [
        for (final v in CompatVerdict.values.reversed) // discuss · differ · agree
          Expanded(
            child: Semantics(
              selected: v == selected,
              button: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelect(v),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: v == selected ? OlfaColors.white : Colors.transparent, borderRadius: OlfaRadius.all(19)),
                  child: Text(
                    '${label(v)} · ${counts[v] ?? 0}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.bodySmall.copyWith(fontWeight: v == selected ? FontWeight.w700 : FontWeight.w500, color: v == selected ? OlfaColors.primary : OlfaColors.black),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class _TopicCard extends StatelessWidget {
  const _TopicCard({required this.item});
  final CompatTopicView item;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final lang = Localizations.localeOf(context).languageCode;
    String tx(Map<String, String> m) => m[lang] ?? m['ar'] ?? m.values.firstOrNull ?? '';
    Widget answer(String who, String text, bool mine) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 84, child: Text(who, style: t.caption.copyWith(color: mine ? OlfaColors.primary : OlfaColors.textMuted, fontWeight: FontWeight.w600))),
            Expanded(child: Text(text, style: t.bodySmall)),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: OlfaCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        borderColor: OlfaColors.gray,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(compatDomainIcon(item.domain), size: 14, color: OlfaColors.textMuted),
            const SizedBox(width: 6),
            Expanded(child: Text(compatDomainLabel(l, item.domain), style: t.caption)),
            if (item.core) OlfaTag(l.compatCoreTag, style: OlfaTagStyle.accent),
          ]),
          const SizedBox(height: 6),
          Text(tx(item.prompt), style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          answer(l.compatYou, tx(item.mine), true),
          answer(l.compatThem, tx(item.theirs), false),
        ]),
      ),
    );
  }
}
