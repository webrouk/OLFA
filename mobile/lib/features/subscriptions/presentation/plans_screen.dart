import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/errors/failure.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/network/api_client.dart' show useApi;
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/labels.dart';
import '../../../shared/components/subscription_card.dart';
import '../../../shared/models/models.dart';
import '../application/entitlements_controller.dart';

/// 22 — Premium (v0.61: the only paid plan). What it gives comes from the server
/// (admin-editable); the lengths (1 month · 3 months · 1 year) and their prices
/// come from the store for this storefront — never hard-coded. A change of length
/// takes effect at the next renewal; cancelling happens in the store.
class PlansScreen extends ConsumerStatefulWidget {
  const PlansScreen({super.key});
  @override
  ConsumerState<PlansScreen> createState() => _PlansScreenState();
}

class _PlansScreenState extends ConsumerState<PlansScreen> {
  int? _days; // the chosen length of Premium
  bool _busy = false;
  bool _restoring = false;

  Future<void> _buy(PlanCode code, PlanCode current, int days) async {
    final l = AppLocalizations.of(context);
    if (!useApi) {
      final ok = await showConfirmation(
        context,
        title: l.confirmPurchaseTitle(l.planLabel(code)),
        body: l.confirmPurchaseBody,
        confirmLabel: l.subscribe,
        icon: Icons.workspace_premium_outlined,
      );
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final pending = await ref.read(entitlementsProvider.notifier).purchase(code, durationDays: days);
      if (!mounted) return;
      final change = current == PlanCode.premium;
      showToast(context, pending ? l.purchasePending : (change ? l.lenChangeScheduled : l.subscribedToast(l.planLabel(code))));
    } on ServerFailure catch (e) {
      if (mounted && e.code != 'purchase_cancelled') showToast(context, _storeError(l, e));
    } catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _storeError(AppLocalizations l, ServerFailure e) => switch (e.code) {
        'store_unavailable' => l.storeUnavailable,
        'product_unavailable' => l.productUnavailable,
        'purchase_failed' => l.purchaseFailed,
        _ => failureMessage(context, e),
      };

  Future<void> _restore() async {
    final l = AppLocalizations.of(context);
    setState(() => _restoring = true);
    try {
      final n = await ref.read(entitlementsProvider.notifier).restore();
      if (mounted) showToast(context, n > 0 ? l.restoredToast : l.nothingToRestore);
    } on ServerFailure catch (e) {
      if (mounted) showToast(context, _storeError(l, e));
    } catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<void> _manage(StoreSubscription? s) async {
    final l = AppLocalizations.of(context);
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    final url = s?.manageUrl ?? (ios ? 'https://apps.apple.com/account/subscriptions' : 'https://play.google.com/store/account/subscriptions');
    if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && mounted) showToast(context, l.storeManageNote);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final ent = ref.watch(entitlementsProvider).valueOrNull;
    final store = ref.watch(storeSubscriptionProvider).valueOrNull;
    final current = ent?.plan ?? PlanCode.free;
    final date = DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag());
    final premium = ref.watch(plansProvider).valueOrNull?.where((p) => p.code == PlanCode.premium).firstOrNull;
    final offers = premium?.offers ?? const <PremiumOffer>[];
    // a year by default for a new subscriber (the best value), the current length otherwise
    final days = _days ?? (offers.any((o) => o.durationDays >= 360) ? offers.firstWhere((o) => o.durationDays >= 360).durationDays : 30);

    final String label;
    VoidCallback? action;
    if (current == PlanCode.free) {
      label = l.subscribeTo('${l.planLabel(PlanCode.premium)} · ${PremiumLengthPicker.lengthLabel(l, days)}');
      action = () => _buy(PlanCode.premium, current, days);
    } else if (_days == null) {
      label = l.manageInStore;
      action = () => _manage(store);
    } else {
      label = l.lenSwitchTo(PremiumLengthPicker.lengthLabel(l, days));
      action = () => _buy(PlanCode.premium, current, days);
    }

    return Scaffold(
      appBar: AppBar(title: Text(l.screenPlans)),
      body: AsyncView<List<PlanInfo>>(
        value: ref.watch(plansProvider),
        onRetry: () => ref.invalidate(plansProvider),
        data: (plans) => GlassActionLayout(
          action: PrimaryButton(label: label, loading: _busy, onPressed: _busy ? null : action),
          builder: (context, bottom) => ContentWidth(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, bottom),
                  children: [
                    Text(l.plansBody, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted)),
                    const SizedBox(height: 14),
                    if (store != null) ...[
                      if (store.billingIssue)
                        InfoBanner(
                          text: store.graceUntil == null ? l.billingIssueBody : l.billingIssueGrace(date.format(store.graceUntil!)),
                          icon: Icons.credit_card_off_outlined,
                          accent: true,
                          trailing: TextButton(onPressed: () => _manage(store), child: Text(l.updatePayment)),
                        )
                      else if (store.pendingPlan != null && store.expiresAt != null)
                        InfoBanner(text: l.planChangesOn(l.planLabel(store.pendingPlan!), date.format(store.expiresAt!)), icon: Icons.event_repeat_rounded)
                      else if (!store.autoRenew && store.expiresAt != null)
                        InfoBanner(text: l.planEndsOn(date.format(store.expiresAt!)), icon: Icons.event_busy_outlined, trailing: TextButton(onPressed: () => _manage(store), child: Text(l.resubscribe)))
                      else if (store.status == StoreSubStatus.pending)
                        InfoBanner(text: l.purchasePending, icon: Icons.hourglass_top_rounded),
                      const SizedBox(height: 14),
                    ],
                    // Premium first, its lengths right under it; Free below, for comparison
                    for (final p in plans.where((p) => p.code == PlanCode.premium)) ...[
                      SubscriptionCard(plan: p, highlight: true, selected: true, current: current == p.code, onTap: () {}),
                      const SizedBox(height: 12),
                      if (p.offers.isNotEmpty) ...[
                        Text(l.lenChoose, style: t.h3),
                        const SizedBox(height: 8),
                        PremiumLengthPicker(offers: p.offers, selectedDays: days, onChanged: (d) => setState(() => _days = d), enabled: !_busy),
                        const SizedBox(height: 16),
                      ],
                    ],
                    for (final p in plans.where((p) => p.code == PlanCode.free)) ...[
                      SubscriptionCard(plan: p, selected: false, current: current == p.code, onTap: () {}),
                      const SizedBox(height: 12),
                    ],
                    Text(l.planChangeRules, style: t.caption),
                    const SizedBox(height: 6),
                    Text(l.autoRenewNote, style: t.caption),
                    const SizedBox(height: 8),
                    Wrap(spacing: 4, children: [
                      TextButton(onPressed: _restoring ? null : _restore, child: Text(_restoring ? l.restoring : l.restorePurchases)),
                      if (current != PlanCode.free) TextButton(onPressed: () => _manage(store), child: Text(l.manageInStore)),
                      TextButton(onPressed: () => context.push(Routes.terms), child: Text(l.terms)),
                      TextButton(onPressed: () => context.push(Routes.privacyPolicy), child: Text(l.privacyPolicy)),
                    ]),
                  ],
                ),
              ),
            ),
      ),
    );
  }
}
