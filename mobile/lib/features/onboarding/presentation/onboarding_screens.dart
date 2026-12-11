import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/localization/locale_provider.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../core/network/api_client.dart';
import '../../../core/security/secure_store.dart';
import '../../../shared/components/labels.dart';
import '../../../shared/components/language_flag.dart';

/// 1 — Splash
/// Where a returning user lands, from the server's view of the account.
Future<String> resolveStartRoute(WidgetRef ref) async {
  if (!useApi) return Routes.language;
  final store = ref.read(secureStoreProvider);
  final token = await store.readAccessToken();
  // first launch: choose the language, then sign up (no intro slides)
  if (token == null) return await store.hasSignedInBefore() ? Routes.signIn : Routes.language;
  try {
    final me = (await ref.read(apiClientProvider).dio.get<Map<String, dynamic>>('/me')).data!;
    // keep server-side push language in sync with the app
    LocaleController.onChanged = (code) => ref.read(apiClientProvider).dio.put<void>('/me/locale', data: {'locale': code});
    if (me['frozenAt'] != null) return Routes.frozen;
    if (me['profile'] == null) return Routes.gender;
    return Routes.discover; // pending accounts browse discovery read-only until approved
  } catch (_) {
    // Offline or a server hiccup is not a sign-out: a member with a saved session
    // goes straight in (screens retry on their own); only a session the server
    // refused (tokens cleared by the client) asks to sign in again.
    if (await store.readAccessToken() != null) return Routes.discover;
    return Routes.signIn;
  }
}

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});
  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => setState(() => _visible = true));
    // Restore the session (secure storage + GET /me) and route by account state.
    // long enough for the signature to finish (shorter when motion is reduced)
    final minShow = WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations ? 1200 : 2400;
    Future.wait([resolveStartRoute(ref), Future<void>.delayed(Duration(milliseconds: minShow))]).then((r) {
      if (mounted) context.go(r.first as String);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // white status-bar icons on the black splash
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: OlfaColors.black,
        body: GestureDetector(
          onTap: () => context.go(Routes.language),
          child: SafeArea(
            child: SizedBox.expand(
              child: AnimatedOpacity(
                opacity: _visible ? 1 : 0,
                duration: motion(context, const Duration(milliseconds: 600)),
                child: Column(
                  children: [
                    const Spacer(),
                    // the name is the logo, written as a signature
                    const SignatureWordmark(),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(30, 0, 30, 40),
                      child: Text(l.tagline, textAlign: TextAlign.center, style: context.type.bodySmall.copyWith(color: OlfaColors.white.withValues(alpha: 0.72))),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 2 — Language selection (switches RTL/LTR live) — the first page of a new install
class LanguageScreen extends ConsumerWidget {
  const LanguageScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final current = ref.watch(localeProvider).languageCode;
    final device = resolveDeviceLocale().languageCode;

    Widget option(String code, String name, String sub) {
      final on = current == code;
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Semantics(
          selected: on,
          button: true,
          child: Material(
            color: on ? OlfaColors.primaryTint() : OlfaColors.white,
            shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(18), side: BorderSide(color: on ? OlfaColors.primary : OlfaColors.gray, width: 1.5)),
            child: InkWell(
              borderRadius: OlfaRadius.all(18),
              onTap: () => ref.read(localeProvider.notifier).set(Locale(code)),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    // the flag is decoration: the language name says it
                    LanguageFlag(code, width: 42),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name, style: TextStyle(fontFamily: code == 'ar' ? 'Rubik' : 'Montserrat', fontSize: 18, fontWeight: FontWeight.w700)),
                          Text(sub, style: context.type.caption),
                        ],
                      ),
                    ),
                    AnimatedContainer(
                      duration: motion(context, const Duration(milliseconds: 180)),
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: on ? OlfaColors.primary : OlfaColors.white,
                        border: Border.all(color: on ? OlfaColors.primary : OlfaColors.gray, width: 2),
                      ),
                      child: on ? const Icon(Icons.check_rounded, size: 16, color: OlfaColors.white) : null,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return FormPage(
      action: PrimaryButton(label: l.createAccount, onPressed: () => context.push(Routes.phone)),
      secondary: TextButton(onPressed: () => context.push(Routes.signIn), child: Text(l.haveAccountSignIn)),
      children: [
        const Padding(padding: EdgeInsets.only(bottom: 22), child: OlfaLogo(size: 56)),
        PageHeading(l.languageTitle, body: l.languageBody),
        // Opens in the phone's language (English if it isn't one of these): that
        // language is pre-selected, listed first and marked "phone language".
        for (final code in [device, ...const ['en', 'ar', 'fr', 'es'].where((c) => c != device)])
          option(code, kNativeLanguageNames[code]!, code == device ? '${languageNameIn(current, code)} · ${l.phoneLanguage}' : languageNameIn(current, code)),
      ],
    );
  }
}
