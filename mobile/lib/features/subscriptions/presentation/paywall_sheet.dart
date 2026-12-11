import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/errors/failure.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/network/api_client.dart' show useApi;
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/labels.dart';
import '../../../shared/components/money.dart';
import '../../../shared/models/models.dart';
import '../../../shared/components/subscription_card.dart' show memberPlanFeatures, PremiumLengthPicker;
import '../application/entitlements_controller.dart';

/// Why the paywall opened: the limit that was just reached.
enum PaywallReason { likes, messages, undos, compliments }

/// Maps a server/app quota name ("likes", "messages", …) to a reason; null when
/// the limit isn't a plan limit (the caller shows its own message then).
PaywallReason? paywallReasonFor(String quota) => switch (quota) {
      'likes' => PaywallReason.likes,
      'messages' => PaywallReason.messages,
      'undos' => PaywallReason.undos,
      'compliments' => PaywallReason.compliments,
      _ => null,
    };

/// Opens the upgrade sheet for [reason]. Returns true when a plan was activated
/// (the screen underneath keeps its state either way — the card, the draft).
Future<bool> showPaywall(BuildContext context, PaywallReason reason) async {
  final r = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: OlfaColors.white,
    builder: (_) => PaywallSheet(reason: reason),
  );
  return r ?? false;
}

enum _Phase { choosing, buying, success, pending }

/// Upgrade sheet shown at a usage limit. Everything it shows comes from the
/// server: the user's plan and usage (entitlements), the plans and their limits
/// and features (dashboard-managed), durations, and the price — the store's
/// localized price, or the dashboard reference price if the store can't be
/// reached. Purchases go through the platform store; the server verifies each
/// one before the plan is granted (the app finishes the store transaction only
/// after that). States: choosing → buying → success | pending (Ask to Buy /
/// slow payment); a cancel returns to choosing with nothing charged; a failure
/// shows why and lets the user retry.
class PaywallSheet extends ConsumerStatefulWidget {
  const PaywallSheet({super.key, required this.reason});
  final PaywallReason reason;

  @override
  ConsumerState<PaywallSheet> createState() => _PaywallSheetState();
}

class _PaywallSheetState extends ConsumerState<PaywallSheet> {
  _Phase _phase = _Phase.choosing;
  PlanCode? _selected;
  PlanCode? _bought;
  String? _notice; // cancelled / failure text under the options
  bool _noticeIsError = false;
  bool _restoring = false;

