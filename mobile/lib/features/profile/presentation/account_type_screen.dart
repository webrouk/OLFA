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
import '../../../shared/models/models.dart';
import '../../account/account_type.dart';
import '../application/profile_controllers.dart';
import '../data/profile_repository_impl.dart';
import 'account_management_screen.dart' show ManagerFields, ManagerFormValue;
import 'setup_screens.dart' show setupTotal;

/// Sign-up step 2: what the account is for. It decides the rest of sign-up
/// ("about you" fields, partner preferences only for members), the app's
/// navigation and what the account may do. It is locked once the profile is
/// created — a professional and a member are separate accounts.
class AccountTypeScreen extends ConsumerStatefulWidget {
  const AccountTypeScreen({super.key});
  @override
  ConsumerState<AccountTypeScreen> createState() => _AccountTypeScreenState();
}

class _AccountTypeScreenState extends ConsumerState<AccountTypeScreen> {
  bool _busy = false;

  /// Members go on to "who is this account for?" (a separate page); professionals
  /// straight to their details.
  Future<void> _continue(AccountType t) async {
    setState(() => _busy = true);
    try {
      await ref.read(accountTypeProvider.notifier).choose(t);
      ref.read(profileDraftProvider.notifier).update((d) => d.copyWith(accountType: t));
      if (mounted) context.push(t.isProfessional ? Routes.professionalInfo : Routes.accountFor);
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
    final d = ref.watch(profileDraftProvider);
    final selected = d.accountType;
    Widget option(AccountType type, IconData icon, String title, String body, List<String> points) {
      final on = selected == type;
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Semantics(
          button: true,
          selected: on,
          child: Material(
            color: on ? OlfaColors.primaryTint() : OlfaColors.white,
            shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(20), side: BorderSide(color: on ? OlfaColors.primary : OlfaColors.gray, width: 1.5)),
            child: InkWell(
              borderRadius: OlfaRadius.all(20),
              onTap: () => ref.read(profileDraftProvider.notifier).update((x) => x.copyWith(accountType: type)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: on ? OlfaColors.primary : OlfaColors.gray, borderRadius: OlfaRadius.all(16)),
                    child: Icon(icon, color: on ? OlfaColors.white : OlfaColors.black),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, style: t.h3),
                      const SizedBox(height: 4),
                      Text(body, style: t.bodySmall.copyWith(color: OlfaColors.textMuted)),
                      const SizedBox(height: 8),
                      for (final p in points)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Icon(Icons.check_rounded, size: 16, color: OlfaColors.primary),
                            const SizedBox(width: 6),
                            Expanded(child: Text(p, style: t.caption.copyWith(color: OlfaColors.black))),
                          ]),
                        ),
                    ]),
                  ),
                  Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: on ? OlfaColors.primary : OlfaColors.textDisabled),
                ]),
              ),
            ),
          ),
        ),
      );
    }

    return FormPage(
      header: SetupProgress(step: 2, total: setupTotal(d)),
      action: PrimaryButton(
        label: l.continueLabel,
        loading: _busy,
        onPressed: selected == null || _busy ? null : () => _continue(selected),
      ),
      children: [
        PageHeading(l.accountTypeTitle, body: l.accountTypeBody),
        option(AccountType.member, Icons.favorite_border_rounded, l.typeMember, l.typeMemberBody, [l.typeMemberP1, l.typeMemberP2]),
        option(AccountType.psychologist, Icons.psychology_outlined, l.typePsychologist, l.typePsychologistBody, [l.typeProP1, l.typeProP2]),
        option(AccountType.familyCounselor, Icons.family_restroom_rounded, l.typeFamilyCounselor, l.typeFamilyCounselorBody, [l.typeProP1, l.typeProP2]),
        const SizedBox(height: 4),
        InfoBanner(text: l.accountTypeLocked, icon: Icons.lock_outline_rounded),
      ],
    );
  }
}

/// Sign-up step 2b (members only): is the account for me, or does a family
/// member (father, mother, brother…) run it for its owner? The manager's details
/// appear only after choosing "for a family member".
class AccountForScreen extends ConsumerStatefulWidget {
  const AccountForScreen({super.key});
  @override
  ConsumerState<AccountForScreen> createState() => _AccountForScreenState();
}

class _AccountForScreenState extends ConsumerState<AccountForScreen> {
  bool? _forSomeone;
  bool _busy = false;
  ManagerFormValue _manager = const ManagerFormValue();
  final _managerName = TextEditingController();

  @override
  void dispose() {
    _managerName.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    final l = AppLocalizations.of(context);
    if (_forSomeone == true) {
      if (!_manager.consent) return showToast(context, l.managerConsentRequired);
      setState(() => _busy = true);
      try {
        // saved right away: the rest of sign-up describes the OWNER, not the manager
        await ref.read(profileRepositoryProvider).setManager(_manager.toInfo());
      } on Failure catch (e) {
        if (mounted) showToast(context, failureMessage(context, e));
        if (mounted) setState(() => _busy = false);
        return;
      }
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) context.push(Routes.profileInfo);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final d = ref.watch(profileDraftProvider);
    final ready = _forSomeone == false || (_forSomeone == true && _manager.valid);
    return FormPage(
      header: SetupProgress(step: 2, total: setupTotal(d)),
      action: PrimaryButton(label: l.continueLabel, loading: _busy, onPressed: ready && !_busy ? _continue : null),
      children: [
        PageHeading(l.accountForTitle, body: l.accountForBody),
        _ForWhom(icon: Icons.person_outline_rounded, title: l.accountForMe, body: l.accountForMeSub, selected: _forSomeone == false, onTap: () => setState(() => _forSomeone = false)),
        const SizedBox(height: 10),
        _ForWhom(icon: Icons.family_restroom_rounded, title: l.accountForSomeone, body: l.accountForSomeoneSub, selected: _forSomeone == true, onTap: () => setState(() => _forSomeone = true)),
        AnimatedSize(
          duration: motion(context, const Duration(milliseconds: 220)),
          alignment: Alignment.topCenter,
          child: _forSomeone == true
              ? Padding(padding: const EdgeInsets.only(top: 20), child: ManagerFields(value: _manager, controller: _managerName, onChanged: (v) => setState(() => _manager = v)))
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

class _ForWhom extends StatelessWidget {
  const _ForWhom({required this.icon, required this.title, required this.body, required this.selected, required this.onTap});
  final IconData icon;
  final String title;
  final String body;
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
        shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(16), side: BorderSide(color: selected ? OlfaColors.primary : OlfaColors.gray, width: 1.5)),
        child: InkWell(
          borderRadius: OlfaRadius.all(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, color: selected ? OlfaColors.primary : OlfaColors.black),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(body, style: t.caption),
                ]),
              ),
              Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: selected ? OlfaColors.primary : OlfaColors.textDisabled),
            ]),
          ),
        ),
      ),
    );
  }
}
