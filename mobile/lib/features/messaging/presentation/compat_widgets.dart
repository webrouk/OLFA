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

/// The questionnaire, inside the chat (a sheet over the conversation, which
/// stays loaded underneath). Every answer is saved as it is chosen.
Future<void> showCompatSheet(BuildContext context, {required String conversationId, required String peerName}) => showModalBottomSheet<void>(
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
        builder: (context, scroll) => _CompatSheetBody(conversationId: conversationId, peerName: peerName, scroll: scroll),
      ),
    );

class _CompatSheetBody extends ConsumerStatefulWidget {
  const _CompatSheetBody({required this.conversationId, required this.peerName, required this.scroll});
  final String conversationId;
  final String peerName;
  final ScrollController scroll;
  @override
  ConsumerState<_CompatSheetBody> createState() => _CompatSheetBodyState();
}

class _CompatSheetBodyState extends ConsumerState<_CompatSheetBody> {
  bool _starting = false;

  Future<void> _start() async {
    setState(() => _starting = true);
    try {
      await ref.read(compatControllerProvider(widget.conversationId).notifier).start();
    } on Failure catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _answer(String q, String o) async {
    HapticFeedback.selectionClick();
    try {
      await ref.read(compatControllerProvider(widget.conversationId).notifier).answer(q, o);
    } on Failure catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final lang = Localizations.localeOf(context).languageCode;
    final async = ref.watch(compatControllerProvider(widget.conversationId));
    return async.when(
      skipLoadingOnReload: true,
      loading: () => const Center(child: CircularProgressIndicator(color: OlfaColors.primary)),
      error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(compatControllerProvider(widget.conversationId))),
      data: (s) {
        if (!s.enabled) return Padding(padding: const EdgeInsets.all(24), child: Text(l.compatOff, style: t.bodyMedium));
        if (s.status == CompatStatus.notStarted) {
          return ListView(controller: widget.scroll, padding: const EdgeInsets.fromLTRB(24, 0, 24, 24), children: [
            Text(l.compatTitle, style: t.h2),
            const SizedBox(height: 10),
            Text(l.compatIntro, style: t.bodyMedium),
            const SizedBox(height: 18),
            for (final d in CompatDomain.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(children: [
                  Icon(compatDomainIcon(d), size: 20, color: OlfaColors.primary),
                  const SizedBox(width: 12),
                  Text(compatDomainLabel(l, d), style: t.bodyMedium),
                ]),
              ),
            const SizedBox(height: 8),
            InfoBanner(icon: Icons.lock_outline_rounded, text: l.compatPrivate),
            const SizedBox(height: 20),
            PrimaryButton(label: l.compatStart, loading: _starting, onPressed: _starting ? null : _start),
          ]);
        }
        if (s.status == CompatStatus.result && s.result != null) {
          return _CompatOverview(state: s, conversationId: widget.conversationId, scroll: widget.scroll, starting: _starting, onStart: _start);
        }
        // grouped by domain, in the order the server gave
        final groups = <CompatDomain, List<CompatQuestionItem>>{};
        for (final q in s.questions) {
          groups.putIfAbsent(q.domain, () => []).add(q);
        }
        var index = 0;
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(l.compatTitle, style: t.h3)),
                if (s.round > 1) OlfaTag(l.compatRound(s.round), style: OlfaTagStyle.accent),
              ]),
              if (s.packTitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(s.packTitle[lang] ?? s.packTitle['ar'] ?? '', style: t.caption),
              ],
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: OlfaRadius.all(4),
                    child: LinearProgressIndicator(
                      value: s.myTotal == 0 ? 0 : s.myAnswered / s.myTotal,
                      minHeight: 6,
                      color: OlfaColors.primary,
                      backgroundColor: OlfaColors.gray,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(l.compatMyProgress(s.myAnswered, s.myTotal), style: t.caption),
              ]),
              const SizedBox(height: 4),
              Text(
                s.peerCompleted ? l.compatPeerDone(widget.peerName) : (s.peerStarted ? l.compatPeerAnswering(widget.peerName) : l.compatPeerNotStarted(widget.peerName)),
                style: t.caption,
              ),
            ]),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              controller: widget.scroll,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                if (s.iCompleted && s.status != CompatStatus.result)
                  Padding(padding: const EdgeInsets.only(bottom: 12), child: InfoBanner(accent: true, icon: Icons.hourglass_top_rounded, text: l.compatWaiting(widget.peerName))),
                for (final g in groups.entries) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
                    child: Row(children: [
                      Icon(compatDomainIcon(g.key), size: 18, color: OlfaColors.primary),
                      const SizedBox(width: 8),
                      Text(compatDomainLabel(l, g.key), style: t.bodyMedium.copyWith(fontWeight: FontWeight.w700)),
                    ]),
                  ),
                  for (final q in g.value)
                    _QuestionCard(
                      number: ++index,
                      total: s.myTotal,
                      question: q,
                      lang: lang,
                      locked: s.status == CompatStatus.result,
                      onPick: (key) => _answer(q.id, key),
                    ),
                ],
                const SizedBox(height: 8),
                Text(l.compatPrivate, textAlign: TextAlign.center, style: t.caption),
              ],
            ),
          ),
        ]);
      },
    );
  }
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({required this.number, required this.total, required this.question, required this.lang, required this.locked, required this.onPick});
  final int number;
  final int total;
  final CompatQuestionItem question;
  final String lang;
  final bool locked;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: OlfaCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        borderColor: question.answer == null ? OlfaColors.gray : OlfaColors.primaryTint(0.6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(l.compatQuestionOf(number, total), style: t.caption)),
            if (question.core) OlfaTag(l.compatCoreTag, style: OlfaTagStyle.accent),
          ]),
          const SizedBox(height: 4),
          Text(question.text(lang), style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final o in question.options)
              OlfaChoice(label: o.text(lang), selected: question.answer == o.key, small: true, onTap: locked ? () {} : () => onPick(o.key)),
          ]),
        ]),
      ),
    );
  }
}