  @override
  void initState() {
    super.initState();
    // Fresh plans and usage every time: dashboard edits show up without an app update.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.invalidate(plansProvider);
      ref.read(entitlementsProvider.notifier).refresh();
    });
  }

  String _price(AppLocalizations l, PlanInfo p) {
    // the lengths and their prices are right under the plan
    if (p.offers.isNotEmpty) return l.lenChoose;
    final base = p.localizedPrice ?? (p.referencePriceMinor != null && p.currency != null ? money(context, p.referencePriceMinor!, p.currency!) : l.priceFromStore);
    return '$base / ${_period(l, p.durationDays)}';
  }

  String _period(AppLocalizations l, int days) => switch (days) {
        7 => l.periodWeek,
        30 => l.periodMonth,
        365 => l.periodYear,
        _ => l.periodDays(days),
      };

  String _time(DateTime? t) {
    if (t == null) return '';
    final loc = switch (langOf(context)) { 'ar' => 'ar_AE', 'fr' => 'fr', 'es' => 'es', _ => 'en' };
    final local = t.toLocal();
    final now = DateTime.now();
    final sameDay = local.year == now.year && local.month == now.month && local.day == now.day;
    return sameDay ? DateFormat.jm(loc).format(local) : DateFormat.MMMd(loc).add_jm().format(local);
  }

  int _days = 365; // Premium's length; the year is the best value

  Future<void> _buy(PlanCode code) async {
    final l = AppLocalizations.of(context);
    if (!useApi) {
      // Demo build: no store sheet, so confirm here instead.
      final ok = await showConfirmation(context, title: l.confirmPurchaseTitle(l.planLabel(code)), body: l.confirmPurchaseBody, confirmLabel: l.subscribe, icon: Icons.workspace_premium_outlined);
      if (!ok || !mounted) return;
    }
    setState(() {
      _phase = _Phase.buying;
      _notice = null;
    });
    try {
      final pending = await ref.read(entitlementsProvider.notifier).purchase(code, durationDays: _days);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _bought = code;
        _phase = pending ? _Phase.pending : _Phase.success;
      });
    } on ServerFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.choosing;
        _noticeIsError = e.code != 'purchase_cancelled';
        _notice = switch (e.code) {
          'purchase_cancelled' => l.paywallCancelled,
          'store_unavailable' => l.storeUnavailable,
          'product_unavailable' => l.productUnavailable,
          'purchase_failed' => l.purchaseFailed,
          _ => failureMessage(context, e),
        };
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.choosing;
        _noticeIsError = true;
        _notice = failureMessage(context, e);
      });
    }
  }

  Future<void> _restore() async {
    final l = AppLocalizations.of(context);
    setState(() => _restoring = true);
    try {
      final n = await ref.read(entitlementsProvider.notifier).restore();
      if (!mounted) return;
      setState(() {
        _noticeIsError = false;
        _notice = n > 0 ? l.restoredToast : l.nothingToRestore;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _noticeIsError = true;
          _notice = failureMessage(context, e);
        });
      }
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ent = ref.watch(entitlementsProvider).valueOrNull;
    final plans = ref.watch(plansProvider);
    return PopScope(
      canPop: _phase != _Phase.buying, // never leave mid-payment
      child: AnimatedSize(
        duration: motion(context, const Duration(milliseconds: 220)),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.paddingOf(context).bottom),
          child: switch (_phase) {
            _Phase.success => _Done(
                icon: Icons.check_circle_rounded,
                title: l.paywallSuccessTitle(l.planLabel(_bought!)),
                body: l.paywallSuccessBody,
                button: l.paywallContinue,
                onTap: () => Navigator.of(context).pop(true),
              ),
            _Phase.pending => _Done(
                icon: Icons.hourglass_top_rounded,
                title: l.paywallPendingTitle,
                body: l.purchasePending,
                button: l.paywallContinue,
                onTap: () => Navigator.of(context).pop(false),
              ),
            _ => AsyncView<List<PlanInfo>>(
                value: plans,
                onRetry: () => ref.invalidate(plansProvider),
                loading: const SizedBox(height: 280, child: Center(child: CircularProgressIndicator(color: OlfaColors.primary))),
                data: (all) => _choosing(l, ent, all),
              ),
          },
        ),
      ),
    );
  }

  Widget _choosing(AppLocalizations l, Entitlements? ent, List<PlanInfo> all) {
    final t = context.type;
    final current = ent?.plan ?? PlanCode.free;
    final upgrades = all.where((p) => p.code != PlanCode.free && p.code.index > current.index).toList();
    final sel = _selected ?? (upgrades.where((p) => p.highlight).firstOrNull ?? upgrades.firstOrNull)?.code;
    final buying = _phase == _Phase.buying;
    final (icon, title, body) = _header(l, ent, current, upgrades.isEmpty);

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.86),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                Center(
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(color: OlfaColors.primaryTint(), shape: BoxShape.circle),
                    child: Icon(icon, color: OlfaColors.primary, size: 28),
                  ),
                ),
                const SizedBox(height: 12),
                Semantics(header: true, child: Text(title, style: t.h2, textAlign: TextAlign.center)),
                const SizedBox(height: 6),
                Text(body, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted), textAlign: TextAlign.center),
                const SizedBox(height: 18),
                for (final p in upgrades) ...[
                  _Option(
                    plan: p,
                    reason: widget.reason,
                    price: _price(l, p),
                    selected: sel == p.code,
                    enabled: !buying,
                    onTap: () => setState(() => _selected = p.code),
                  ),
                  const SizedBox(height: 10),
                  if (p.offers.isNotEmpty) ...[
                    PremiumLengthPicker(
                      offers: p.offers,
                      selectedDays: p.offers.any((o) => o.durationDays == _days) ? _days : p.offers.last.durationDays,
                      onChanged: (d) => setState(() => _days = d),
                      enabled: !buying,
                    ),
                    const SizedBox(height: 10),
                  ],
                ],
                if (_notice != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InfoBanner(text: _notice!, icon: _noticeIsError ? Icons.error_outline_rounded : Icons.info_outline_rounded, accent: _noticeIsError),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          if (sel != null)
            PrimaryButton(label: buying ? l.paywallProcessing : l.subscribeTo(l.planLabel(sel)), loading: buying, onPressed: buying ? null : () => _buy(sel))
          else
            PrimaryButton(label: l.paywallContinue, onPressed: () => Navigator.of(context).pop(false)),
          if (sel != null)
            TextButton(onPressed: buying ? null : () => Navigator.of(context).pop(false), child: Text(l.paywallLater)),
          if (sel != null) ...[
            Text(l.autoRenewNote, style: t.caption, textAlign: TextAlign.center),
            Wrap(alignment: WrapAlignment.center, children: [
              TextButton(onPressed: buying || _restoring ? null : _restore, child: Text(_restoring ? l.restoring : l.restorePurchases)),
              TextButton(onPressed: buying ? null : () => context.push(Routes.terms), child: Text(l.terms)),
              TextButton(onPressed: buying ? null : () => context.push(Routes.privacyPolicy), child: Text(l.privacyPolicy)),
            ]),
          ],
        ],
      ),
    );
  }

  /// Icon, title and the "why am I seeing this" line, from the user's real usage.
  (IconData, String, String) _header(AppLocalizations l, Entitlements? e, PlanCode current, bool topPlan) {
    final plan = l.planLabel(current);
    final at = _time(e?.resetsAt);
    final body = switch (widget.reason) {
      PaywallReason.likes => l.paywallLikesBody(e?.dailyLikes ?? 0, plan, at),
      PaywallReason.messages => l.paywallMessagesBody(e?.dailyMessages ?? 0, plan, at),
      PaywallReason.undos => (e?.dailyUndos ?? 0) == 0 ? l.paywallUndosLocked(plan) : l.paywallUndosBody(e!.dailyUndos, plan, at),
      PaywallReason.compliments => l.paywallComplimentsBody(e?.monthlyCompliments ?? 0, plan, _time(e?.complimentsResetAt)),
    };
    final (icon, title) = switch (widget.reason) {
      PaywallReason.likes => (Icons.favorite_rounded, l.paywallLikesTitle),
      PaywallReason.messages => (Icons.chat_bubble_rounded, l.paywallMessagesTitle),
      PaywallReason.undos => (Icons.undo_rounded, l.paywallUndosTitle),
      PaywallReason.compliments => (Icons.auto_awesome_rounded, l.paywallComplimentsTitle),
    };
    // On the highest plan there's nothing to sell: say when it renews.
    return topPlan ? (icon, title, l.paywallTopPlan(at)) : (icon, title, body);
  }
}

