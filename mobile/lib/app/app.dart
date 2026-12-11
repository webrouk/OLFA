import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/localization/generated/app_localizations.dart';
import '../core/localization/locale_provider.dart';
import '../core/routing/app_router.dart';
import '../core/security/screen_protection.dart';
import '../core/theme/olfa_theme.dart';
import '../features/authentication/presentation/app_lock.dart';
import '../features/messaging/application/incoming_sounds.dart';
import '../features/settings/presentation/app_version.dart';
import '../features/messaging/data/outbox.dart';
import '../features/subscriptions/application/entitlements_controller.dart';
import '../features/network/network_gate.dart';
import '../core/security/secure_store.dart';
import '../features/authentication/application/auth_controller.dart';
import 'app_live.dart';
import 'push_service.dart';

class OlfaApp extends ConsumerWidget {
  const OlfaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(localeProvider);
    final router = ref.watch(routerProvider);
    ref.watch(incomingSoundsProvider); // message tone while the app is open
    ref.watch(storeListenerProvider); // store renewals / Ask to Buy / interrupted purchases → server
    ref.watch(outboxProvider); // offline messages: resume sending at start-up, on reconnect and on resume
    ref.watch(appLiveProvider); // live updates of likes, matches, notifications, plan and map; refresh on return
    // push alerts (also when the app is closed): registered for a signed-in phone, and right after signing in
    ref.listen(authControllerProvider.select((s) => s.result), (_, r) {
      if (r != null) ref.read(pushServiceProvider).start();
    });
    Future.microtask(() async {
      if (await ref.read(secureStoreProvider).readAccessToken() != null) await ref.read(pushServiceProvider).start();
    });
    return MaterialApp.router(
      title: 'Meetedia',
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: OlfaTheme.light(locale),
      routerConfig: router,
      // Dynamic Type is respected but capped so layouts stay intact.
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(textScaler: mq.textScaler.clamp(minScaleFactor: 0.9, maxScaleFactor: 1.3)),
          child: CaptureShield(child: NetworkGate(child: RequiredUpdateGate(child: AppLockGate(child: child!)))),
        );
      },
    );
  }
}
