import 'dart:async';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../network/api_client.dart';

/// When this build was made (`--dart-define=BUILD_DATE=2026-12-04`, set by the
/// release script); empty in local builds.
const buildDate = String.fromEnvironment('BUILD_DATE');

/// The installed app: version name, store build number and build date.
class InstalledApp {
  const InstalledApp({required this.version, required this.build, this.builtOn});
  final String version;
  final int build;
  final DateTime? builtOn;
}

/// What the store has (recorded by the team in the admin panel).
class StoreRelease {
  const StoreRelease({required this.version, required this.build, required this.minBuild, required this.releasedAt, required this.notes, required this.storeUrl});
  final String version;
  final int build;
  final int minBuild;
  final DateTime? releasedAt;
  final Map<String, String> notes;
  final String storeUrl;

  factory StoreRelease.fromJson(Map<String, dynamic> j) {
    final latest = j['latest'] as Map<String, dynamic>;
    return StoreRelease(
      version: latest['version'] as String,
      build: (latest['build'] as num).toInt(),
      minBuild: (j['minBuild'] as num).toInt(),
      releasedAt: DateTime.tryParse(latest['releasedAt'] as String? ?? ''),
      notes: {for (final e in ((latest['notes'] as Map?) ?? const {}).entries) e.key as String: e.value as String},
      storeUrl: j['storeUrl'] as String,
    );
  }
}

enum UpdateState { upToDate, available, required, unknown }

class UpdateStatus {
  const UpdateStatus({required this.installed, this.release, this.state = UpdateState.unknown, this.checkedAt});
  final InstalledApp installed;
  final StoreRelease? release;
  final UpdateState state;
  final DateTime? checkedAt;
}

/// Checks on start, on return to the app (at most every 6 hours) and from
/// Settings. Google Play: a required update installs at once in Play's
/// full-screen flow; an optional one downloads in the background and asks to
/// restart. App Store: iOS does not let apps install updates themselves — the
/// App Store page opens (and the phone's automatic updates install it).
class AppUpdateController extends AsyncNotifier<UpdateStatus> with WidgetsBindingObserver {
  static const _every = Duration(hours: 6);
  bool _flexibleStarted = false;

  @override
  Future<UpdateStatus> build() async {
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() => WidgetsBinding.instance.removeObserver(this));
    final info = await _installed();
    unawaited(Future<void>.delayed(const Duration(seconds: 2), () => check()));
    return UpdateStatus(installed: info);
  }

  Future<InstalledApp> _installed() async {
    try {
      final p = await PackageInfo.fromPlatform();
      return InstalledApp(version: p.version, build: int.tryParse(p.buildNumber) ?? 0, builtOn: DateTime.tryParse(buildDate));
    } catch (_) {
      return InstalledApp(version: '—', build: 0, builtOn: DateTime.tryParse(buildDate));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s != AppLifecycleState.resumed) return;
    final last = state.valueOrNull?.checkedAt;
    if (last == null || DateTime.now().difference(last) > _every || state.valueOrNull?.state == UpdateState.required) unawaited(check());
  }

  String get _platform => !kIsWeb && Platform.isIOS ? 'ios' : 'android';

  /// Asks the server what the store has; returns the new status.
  Future<UpdateStatus> check({bool userAsked = false}) async {
    final installed = state.valueOrNull?.installed ?? await _installed();
    StoreRelease? rel;
    try {
      if (useApi) {
        final r = await ref.read(apiClientProvider).dio.get<Map<String, dynamic>>(
              '/app/release',
              queryParameters: {'platform': _platform, 'build': installed.build},
              options: Options(extra: {'auth': false}),
            );
        rel = StoreRelease.fromJson(r.data!);
      }
    } catch (e) {
      debugPrint('update check: $e');
    }
    final st = rel == null
        ? UpdateState.unknown
        : installed.build < rel.minBuild
            ? UpdateState.required
            : installed.build < rel.build
                ? UpdateState.available
                : UpdateState.upToDate;
    final next = UpdateStatus(installed: installed, release: rel, state: st, checkedAt: DateTime.now());
    state = AsyncData(next);
    if (!kIsWeb && Platform.isAndroid && (st == UpdateState.required || (st == UpdateState.available && userAsked))) unawaited(_playUpdate(required: st == UpdateState.required));
    return next;
  }

  /// Google Play's own in-app update flow (needs the app installed from Play).
  Future<void> _playUpdate({required bool required}) async {
    try {
      final info = await InAppUpdate.checkForUpdate();
      if (info.updateAvailability != UpdateAvailability.updateAvailable) return;
      if (required && info.immediateUpdateAllowed) {
        await InAppUpdate.performImmediateUpdate();
      } else if (info.flexibleUpdateAllowed && !_flexibleStarted) {
        _flexibleStarted = true;
        await InAppUpdate.startFlexibleUpdate();
        await InAppUpdate.completeFlexibleUpdate(); // installs and restarts once downloaded
      }
    } catch (e) {
      debugPrint('play update: $e'); // side-loaded / no Play: the store page is offered instead
    }
  }

  /// "Update now": Play's flow on Android, the App Store page on iOS.
  Future<void> updateNow() async {
    final s = state.valueOrNull;
    if (!kIsWeb && Platform.isAndroid) {
      await _playUpdate(required: s?.state == UpdateState.required);
      return;
    }
    final url = s?.release?.storeUrl;
    if (url != null) await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }
}

final appUpdateProvider = AsyncNotifierProvider<AppUpdateController, UpdateStatus>(AppUpdateController.new);
