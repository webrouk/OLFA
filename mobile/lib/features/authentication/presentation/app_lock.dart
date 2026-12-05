import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/app_router.dart';
import '../../../core/routing/routes.dart';
import '../../../core/security/biometric_gateway.dart';
import '../../../core/security/secure_store.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../data/auth_repository_impl.dart';
import 'auth_screens.dart' show biometricName;

/// App lock: a member who is signed in opens the app with Face ID or a
/// fingerprint only — no SMS code (the session itself stays until they sign
/// out, so no OTP is spent on reopening). Locks on a cold start and after more
/// than [_relockAfter] in the background. On by default where the phone has
/// biometrics; it can be turned off in Settings › Sign-in. Phones without
/// enrolled biometrics are never locked out.
class AppLockState {
  const AppLockState({this.enabled = true, this.locked = false, this.kind = BiometricKind.none, this.ready = false});
  final bool enabled;
  final bool locked;
  final BiometricKind kind;
  final bool ready;
  AppLockState copyWith({bool? enabled, bool? locked, BiometricKind? kind, bool? ready}) =>
      AppLockState(enabled: enabled ?? this.enabled, locked: locked ?? this.locked, kind: kind ?? this.kind, ready: ready ?? this.ready);
}

class AppLockController extends Notifier<AppLockState> with WidgetsBindingObserver {
  static const _key = 'olfa.appLock';
  static const _store = FlutterSecureStorage();
  static const _relockAfter = Duration(minutes: 1);
  DateTime? _backgroundAt;

  @override
  AppLockState build() {
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() => WidgetsBinding.instance.removeObserver(this));
    _init();
    return const AppLockState();
  }

  Future<void> _init() async {
    final enabled = (await _safeRead()) != '0';
    final kind = await ref.read(biometricGatewayProvider).available();
    final signedIn = await ref.read(secureStoreProvider).readAccessToken() != null;
    state = AppLockState(enabled: enabled, kind: kind, ready: true, locked: enabled && kind != BiometricKind.none && signedIn);
  }

  Future<String?> _safeRead() async {
    try {
      return await _store.read(key: _key);
    } catch (_) {
      return null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) {
      _backgroundAt ??= DateTime.now();
    } else if (s == AppLifecycleState.resumed) {
      final away = _backgroundAt == null ? Duration.zero : DateTime.now().difference(_backgroundAt!);
      _backgroundAt = null;
      if (away > _relockAfter) _relock();
    }
  }

  Future<void> _relock() async {
    if (!state.enabled || state.locked) return;
    final kind = await ref.read(biometricGatewayProvider).available();
    final signedIn = await ref.read(secureStoreProvider).readAccessToken() != null;
    state = state.copyWith(kind: kind, locked: kind != BiometricKind.none && signedIn);
  }

  /// The OS prompt; unlocks only on success.
  Future<bool> unlock(String reason) async {
    final ok = await ref.read(biometricGatewayProvider).authenticate(reason);
    if (ok) state = state.copyWith(locked: false);
    return ok;
  }

  Future<void> setEnabled(bool on) async {
    state = state.copyWith(enabled: on, locked: false);
    try {
      await _store.write(key: _key, value: on ? '1' : '0');
    } catch (_) {}
  }

  /// "Sign out" from the lock screen (someone else holding the phone, or the
  /// owner can't use biometrics): the normal sign-out, then the SMS sign-in.
  Future<void> signOut() async {
    try {
      await ref.read(authRepositoryProvider).logout();
    } catch (_) {}
    state = state.copyWith(locked: false);
    ref.read(routerProvider).go(Routes.signIn);
  }
}

final appLockProvider = NotifierProvider<AppLockController, AppLockState>(AppLockController.new);

/// Covers the whole app while locked (nothing of the member's data is visible
/// behind it, including in the app switcher).
class AppLockGate extends ConsumerWidget {
  const AppLockGate({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appLockProvider);
    return Stack(children: [
      child,
      if (s.locked) const Positioned.fill(child: _LockScreen()),
    ]);
  }
}

class _LockScreen extends ConsumerStatefulWidget {
  const _LockScreen();
  @override
  ConsumerState<_LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<_LockScreen> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // ask straight away: opening the app is one glance or one touch
    WidgetsBinding.instance.addPostFrameCallback((_) => _try());
  }

  Future<void> _try() async {
    if (_busy || !mounted) return;
    setState(() => _busy = true);
    final ok = await ref.read(appLockProvider.notifier).unlock(AppLocalizations.of(context).lockReason);
    if (ok) HapticFeedback.lightImpact();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final kind = ref.watch(appLockProvider.select((s) => s.kind));
    final face = kind == BiometricKind.face;
    return Material(
      color: OlfaColors.white,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 20),
          child: Column(children: [
            const Spacer(flex: 3),
            const OlfaLogo(size: 64),
            const SizedBox(height: 22),
            Text(l.lockTitle, style: t.h2, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(l.lockBody, style: t.bodyMedium.copyWith(color: OlfaColors.black.withValues(alpha: 0.6)), textAlign: TextAlign.center),
            const Spacer(flex: 2),
            Semantics(
              button: true,
              label: l.lockUnlockWith(biometricName(l, kind)),
              excludeSemantics: true,
              child: InkResponse(
                onTap: _busy ? null : _try,
                radius: 52,
                child: Container(
                  width: 88,
                  height: 88,
                  decoration: BoxDecoration(color: OlfaColors.primary.withValues(alpha: 0.08), shape: BoxShape.circle),
                  child: Icon(face ? Icons.face_retouching_natural_rounded : Icons.fingerprint_rounded, size: 46, color: OlfaColors.primary),
                ),
              ),
            ),
            const SizedBox(height: 14),
            PrimaryButton(label: l.lockUnlockWith(biometricName(l, kind)), loading: _busy, onPressed: _busy ? null : _try),
            const SizedBox(height: 6),
            TextButton(onPressed: _busy ? null : () => ref.read(appLockProvider.notifier).signOut(), child: Text(l.lockSignOut)),
          ]),
        ),
      ),
    );
  }
}

/// Settings › Sign-in: turn the app lock on or off (asks once to confirm).
class AppLockTile extends ConsumerWidget {
  const AppLockTile({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final s = ref.watch(appLockProvider);
    if (!s.ready || s.kind == BiometricKind.none) return const SizedBox.shrink();
    final name = biometricName(l, s.kind);
    Future<void> set(bool v) async {
      // proving it's the owner before changing the lock either way
      if (!await ref.read(biometricGatewayProvider).authenticate(l.lockReason)) return;
      await ref.read(appLockProvider.notifier).setEnabled(v);
    }

    return MergeSemantics(
      child: OlfaListTile(
        icon: Icons.lock_outline_rounded,
        title: l.lockSetting(name),
        subtitle: l.lockSettingSub,
        showChevron: false,
        onTap: () => set(!s.enabled),
        trailing: Switch(value: s.enabled, onChanged: set),
      ),
    );
  }
}