/// The result, as its own card in the middle of the conversation — not a
/// message bubble: score, the five areas, and what is worth talking about.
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
        constraints: const BoxConstraints(maxWidth: 340),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 10),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          decoration: BoxDecoration(color: OlfaColors.white, borderRadius: OlfaRadius.all(20), border: Border.all(color: OlfaColors.primary, width: 1.2)),
          child: Semantics(
            container: true,
            label: '${l.compatResultTitle}: ${result.score}%',
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.join_inner_rounded, size: 18, color: OlfaColors.primary),
                const SizedBox(width: 6),
                Text(l.compatResultTitle, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w700)),
                if (result.round > 1) ...[const SizedBox(width: 8), OlfaTag(l.compatRound(result.round), style: OlfaTagStyle.accent)],
              ]),
              const SizedBox(height: 12),
              SizedBox(
                width: 96,
                height: 96,
                child: Stack(alignment: Alignment.center, children: [
                  SizedBox.expand(child: CircularProgressIndicator(value: result.score / 100, strokeWidth: 7, color: OlfaColors.primary, backgroundColor: OlfaColors.gray)),
                  Text('${result.score}%', style: t.number(26)),
                ]),
              ),
              if (result.core != null || result.secondary != null) ...[
                const SizedBox(height: 12),
                _CoreSecondary(result: result),
              ],
              const SizedBox(height: 14),
              for (final d in result.domains)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    Icon(compatDomainIcon(d.domain), size: 16, color: OlfaColors.textMuted),
                    const SizedBox(width: 8),
                    SizedBox(width: 118, child: Text(compatDomainLabel(l, d.domain), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall)),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: OlfaRadius.all(3),
                        child: LinearProgressIndicator(value: d.score / 100, minHeight: 6, color: OlfaColors.primary, backgroundColor: OlfaColors.gray),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(width: 36, child: Text('${d.score}%', textAlign: TextAlign.end, style: t.caption.copyWith(fontWeight: FontWeight.w600))),
                  ]),
                ),
              const Divider(height: 18),
              Text(l.compatAgreed(result.agreed), style: t.bodySmall),
              if (result.talkAbout.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(l.compatTalkAbout(result.talkAbout.length), style: t.bodySmall.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w600)),
              ],
              if (conversationId != null) ...[
                const SizedBox(height: 12),
                SecondaryButton(
                  label: l.compatOpenReport,
                  icon: Icons.fact_check_outlined,
                  onPressed: () => showCompatReport(context, conversationId: conversationId!, round: result.round),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// Core and secondary agreement side by side (core = 70 % of the score).
class _CoreSecondary extends StatelessWidget {
  const _CoreSecondary({required this.result});
  final CompatResult result;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    Widget cell(String label, int? v, bool strong) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
            decoration: BoxDecoration(color: strong ? OlfaColors.primaryTint() : OlfaColors.gray, borderRadius: OlfaRadius.all(12)),
            child: Column(children: [
              Text(v == null ? '—' : '$v%', style: t.number(18).copyWith(color: strong ? OlfaColors.primary : OlfaColors.black)),
              Text(label, style: t.caption),
            ]),
          ),
        );
    return Semantics(
      label: '${l.compatCore} ${result.core ?? '-'}%, ${l.compatSecondary} ${result.secondary ?? '-'}%',
      child: ExcludeSemantics(
        child: Row(children: [cell(l.compatCore, result.core, true), const SizedBox(width: 8), cell(l.compatSecondary, result.secondary, false)]),
      ),
    );
  }
}

