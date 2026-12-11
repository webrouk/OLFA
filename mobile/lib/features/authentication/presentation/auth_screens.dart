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
import '../../profile/application/profile_controllers.dart';
import '../../../core/network/api_client.dart' show useApi;
import '../../../core/security/biometric_gateway.dart';
import '../../../core/security/sms_code_gateway.dart';
import '../application/auth_controller.dart';
import '../data/auth_repository_impl.dart';
import '../domain/auth_repository.dart';

/// 4 — Mobile number: sign up (new account) or sign in (existing account).
/// Both send a one-time SMS code; there is no password.
class PhoneScreen extends ConsumerStatefulWidget {
  const PhoneScreen({super.key, this.signIn = false});
  final bool signIn;
  @override
  ConsumerState<PhoneScreen> createState() => _PhoneScreenState();
}

class _PhoneScreenState extends ConsumerState<PhoneScreen> {
  late final _phone = TextEditingController(text: ref.read(authControllerProvider).nationalNumber);
  bool _terms = false;
  bool _privacy = false;
  bool _touched = false;

  /// Two separate agreements to create an account (terms of use, privacy policy).
  /// Signing in needs neither: they were accepted when the account was made.
  bool get _accepted => widget.signIn || (_terms && _privacy);

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _touched = true);
    final ctrl = ref.read(authControllerProvider.notifier);
    if (!ctrl.phoneValid || !_accepted) return;
    ctrl.setIntent(signIn: widget.signIn);
    final ok = await ctrl.requestOtp();
    if (ok && mounted) context.push(Routes.otp);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final s = ref.watch(authControllerProvider);
    final ctrl = ref.read(authControllerProvider.notifier);
    final phoneError = _touched && !ctrl.phoneValid ? phoneProblemText(context, s.country, ctrl.phoneCheck) : (s.failure == null ? null : failureMessage(context, s.failure!));
    final signIn = widget.signIn;
    return FormPage(
      ready: ctrl.phoneValid && _accepted,
      action: PrimaryButton(
        label: signIn ? l.signInSendCode : l.sendCode,
        loading: s.busy,
        onPressed: ctrl.phoneValid && _accepted ? _submit : null,
      ),
      // switch between the two without losing the typed number
      secondary: TextButton(
        onPressed: s.busy ? null : () => context.pushReplacement(signIn ? Routes.phone : Routes.signIn),
        child: Text(signIn ? l.noAccountCreate : l.haveAccountSignIn),
      ),
      children: [
        PageHeading(signIn ? l.signInTitle : l.signUpTitle, body: signIn ? l.signInBody : l.signUpBody),
        if (signIn) const BiometricSignInButton(),
        PhoneInput(
          label: l.mobileNumberLabel,
          pickerTitle: l.chooseCountry,
          country: s.country,
          onCountry: ctrl.setCountry,
          controller: _phone,
          onChanged: ctrl.setNumber,
          error: phoneError,
        ),
        if (signIn) ...[
          const SizedBox(height: 14),
          _Points(points: [(Icons.sms_outlined, l.signInPointCode), (Icons.key_off_outlined, l.signInPointNoPassword)]),
          const SizedBox(height: 14),
          Text(l.signInAgree, style: t.caption),
          // Apple 1.2 / Play: the terms and privacy policy are readable before accepting.
          Wrap(spacing: 4, children: [
            TextButton(onPressed: () => context.push(Routes.terms), child: Text(l.terms)),
            TextButton(onPressed: () => context.push(Routes.privacyPolicy), child: Text(l.privacyPolicy)),
          ]),
        ] else ...[
          // v0.62: two agreements, each with its own check and a link to read it first
          const SizedBox(height: 22),
          _Agree(value: _terms, onChanged: (v) => setState(() => _terms = v), label: l.agreeTermsOfUse, onRead: () => context.push(Routes.terms)),
          _Agree(value: _privacy, onChanged: (v) => setState(() => _privacy = v), label: l.agreePrivacyPolicy, onRead: () => context.push(Routes.privacyPolicy)),
        ],
      ],
    );
  }
}

