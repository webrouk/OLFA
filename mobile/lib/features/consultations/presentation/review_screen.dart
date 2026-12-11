import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/failure.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/models/models.dart';
import '../application/consultation_providers.dart';
import '../data/consultations_repository_impl.dart';

/// Mandatory questionnaire after every completed consultation.
///
/// Five quality ratings, then direct and indirect questions about whether the
/// counselor tried to continue outside Meetedia. The client must answer before
/// booking again; answers are confidential — counselors see only the overall
/// stars and the comment, never who answered the other questions or how.
class ConsultationReviewScreen extends ConsumerStatefulWidget {
  const ConsultationReviewScreen({super.key, required this.consultationId, this.counselorName});
  final String consultationId;
  final String? counselorName;
  @override
  ConsumerState<ConsultationReviewScreen> createState() => _ConsultationReviewScreenState();
}

class _ConsultationReviewScreenState extends ConsumerState<ConsultationReviewScreen> {
  ReviewAnswers _a = const ReviewAnswers();
  final _comment = TextEditingController();
  final _reason = TextEditingController();
  bool? _happened; // "did the consultation take place?" — first question
  bool _busy = false, _submitted = false;

  /// The questionnaire as short steps: 0 did it happen · 1 ratings ·
  /// 2 next steps · 3 safety and a comment. Answers are kept when going back.
  int _step = 0;
  static const _steps = 4;

  bool _stepComplete(int i) => switch (i) {
        0 => _happened == true,
        1 => _a.rating > 0 && _a.quality > 0 && _a.commitment > 0 && _a.effectiveness > 0 && _a.outcome > 0,
        2 => _a.nextSession != null && _a.nextChannel != null,
        _ => _a.complete,
      };

  void _next() {
    if (_happened == false) {
      _report();
      return;
    }
    if (!_stepComplete(_step)) {
      setState(() => _submitted = true);
      showToast(context, AppLocalizations.of(context).answerAllQuestions);
      return;
    }
    if (_step == _steps - 1) {
      _submit();
      return;
    }
    setState(() {
      _submitted = false;
      _step++;
    });
  }