String _trendText(AppLocalizations l, int d) => d > 0 ? l.compatTrendUp(d) : (d < 0 ? l.compatTrendDown(-d) : l.compatTrendSame);

/// The sheet once a round has its result: latest score, every round so far
/// (how it changed), the next round, and the shared report.
class _CompatOverview extends StatelessWidget {
  const _CompatOverview({required this.state, required this.conversationId, required this.scroll, required this.starting, required this.onStart});
  final CompatState state;
  final String conversationId;
  final ScrollController scroll;
  final bool starting;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final lang = Localizations.localeOf(context).languageCode;
    final s = state;
    final next = s.next;
    return ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
      Text(l.compatTitle, style: t.h2),
      const SizedBox(height: 6),
      CompatResultCard(result: s.result!, conversationId: conversationId),
      if (s.trend != null)
        Center(
          child: Text(_trendText(l, s.trend!),
              style: t.bodySmall.copyWith(fontWeight: FontWeight.w700, color: s.trend! < 0 ? OlfaColors.black : OlfaColors.primary)),
        ),
      if (s.history.length > 1) ...[
        const SizedBox(height: 18),
        Text(l.compatHistoryTitle, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        for (final (i, h) in s.history.indexed)
          _HistoryRow(result: h, previous: i == 0 ? null : s.history[i - 1], onTap: () => showCompatReport(context, conversationId: conversationId, round: h.round)),
        if (s.overall != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: InfoBanner(icon: Icons.layers_outlined, text: '${l.compatOverall}: ${s.overall!.score}%  ·  ${l.compatCore} ${s.overall!.core ?? '—'}%  ·  ${l.compatSecondary} ${s.overall!.secondary ?? '—'}%'),
          ),
      ],
      const SizedBox(height: 16),
      if (next != null && next.ready) ...[
        InfoBanner(accent: true, icon: Icons.auto_awesome_rounded, text: '${l.compatNextReady(next.title[lang] ?? next.title['ar'] ?? '')}\n${l.compatNoRepeat}'),
        const SizedBox(height: 12),
        PrimaryButton(label: l.compatStartRound(s.round + 1), loading: starting, onPressed: starting ? null : onStart),
      ] else if (next != null)
        InfoBanner(icon: Icons.event_outlined, text: l.compatNextOn(MaterialLocalizations.of(context).formatMediumDate(next.availableAt))),
      const SizedBox(height: 12),
      Text(l.compatCoreHint, textAlign: TextAlign.center, style: t.caption),
    ]);
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.result, required this.previous, required this.onTap});
  final CompatResult result;
  final CompatResult? previous;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final d = previous == null ? null : result.score - previous!.score;
    return InkWell(
      onTap: onTap,
      borderRadius: OlfaRadius.all(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(children: [
          SizedBox(width: 74, child: Text(l.compatRound(result.round), style: t.bodySmall.copyWith(fontWeight: FontWeight.w600))),
          Expanded(
            child: ClipRRect(
              borderRadius: OlfaRadius.all(3),
              child: LinearProgressIndicator(value: result.score / 100, minHeight: 6, color: OlfaColors.primary, backgroundColor: OlfaColors.gray),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(width: 40, child: Text('${result.score}%', textAlign: TextAlign.end, style: t.bodySmall.copyWith(fontWeight: FontWeight.w700))),
          SizedBox(
            width: 44,
            child: Text(d == null ? '' : (d > 0 ? '+$d' : (d < 0 ? '−${-d}' : '=')), textAlign: TextAlign.end, style: t.caption.copyWith(color: (d ?? 0) > 0 ? OlfaColors.primary : OlfaColors.textMuted)),
          ),
          const Icon(Icons.chevron_right_rounded, size: 18, color: OlfaColors.primary),
        ]),
      ),
    );
  }
}

final _compatReportProvider = FutureProvider.autoDispose.family<CompatReport, (String, int?)>(
  (ref, k) => ref.watch(messagingRepositoryProvider).compatReport(k.$1, round: k.$2),
);

/// The shared report of one round: where you agree, the differences and the
/// topics worth talking about — both answers side by side. The server only
/// builds it once both of you finished the round.
Future<void> showCompatReport(BuildContext context, {required String conversationId, int? round}) => showModalBottomSheet<void>(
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
        builder: (context, scroll) => _CompatReportBody(conversationId: conversationId, round: round, scroll: scroll),
      ),
    );