/// One agreement: a check, its sentence, and "Read" opening the document.
class _Agree extends StatelessWidget {
  const _Agree({required this.value, required this.onChanged, required this.label, required this.onRead});
  final bool value;
  final ValueChanged<bool> onChanged;
  final String label;
  final VoidCallback onRead;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(child: OlfaCheck(value: value, onChanged: onChanged, label: label)),
      TextButton(onPressed: onRead, child: Text(l.readDoc)),
    ]);
  }
}

class _Points extends StatelessWidget {
  const _Points({required this.points});
  final List<(IconData, String)> points;

  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Column(
      children: [
        for (final (icon, text) in points)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ExcludeSemantics(child: Icon(icon, size: 20, color: OlfaColors.primary)),
              const SizedBox(width: 10),
              Expanded(child: Text(text, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted))),
            ]),
          ),
      ],
    );
  }
}

/// Why a number doesn't fit the chosen country, in words: how many digits a
/// mobile number has there, or what one looks like.
String phoneProblemText(BuildContext context, Country c, PhoneCheck check) {
  final l = AppLocalizations.of(context);
  final plan = phonePlanOf(c.iso);
  if (plan == null) return l.errorPhone;
  final name = c.label(Localizations.localeOf(context).languageCode);
  return switch (check.problem) {
    PhoneProblem.length => l.errorPhoneLength(name, lengthsLabel(plan), groupNational(plan.example)),
    PhoneProblem.prefix => l.errorPhoneMobile(name, groupNational(plan.example)),
    _ => l.errorPhone,
  };
}

/// Where a signed-in member with a complete profile lands.
void goAfterSignIn(BuildContext context, AuthResult r) {
  context.go(r.accountStatus == 'ACTIVE' ? Routes.discover : Routes.verification);
}

String biometricName(AppLocalizations l, BiometricKind k) => switch (k) {
      BiometricKind.face => l.faceId,
      BiometricKind.fingerprint => l.fingerprint,
      _ => l.biometrics,
    };

/// After an SMS sign-in on a device with Face ID / fingerprint: offer quick sign-in once.
Future<void> offerBiometricSignIn(BuildContext context, WidgetRef ref) async {
  final st = await ref.read(biometricStatusProvider.future);
  if (st.kind == BiometricKind.none || st.enabled || !context.mounted) return;
  final l = AppLocalizations.of(context);
  final name = biometricName(l, st.kind);
  final yes = await showConfirmation(context, title: l.bioOfferTitle(name), body: l.bioOfferBody, confirmLabel: l.bioTurnOn(name), icon: st.kind == BiometricKind.face ? Icons.face_retouching_natural_rounded : Icons.fingerprint_rounded);
  if (!yes || !context.mounted) return;
  // confirm it is really them before keeping the secret
  if (!await ref.read(biometricGatewayProvider).authenticate(l.bioReason)) return;
  try {
    await ref.read(authRepositoryProvider).enableBiometric();
    ref.invalidate(biometricStatusProvider);
    if (context.mounted) showToast(context, l.bioOn(name));
  } catch (e) {
    if (context.mounted) showToast(context, failureMessage(context, e));
  }
}

/// "Sign in with Face ID" on the sign-in page, when this device has it on.
class BiometricSignInButton extends ConsumerWidget {
  const BiometricSignInButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final st = ref.watch(biometricStatusProvider).valueOrNull;
    if (st == null || !st.enabled) return const SizedBox.shrink();
    final busy = ref.watch(authControllerProvider.select((s) => s.busy));
    final name = biometricName(l, st.kind);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SecondaryButton(
          label: l.signInWith(name),
          icon: st.kind == BiometricKind.face ? Icons.face_retouching_natural_rounded : Icons.fingerprint_rounded,
          onPressed: busy
              ? null
              : () async {
                  final ok = await ref.read(authControllerProvider.notifier).signInWithBiometrics(l.bioReason);
                  if (!context.mounted) return;
                  final s = ref.read(authControllerProvider);
                  if (ok && s.result != null) {
                    goAfterSignIn(context, s.result!);
                  } else if (s.failure is UnauthorizedFailure) {
                    showToast(context, l.bioExpired);
                  }
                },
        ),
        const SizedBox(height: 14),
        Row(children: [
          const Expanded(child: Divider(color: OlfaColors.gray)),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(l.orUseCode, style: context.type.caption)),
          const Expanded(child: Divider(color: OlfaColors.gray)),
        ]),
      ]),
    );
  }
}