  @override
  void dispose() {
    _comment.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _report() async {
    final l = AppLocalizations.of(context);
    if (_reason.text.trim().length < 3) {
      setState(() => _submitted = true);
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(consultationsRepositoryProvider).reportNotHappened(widget.consultationId, _reason.text.trim());
      ref.invalidate(myConsultationsProvider);
      ref.invalidate(pendingReviewsProvider);
      if (!mounted) return;
      showToast(context, l.notHappenedSent);
      context.pop();
    } on Failure catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_happened == false) return _report();
    if (_happened == null) {
      setState(() => _submitted = true);
      showToast(context, AppLocalizations.of(context).answerAllQuestions);
      return;
    }
    setState(() => _submitted = true);
    if (!_a.complete) {
      showToast(context, AppLocalizations.of(context).answerAllQuestions);
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(consultationsRepositoryProvider).review(widget.consultationId, _a.copyWith(comment: _comment.text));
      ref.invalidate(myConsultationsProvider);
      ref.invalidate(pendingReviewsProvider);
      if (!mounted) return;
      showToast(context, AppLocalizations.of(context).ratingThanks);
      context.pop();
    } on Failure catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    Widget stars(String label, int value, ValueChanged<int> on) {
      final missing = _submitted && value == 0;
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600, color: missing ? OlfaColors.primary : null)),
          const SizedBox(height: 4),
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (var i = 1; i <= 5; i++)
              Semantics(
                button: true,
                selected: i <= value,
                label: l.ratingOutOf5('$i'),
                child: InkResponse(
                  onTap: () => on(i),
                  radius: 24,
                  child: Padding(padding: const EdgeInsets.all(4), child: Icon(i <= value ? Icons.star_rounded : Icons.star_outline_rounded, size: 34, color: OlfaColors.primary)),
                ),
              ),
            if (value > 0)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 6),
                child: Text(
                  switch (value) { 1 => l.rateWord1, 2 => l.rateWord2, 3 => l.rateWord3, 4 => l.rateWord4, _ => l.rateWord5 },
                  style: t.bodySmall.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w600),
                ),
              ),
          ]),
        ]),
      );
    }

    Widget choice<T>(String question, List<T> options, String Function(T) label, T? value, ValueChanged<T> on, {String? hint}) {
      final missing = _submitted && value == null;
      return Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(question, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600, color: missing ? OlfaColors.primary : null)),
          if (hint != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(hint, style: t.caption)),
          const SizedBox(height: 8),
          ChoiceWrap<T>(options: options, label: label, isSelected: (o) => o == value, onTap: on),
        ]),
      );
    }

    String yn(YesNoUnsure v) => switch (v) { YesNoUnsure.no => l.answerNo, YesNoUnsure.yes => l.answerYes, YesNoUnsure.unsure => l.answerUnsure };

    final titles = [l.qSessionHappened, l.reviewSessionQuality, l.reviewNextSteps, l.reviewSafety];
    final last = _step == _steps - 1;
    return PopScope(
      // back goes to the previous question first
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step > 0) setState(() => _step--);
      },
      child: FormPage(
        title: l.reviewTitle,
        action: PrimaryButton(
          label: _happened == false ? l.reportNotHappened : (last ? l.submitReview : l.continueLabel),
          icon: _happened == false || last ? null : Icons.arrow_forward_rounded,
          loading: _busy,
          onPressed: _busy ? null : _next,
        ),
        children: [
          if (_step == 0) ...[
            PageHeading(widget.counselorName == null ? l.reviewHeading : l.reviewHeadingNamed(widget.counselorName!), body: l.reviewIntro),
            InfoBanner(text: l.escrowReviewNote, icon: Icons.account_balance_wallet_outlined, accent: true),
          ],
          // progress: step n of 4 and its title
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 6),
            child: Semantics(
              label: l.reviewStepOf(_step + 1, _steps),
              child: Row(children: [
                for (var k = 0; k < _steps; k++)
                  Expanded(
                    child: Container(
                      height: 4,
                      margin: const EdgeInsetsDirectional.only(end: 4),
                      decoration: BoxDecoration(color: k <= _step ? OlfaColors.primary : OlfaColors.gray, borderRadius: OlfaRadius.all(2)),
                    ),
                  ),
              ]),
            ),
          ),
          Row(children: [
            Expanded(child: Text(titles[_step], style: t.h3)),
            ExcludeSemantics(child: Text('${_step + 1}/$_steps', textDirection: TextDirection.ltr, style: t.caption)),
          ]),
          const SizedBox(height: 12),
          if (_step == 0) ...[
          ChoiceWrap<bool>(
            options: const [true, false],
            label: (v) => v ? l.sessionHappenedYes : l.sessionHappenedNo,
            isSelected: (v) => _happened == v,
            onTap: (v) => setState(() => _happened = v),
          ),
          if (_submitted && _happened == null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(l.answerAllQuestions, style: t.caption.copyWith(color: OlfaColors.primary))),
          if (_happened == false) ...[
            const SizedBox(height: 16),
            OlfaTextField(
              label: l.notHappenedReason,
              hint: l.notHappenedHint,
              controller: _reason,
              maxLines: 4,
              maxLength: 500,
              error: _submitted && _reason.text.trim().length < 3 ? l.errorMessageShort : null,
            ),
            InfoBanner(text: l.notHappenedNote, icon: Icons.shield_outlined),
          ],
          ],
          if (_step == 1) ...[
          OlfaCard(
            padding: const EdgeInsets.all(14),
            color: OlfaColors.primaryTint(),
            borderColor: OlfaColors.primaryTint(0.2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.lock_outline_rounded, color: OlfaColors.primary, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(l.reviewConfidential, style: t.bodySmall)),
            ]),
          ),
          stars(l.qOverall, _a.rating, (v) => setState(() => _a = _a.copyWith(rating: v))),
          stars(l.qQuality, _a.quality, (v) => setState(() => _a = _a.copyWith(quality: v))),
          stars(l.qCommitment, _a.commitment, (v) => setState(() => _a = _a.copyWith(commitment: v))),
          stars(l.qEffectiveness, _a.effectiveness, (v) => setState(() => _a = _a.copyWith(effectiveness: v))),
          stars(l.qOutcome, _a.outcome, (v) => setState(() => _a = _a.copyWith(outcome: v))),
          ],
          if (_step == 2) ...[
          choice<NextSession>(
            l.qNextSession,
            NextSession.values,
            (v) => switch (v) {
              NextSession.bookedInApp => l.nsBookedInApp,
              NextSession.planInApp => l.nsPlanInApp,
              NextSession.agreedOutside => l.nsAgreedOutside,
              NextSession.notDiscussed => l.nsNotDiscussed,
              NextSession.no => l.nsNo,
            },
            _a.nextSession,
            (v) => setState(() => _a = _a.copyWith(nextSession: v)),
          ),
          choice<NextChannel>(
            l.qNextChannel,
            NextChannel.values,
            (v) => switch (v) { NextChannel.olfa => l.ncOlfa, NextChannel.direct => l.ncDirect, NextChannel.otherApp => l.ncOtherApp, NextChannel.undecided => l.ncUndecided },
            _a.nextChannel,
            (v) => setState(() => _a = _a.copyWith(nextChannel: v)),
          ),
          ],
          if (_step == 3) ...[
          choice<YesNoUnsure>(l.qContactShared, YesNoUnsure.values, yn, _a.contactShared, (v) => setState(() => _a = _a.copyWith(contactShared: v)), hint: l.qContactSharedHint),
          choice<YesNoUnsure>(l.qOffPlatformPayment, YesNoUnsure.values, yn, _a.offPlatformPayment, (v) => setState(() => _a = _a.copyWith(offPlatformPayment: v))),
          choice<YesNoUnsure>(l.qExternalChannel, YesNoUnsure.values, yn, _a.externalChannel, (v) => setState(() => _a = _a.copyWith(externalChannel: v)), hint: l.qExternalChannelHint),
          OlfaTextField(label: l.reviewComment, hint: l.reviewCommentHint, controller: _comment, maxLines: 3, maxLength: 1000),
          InfoBanner(text: l.reviewWhyOlfa, icon: Icons.shield_outlined),
          ],
          if (_step > 0)
            Center(
              child: TextButton.icon(
                onPressed: () => setState(() => _step--),
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
                label: Text(l.reviewPrevious),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// Shown once per session to members who have a completed consultation to review.
Future<void> promptPendingReview(BuildContext context, PendingReview p) async {
  final l = AppLocalizations.of(context);
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          width: 56,
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(18)),
          child: const Icon(Icons.rate_review_outlined, color: OlfaColors.primary),
        ),
        const SizedBox(height: 14),
        Text(l.reviewPromptTitle(p.counselorName), style: ctx.type.h2),
        const SizedBox(height: 6),
        Text(l.reviewPromptBody, style: ctx.type.bodyMedium.copyWith(color: OlfaColors.textMuted)),
        const SizedBox(height: 18),
        PrimaryButton(
          label: l.startReview,
          onPressed: () {
            Navigator.pop(ctx);
            context.push('/consultations/${p.consultationId}/review', extra: p.counselorName);
          },
        ),
        const SizedBox(height: 6),
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.later)),
      ]),
    ),
  );
}
