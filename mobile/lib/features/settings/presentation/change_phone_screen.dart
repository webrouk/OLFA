import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/failure.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/security/sms_code_gateway.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/reference/phone_plan.dart';
import '../../../shared/reference/reference_data.dart';
import '../../authentication/data/auth_repository_impl.dart';
import '../../authentication/domain/auth_repository.dart';
import '../../authentication/presentation/auth_screens.dart' show phoneProblemText;

/// The member's own number (masked on screen); refreshed after a change.
final myPhoneProvider = FutureProvider.autoDispose<({String e164, String iso})?>((ref) => ref.watch(authRepositoryProvider).myPhone());

/// "+971 50 *** **67"
String maskPhone(String e164, String iso) {
  final plan = phonePlanOf(iso);
  final dial = plan == null ? '' : '+${plan.dial}';
  final n = plan != null && e164.startsWith(dial) ? e164.substring(dial.length) : e164.replaceAll('+', '');
  if (n.length < 5) return e164;
  return '$dial ${n.substring(0, 2)} *** **${n.substring(n.length - 2)}'.trim();
}

/// Settings › Mobile number: a code goes to the NEW number and only once it is
/// confirmed does the account switch to it. Until then the old number keeps
/// working. Other devices sign in again after the change.
class ChangePhoneScreen extends ConsumerStatefulWidget {
  const ChangePhoneScreen({super.key});
  @override
  ConsumerState<ChangePhoneScreen> createState() => _ChangePhoneScreenState();
}

class _ChangePhoneScreenState extends ConsumerState<ChangePhoneScreen> {
  final _number = TextEditingController();
  final _codeCtrl = TextEditingController();
  Country? _country;
  bool _touched = false;
  bool _busy = false;
  Failure? _failure;
  OtpChallenge? _challenge;
  DateTime? _resendAt;
  String _code = '';
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    _number.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  Country _countryOr(String iso) => _country ?? kCountries.firstWhere((c) => c.iso == iso, orElse: () => kCountries.firstWhere((c) => c.iso == 'AE'));

  Future<void> _send(Country c) async {
    setState(() => _touched = true);
    if (_busy || !checkPhone(c.iso, c.dial, _number.text).ok) return;
    if (_resendAt != null && DateTime.now().isBefore(_resendAt!)) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final ch = await ref.read(authRepositoryProvider).requestPhoneChange(country: c, nationalNumber: _number.text);
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
      setState(() {
        _challenge = ch;
        _resendAt = DateTime.now().add(ch.resendAfter);
        _code = '';
        _codeCtrl.clear();
      });
      // the code from the SMS fills itself in where the phone allows it
      unawaited(ref.read(smsCodeGatewayProvider).listen().then((code) {
        if (code != null && mounted && _code.length < 6) {
          _codeCtrl.text = code;
          setState(() => _code = code);
          _confirm();
        }
      }));
    } on Failure catch (f) {
      setState(() => _failure = f);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    final ch = _challenge;
    if (_busy || ch == null || _code.length != 6) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await ref.read(authRepositoryProvider).confirmPhoneChange(ch, _code);
      ref.invalidate(myPhoneProvider);
      if (!mounted) return;
      showToast(context, AppLocalizations.of(context).phoneChanged);
      context.pop();
    } on Failure catch (f) {
      setState(() => _failure = f);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final current = ref.watch(myPhoneProvider).valueOrNull;
    final c = _countryOr(current?.iso ?? 'AE');
    final check = checkPhone(c.iso, c.dial, _number.text);
    final sameAsNow = current != null && check.ok && check.e164 == current.e164;
    final ch = _challenge;
    final remaining = _resendAt == null ? Duration.zero : _resendAt!.difference(DateTime.now());

    if (ch != null) {
      // step 2 — the code sent to the new number
      return FormPage(
        title: l.changePhoneTitle,
        action: Column(mainAxisSize: MainAxisSize.min, children: [
          PrimaryButton(label: l.confirmNewNumber, loading: _busy, onPressed: _code.length == 6 ? _confirm : null),
          TextButton(
            onPressed: remaining > Duration.zero || _busy ? null : () => _send(c),
            child: Text(remaining > Duration.zero ? l.resendIn('00:${remaining.inSeconds.clamp(0, 59).toString().padLeft(2, '0')}') : l.resendCode),
          ),
        ]),
        children: [
          PageHeading(l.otpTitle, body: l.otpBody(check.e164 == null ? _number.text : maskPhone(check.e164!, c.iso))),
          OtpInput(
            controller: _codeCtrl,
            hasError: _failure is InvalidOtpFailure,
            onChanged: (v) {
              setState(() => _code = v);
              if (v.length == 6) _confirm();
            },
          ),
          const SizedBox(height: 12),
          if (_failure != null) Text(failureMessage(context, _failure!), style: t.bodySmall.copyWith(color: OlfaColors.primary)),
          TextButton(onPressed: _busy ? null : () => setState(() => _challenge = null), child: Text(l.changeNumber)),
        ],
      );
    }

    // step 1 — the new number
    final err = _touched && !check.ok
        ? phoneProblemText(context, c, check)
        : sameAsNow
            ? l.phoneSameAsNow
            : (_failure == null ? null : failureMessage(context, _failure!));
    return FormPage(
      title: l.changePhoneTitle,
      action: PrimaryButton(label: l.sendCodeToNew, loading: _busy, onPressed: check.ok && !sameAsNow ? () => _send(c) : null),
      children: [
        PageHeading(l.changePhoneTitle, body: l.changePhoneBody),
        if (current != null)
          Container(
            margin: const EdgeInsets.only(bottom: 18),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: OlfaColors.gray.withValues(alpha: 0.5), borderRadius: OlfaRadius.all(14)),
            child: Row(children: [
              const Icon(Icons.phone_iphone_rounded, color: OlfaColors.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(l.currentNumber, style: t.bodyMedium)),
              Text(maskPhone(current.e164, current.iso), textDirection: TextDirection.ltr, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
            ]),
          ),
        PhoneInput(
          label: l.newNumberLabel,
          pickerTitle: l.chooseCountry,
          country: c,
          onCountry: (x) => setState(() {
            _country = x;
            _failure = null;
          }),
          controller: _number,
          onChanged: (_) => setState(() => _failure = null),
          error: err,
        ),
        const SizedBox(height: 14),
        InfoBanner(text: l.changePhoneNote, icon: Icons.shield_outlined),
      ],
    );
  }
}