/// 5 — OTP verification
class OtpScreen extends ConsumerStatefulWidget {
  const OtpScreen({super.key});
  @override
  ConsumerState<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends ConsumerState<OtpScreen> {
  String _code = '';
  Timer? _tick;
  final _codeCtrl = TextEditingController();

  /// Waiting for the SMS to fill the code in · filled in automatically.
  bool _listening = true;
  bool _autoFilled = false;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _listen();
  }

  /// The code from the SMS goes straight into the boxes and is checked.
  Future<void> _listen() async {
    setState(() {
      _listening = true;
      _autoFilled = false;
    });
    final code = await ref.read(smsCodeGatewayProvider).listen();
    if (!mounted) return;
    setState(() => _listening = false);
    if (code == null || _code.length == 6) return;
    _codeCtrl.text = code;
    setState(() {
      _code = code;
      _autoFilled = true;
    });
    _verify();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    final ok = await ref.read(authControllerProvider.notifier).verify(_code);
    if (!ok || !mounted) return;
    final r = ref.read(authControllerProvider).result;
    // Returning users skip setup; new users continue to age confirmation.
    if (r != null && r.profileComplete) {
      if (ref.read(authControllerProvider).signIn == false) showToast(context, AppLocalizations.of(context).welcomeBackExisting);
      await offerBiometricSignIn(context, ref);
      if (mounted) goAfterSignIn(context, r);
    } else {
      // A sign-in with a number that has no account yet becomes a sign-up.
      if (ref.read(authControllerProvider).signIn) showToast(context, AppLocalizations.of(context).signInNewNumber);
      context.push(Routes.age);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final s = ref.watch(authControllerProvider);
    final remaining = s.resendAt == null ? Duration.zero : s.resendAt!.difference(DateTime.now());
    final canResend = remaining <= Duration.zero && !s.busy;
    final mmss = '00:${remaining.inSeconds.clamp(0, 59).toString().padLeft(2, '0')}';
    final locked = s.attemptsLeft <= 0;

    return FormPage(
      ready: _code.length == 6,
      action: PrimaryButton(label: l.verify, loading: s.busy, onPressed: _code.length == 6 && !locked ? _verify : null),
      secondary: TextButton(onPressed: () => context.pop(), child: Text(l.changeNumber)),
      children: [
        Center(
          child: Container(
            width: 64,
            height: 64,
            margin: const EdgeInsets.only(bottom: 18),
            decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(20)),
            child: const Icon(Icons.sms_outlined, color: OlfaColors.primary, size: 30),
          ),
        ),
        PageHeading(s.signIn ? l.otpSignInTitle : l.otpTitle, body: l.otpBody(s.masked), center: true),
        OtpInput(
          controller: _codeCtrl,
          enabled: !locked,
          hasError: s.failure is InvalidOtpFailure,
          onChanged: (v) {
            setState(() {
              _code = v;
              _autoFilled = false;
            });
            if (v.length == 6) _verify();
          },
        ),
        const SizedBox(height: 14),
        // where the code is coming from: filled automatically, or waiting for it
        Center(
          child: AnimatedSwitcher(
            duration: motion(context, const Duration(milliseconds: 200)),
            child: s.failure != null
                ? Text(locked ? l.otpLocked : failureMessage(context, s.failure!), key: const ValueKey('err'), style: context.type.bodySmall.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w500), textAlign: TextAlign.center)
                : _autoFilled
                    ? Row(key: const ValueKey('auto'), mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.check_circle_rounded, size: 18, color: OlfaColors.primary),
                        const SizedBox(width: 6),
                        Text(l.otpAutoFilled, style: context.type.bodySmall.copyWith(fontWeight: FontWeight.w600)),
                      ])
                    : _listening && _code.isEmpty
                        ? Row(key: const ValueKey('wait'), mainAxisSize: MainAxisSize.min, children: [
                            const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: OlfaColors.primary)),
                            const SizedBox(width: 8),
                            Text(l.otpWaiting, style: context.type.caption),
                          ])
                        : const SizedBox(height: 18, key: ValueKey('none')),
          ),
        ),
        const SizedBox(height: 22),
        Center(
          child: canResend
              ? TextButton.icon(
                  onPressed: () async {
                    final ok = await ref.read(authControllerProvider.notifier).requestOtp();
                    if (ok && mounted) {
                      _codeCtrl.clear();
                      setState(() => _code = '');
                      _listen();
                    }
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(l.resend),
                )
              : Text(l.resendIn(mmss), style: context.type.caption),
        ),
        if (!useApi) ...[const SizedBox(height: 20), InfoBanner(text: l.otpDemoHint)],
      ],
    );
  }
}

