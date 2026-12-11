import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../localization/locale_provider.dart';
import '../security/secure_store.dart';
import 'api_errors.dart';
import 'network_guard.dart';

/// `--dart-define=API_BASE_URL=https://api.meetedia.com` switches every repository
/// from the demo data source to the real backend. Empty = demo mode.
const apiBaseUrl = String.fromEnvironment('API_BASE_URL');
const useApi = apiBaseUrl != '';

/// Dio with: bearer auth, Accept-Language, and single-flight refresh-token
/// rotation on 401 (the backend revokes the whole family on token reuse).
class ApiClient {
  ApiClient(this._store, this._lang) {
    dio = Dio(BaseOptions(
      baseUrl: '$apiBaseUrl/v1',
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
      contentType: Headers.jsonContentType,
    ));
    dio.interceptors.add(QueuedInterceptorsWrapper(
      onRequest: (options, handler) async {
        options.headers['Accept-Language'] = _lang();
        // the device's own VPN check: one signal for the server's network rules
        if (await VpnProbe.instance.active()) options.headers['X-Olfa-Net'] = 'vpn';
        if (options.extra['auth'] != false) {
          final token = await _store.readAccessToken();
          if (token != null) options.headers['Authorization'] = 'Bearer $token';
        }
        handler.next(options);
      },
      onError: (e, handler) async {
        // Closed by the admin panel → closed-account screen, even outside a repository call.
        final err = e.response?.data is Map ? (e.response!.data as Map)['error'] : null;
        if (err is Map && (err['code'] == 'ACCOUNT_BANNED' || err['code'] == 'ACCOUNT_SUSPENDED' || err['code'] == 'NETWORK_BLOCKED')) {
          toFailure(e);
          return handler.next(e);
        }
        final retried = e.requestOptions.extra['retried'] == true;
        if (e.response?.statusCode == 401 && !retried && e.requestOptions.extra['auth'] != false) {
          final r = await _refresh();
          if (r == _Refresh.ok) {
            final opts = e.requestOptions..extra['retried'] = true;
            opts.headers['Authorization'] = 'Bearer ${await _store.readAccessToken()}';
            opts.headers['Accept-Language'] = _lang();
            try {
              // Retry on a bare client: re-entering this queued interceptor would deadlock.
              return handler.resolve(await Dio(dio.options).fetch(opts));
            } on DioException catch (e2) {
              return handler.next(e2);
            }
          }
          // Only a session the server refused (signed out, closed from another device,
          // account closed) ends here. No connection or a server hiccup keeps the
          // member signed in: the request fails, the session stays.
          if (r == _Refresh.refused) {
            await _store.clear();
            onSessionExpired?.call();
          }
        }
        handler.next(e);
      },
    ));
  }

  final SecureStore _store;
  final String Function() _lang;
  late final Dio dio;
  void Function()? onSessionExpired;
  Future<_Refresh>? _refreshing;

  Future<_Refresh> _refresh() => _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);

  Future<_Refresh> _doRefresh() async {
    final rt = await _store.readRefreshToken();
    if (rt == null) return _Refresh.refused;
    // a couple of quiet retries for flaky networks before giving up (still signed in)
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final r = await Dio(BaseOptions(baseUrl: '$apiBaseUrl/v1', connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 20)))
            .post<Map<String, dynamic>>('/auth/refresh', data: {'refreshToken': rt}, options: Options(headers: {if (await VpnProbe.instance.active()) 'X-Olfa-Net': 'vpn'}));
        await _store.saveTokens(access: r.data!['accessToken'] as String, refresh: r.data!['refreshToken'] as String);
        return _Refresh.ok;
      } on DioException catch (e) {
        final code = e.response?.statusCode;
        if (code == 401) return _Refresh.refused;
        if (code == 403) {
          toFailure(e); // banned / suspended → the closed-account screen; VPN → the network screen
          return _Refresh.unavailable;
        }
        if (code != null && code < 500 && code != 429) return _Refresh.unavailable;
        await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
      }
    }
    return _Refresh.unavailable;
  }

  /// Requests that must not carry a token (OTP, plans).
  static Options public() => Options(extra: {'auth': false});
}

/// ok: new tokens saved · refused: the server ended the session · unavailable: try later.
enum _Refresh { ok, refused, unavailable }

final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient(ref.read(secureStoreProvider), () => ref.read(localeProvider).languageCode);
});