class _Option extends StatelessWidget {
  const _Option({required this.plan, required this.reason, required this.price, required this.selected, required this.enabled, required this.onTap});
  final PlanInfo plan;
  final PaywallReason reason;
  final String price;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    // The benefit that answers the limit just reached comes first.
    final lead = switch (reason) {
      PaywallReason.likes => l.planLikesPerDay(plan.dailyLikes),
      PaywallReason.messages => l.planStartersPerDay(plan.dailyMessages),
      PaywallReason.undos => l.planUndos(plan.dailyUndos),
      PaywallReason.compliments => l.planComplimentsMonth(plan.monthlyCompliments),
    };
    final rest = [for (final f in memberPlanFeatures(l, plan)) if (f != lead) f];
    final tagline = plan.taglines[langOf(context)] ?? plan.taglines['en'];
    return Semantics(
      selected: selected,
      button: true,
      label: '${l.planLabel(plan.code)}, $price',
      child: PressScale(
        child: Material(
          color: OlfaColors.white,
          shape: RoundedRectangleBorder(
            borderRadius: OlfaRadius.all(20),
            side: BorderSide(color: selected ? OlfaColors.primary : OlfaColors.gray, width: selected ? 2 : 1.2),
          ),
          child: InkWell(
            borderRadius: OlfaRadius.all(20),
            onTap: enabled ? onTap : null,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Text(l.planLabel(plan.code), style: t.h3),
                  if (plan.highlight) ...[const SizedBox(width: 8), OlfaTag(l.mostPopular, style: OlfaTagStyle.primary)],
                  const Spacer(),
                  Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, color: selected ? OlfaColors.primary : OlfaColors.textDisabled),
                ]),
                const SizedBox(height: 2),
                Text(price, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w700)),
                if (tagline != null) Text(tagline, style: t.caption),
                const SizedBox(height: 8),
                _Feature(text: lead, strong: true),
                for (final f in rest.take(3)) _Feature(text: f),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature({required this.text, this.strong = false});
  final String text;
  final bool strong;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(children: [
          const Icon(Icons.check_rounded, size: 18, color: OlfaColors.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: context.type.bodyMedium.copyWith(fontWeight: strong ? FontWeight.w700 : null))),
        ]),
      );
}

class _Done extends StatelessWidget {
  const _Done({required this.icon, required this.title, required this.body, required this.button, required this.onTap});
  final IconData icon;
  final String title;
  final String body;
  final String button;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Semantics(
      liveRegion: true,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 8),
        Icon(icon, size: 56, color: OlfaColors.primary),
        const SizedBox(height: 12),
        Text(title, style: t.h2, textAlign: TextAlign.center),
        const SizedBox(height: 6),
        Text(body, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted), textAlign: TextAlign.center),
        const SizedBox(height: 20),
        PrimaryButton(label: button, onPressed: onTap),
      ]),
    );
  }
}