/// 6 — Age confirmation (18+)
class AgeScreen extends ConsumerStatefulWidget {
  const AgeScreen({super.key});
  @override
  ConsumerState<AgeScreen> createState() => _AgeScreenState();
}

class _AgeScreenState extends ConsumerState<AgeScreen> {
  DateTime? _dob;
  bool _c1 = false, _c2 = false;

  static int ageOn(DateTime dob, DateTime now) {
    var a = now.year - dob.year;
    if (now.month < dob.month || (now.month == dob.month && now.day < dob.day)) a--;
    return a;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final age = _dob == null ? null : ageOn(_dob!, DateTime.now());
    final under = age != null && age < 18;
    final ok = _c1 && _c2 && age != null && !under;
    return FormPage(
      action: PrimaryButton(
        label: l.continueLabel,
        onPressed: ok
            ? () {
                ref.read(profileDraftProvider.notifier).update((d) => d.copyWith(birthDate: _dob));
                context.go(Routes.gender);
              }
            : null,
      ),
      children: [
        Container(
          width: 64,
          height: 64,
          margin: const EdgeInsets.only(bottom: 20),
          decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(20)),
          child: const Icon(Icons.verified_user_outlined, color: OlfaColors.primary, size: 30),
        ),
        PageHeading(l.ageTitle, body: l.ageBody),
        InkWell(
          key: const Key('dobPicker'),
          borderRadius: OlfaRadius.all(OlfaRadius.input),
          onTap: () async {
            final now = DateTime.now();
            final picked = await showDatePicker(
              context: context,
              initialDate: _dob ?? DateTime(now.year - 25, now.month, now.day),
              firstDate: DateTime(now.year - 90),
              lastDate: now,
              initialEntryMode: DatePickerEntryMode.calendarOnly,
            );
            if (picked != null) setState(() => _dob = picked);
          },
          child: InputDecorator(
            decoration: InputDecoration(labelText: l.dateOfBirth, errorText: under ? l.under18 : null, suffixIcon: const Icon(Icons.calendar_today_outlined, size: 20)),
            child: Text(
              _dob == null ? l.selectDate : MaterialLocalizations.of(context).formatMediumDate(_dob!),
              style: context.type.bodyLarge.copyWith(color: _dob == null ? OlfaColors.textDisabled : null),
            ),
          ),
        ),
        const SizedBox(height: 22),
        OlfaCheck(value: _c1, onChanged: (v) => setState(() => _c1 = v), label: l.ageConfirm),
        OlfaCheck(value: _c2, onChanged: (v) => setState(() => _c2 = v), label: l.ageSerious),
      ],
    );
  }
}