class _CompatReportBody extends ConsumerWidget {
  const _CompatReportBody({required this.conversationId, required this.round, required this.scroll});
  final String conversationId;
  final int? round;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final key = (conversationId, round);
    return ref.watch(_compatReportProvider(key)).when(
          loading: () => const Center(child: CircularProgressIndicator(color: OlfaColors.primary)),
          error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(_compatReportProvider(key))),
          data: (r) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 28), children: [
            Row(children: [
              Expanded(child: Text(l.compatReportTitle, style: t.h2)),
              OlfaTag(l.compatRound(r.result.round), style: OlfaTagStyle.accent),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              SizedBox(
                width: 76,
                height: 76,
                child: Stack(alignment: Alignment.center, children: [
                  SizedBox.expand(child: CircularProgressIndicator(value: r.result.score / 100, strokeWidth: 6, color: OlfaColors.primary, backgroundColor: OlfaColors.gray)),
                  Text('${r.result.score}%', style: t.number(20)),
                ]),
              ),
              const SizedBox(width: 14),
              Expanded(child: _CoreSecondary(result: r.result)),
            ]),
            if (r.trend != null) ...[
              const SizedBox(height: 8),
              Text(_trendText(l, r.trend!), style: t.bodySmall.copyWith(fontWeight: FontWeight.w700, color: r.trend! < 0 ? OlfaColors.black : OlfaColors.primary)),
            ],
            const SizedBox(height: 12),
            InfoBanner(icon: Icons.visibility_outlined, text: l.compatReportNote),
            _ReportSection(title: l.compatDiscussTitle, hint: l.compatDiscussHint, icon: Icons.forum_outlined, items: r.discuss, accent: true),
            _ReportSection(title: l.compatDifferencesTitle, icon: Icons.compare_arrows_rounded, items: r.differences),
            _ReportSection(title: l.compatAgreementsTitle, icon: Icons.check_circle_outline_rounded, items: r.agreements),
            const SizedBox(height: 10),
            Text(l.compatCoreHint, textAlign: TextAlign.center, style: t.caption),
          ]),
        );
  }
}

class _ReportSection extends StatelessWidget {
  const _ReportSection({required this.title, required this.icon, required this.items, this.hint, this.accent = false});
  final String title;
  final String? hint;
  final IconData icon;
  final List<CompatTopicView> items;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final lang = Localizations.localeOf(context).languageCode;
    String tx(Map<String, String> m) => m[lang] ?? m['ar'] ?? m.values.firstOrNull ?? '';
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(
          header: true,
          child: Row(children: [
            Icon(icon, size: 19, color: OlfaColors.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w700))),
            OlfaTag('${items.length}', style: accent ? OlfaTagStyle.primary : OlfaTagStyle.neutral),
          ]),
        ),
        if (hint != null) ...[const SizedBox(height: 4), Text(hint!, style: t.caption)],
        const SizedBox(height: 8),
        if (items.isEmpty) Text(l.compatNoneHere, style: t.bodySmall.copyWith(color: OlfaColors.textMuted)),
        for (final it in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: OlfaCard(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              borderColor: accent ? OlfaColors.primaryTint(0.6) : OlfaColors.gray,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(compatDomainIcon(it.domain), size: 15, color: OlfaColors.textMuted),
                  const SizedBox(width: 6),
                  Expanded(child: Text(compatDomainLabel(l, it.domain), style: t.caption)),
                  if (it.core) OlfaTag(l.compatCoreTag, style: OlfaTagStyle.accent),
                  const SizedBox(width: 6),
                  Text('${it.agreement}%', style: t.caption.copyWith(fontWeight: FontWeight.w700)),
                ]),
                const SizedBox(height: 6),
                Text(tx(it.prompt), style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                _AnswerLine(who: l.compatYou, text: tx(it.mine), mine: true),
                const SizedBox(height: 4),
                _AnswerLine(who: l.compatThem, text: tx(it.theirs), mine: false),
              ]),
            ),
          ),
      ]),
    );
  }
}

class _AnswerLine extends StatelessWidget {
  const _AnswerLine({required this.who, required this.text, required this.mine});
  final String who;
  final String text;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        width: 8,
        height: 8,
        margin: const EdgeInsetsDirectional.only(top: 6, end: 8),
        decoration: BoxDecoration(color: mine ? OlfaColors.primary : OlfaColors.black, shape: BoxShape.circle),
      ),
      Expanded(
        child: Text.rich(TextSpan(children: [
          if (who.isNotEmpty) TextSpan(text: '$who: ', style: const TextStyle(fontWeight: FontWeight.w700)),
          TextSpan(text: text),
        ]), style: t.bodySmall),
      ),
    ]);
  }
}
