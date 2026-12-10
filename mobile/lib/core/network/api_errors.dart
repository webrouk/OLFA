import 'package:dio/dio.dart';

import '../errors/failure.dart';
import '../security/account_restriction.dart';
import 'network_guard.dart';

/// Maps backend error envelopes `{ error: { code, details } }` (see backend
/// src/common/errors.ts) to typed domain failures.
Failure toFailure(Object e, {String quota = 'likes'}) {
  if (e is Failure) return e;
  if (e is! DioException) return const ServerFailure();
  if (e.type == DioExceptionType.connectionError ||
      e.type == DioExceptionType.connectionTimeout ||
      e.type == DioExceptionType.receiveTimeout ||
      e.type == DioExceptionType.sendTimeout ||
      e.response == null) {
    return const NetworkFailure();
  }
  final body = e.response?.data;
  final err = body is Map ? body['error'] : null;
  final code = err is Map ? err['code'] as String? : null;
  final details = err is Map && err['details'] is Map ? Map<String, dynamic>.from(err['details'] as Map) : const <String, dynamic>{};
  int? intOf(String k) => details[k] is num ? (details[k] as num).toInt() : null;

  if (code == 'ACCOUNT_BANNED' || code == 'ACCOUNT_SUSPENDED') {
    // the router moves to the closed-account screen
    final r = AccountRestriction.fromDetails(code!, details);
    accountRestriction.value = r;
    return AccountRestrictedFailure(permanent: r.permanent);
  }

  if (code == 'NETWORK_BLOCKED') {
    // VPN / proxy / Tor / data center: the whole app is covered by the network screen
    networkBlock.value = details['reason'] as String? ?? 'VPN';
    return const ServerFailure('network_blocked');
  }

  return switch (code) {
    'UNAUTHORIZED' => const UnauthorizedFailure(),
    'OTP_INVALID' => InvalidOtpFailure(intOf('attemptsLeft') ?? 0),
    'OTP_LOCKED' => const InvalidOtpFailure(0),
    'OTP_EXPIRED' => const ServerFailure('otp_expired'),
    'OTP_COOLDOWN' || 'RATE_LIMITED' => OtpRateLimitedFailure(Duration(seconds: intOf('retryAfter') ?? 30)),
    'QUOTA_EXCEEDED' => QuotaExceededFailure(details['quota'] as String? ?? quota),
    'ENTITLEMENT_REQUIRED' => EntitlementRequiredFailure(details['feature'] as String? ?? 'advancedFilters'),
    'DUPLICATE' => const AlreadyActedFailure(),
    'VALIDATION' || 'UNDERAGE' || 'UPLOAD_INVALID' => ValidationFailure(details['field'] as String? ?? code!.toLowerCase()),
    'NOT_ELIGIBLE' => const ServerFailure('not_eligible'),
    'BLOCKED' => const ServerFailure('blocked'),
    'ACCOUNT_NOT_ACTIVE' => const ServerFailure('account_not_active'),
    'ACCOUNT_FROZEN' => const ServerFailure('account_frozen'),
    'NOT_FOUND' => const ServerFailure('not_found'),
    'CONVERSATION_CLOSED' => const ServerFailure('conversation_closed'),
    'CONVERSATION_LOCKED' => const EntitlementRequiredFailure('visibleConversations'),
    'REMATCH_USED' => const ServerFailure('rematch_used'),
    'INVALID_STATE' => const ServerFailure('invalid_state'),
    'NOT_PAID' => const ServerFailure('not_paid'),
    'ACCOUNT_TYPE_LOCKED' => const ServerFailure('account_type_locked'),
    'WRONG_ACCOUNT_TYPE' => const ServerFailure('wrong_account_type'),
    'SLOT_TAKEN' || 'SLOT_UNAVAILABLE' => const SlotUnavailableFailure(),
    'SELFIE_CHECKS_FAILED' => SelfieChecksFailure([for (final f in (details['failed'] as List? ?? const [])) '$f']),
    'SELFIE_REQUIRED' => const ServerFailure('selfie_required'),
    'INSUFFICIENT_BALANCE' => const ServerFailure('insufficient_balance'),
    'REVIEW_REQUIRED' => const ServerFailure('review_required'),
    'STORE_VERIFICATION_FAILED' => const ServerFailure('store_verification_failed'),
    'DEVICE_LIMIT' => const ServerFailure('device_limit'),
    'LOCATION_REJECTED' => const ServerFailure('location_rejected'),
    'SPAM_SUSPECTED' => const ServerFailure('spam_suspected'),
    'UNDER_REVIEW' => const ServerFailure('under_review'),
    'CONFLICT' when details['reason'] == 'boost_active' => const ServerFailure('boost_active'),
    'CONFLICT' when details['reason'] == 'incognito' => const ServerFailure('incognito_on'),
    'CONFLICT' => const ServerFailure('conflict'),
    _ => const ServerFailure(),
  };
}

/// Runs an API call and rethrows any error as a [Failure].
Future<T> guard<T>(Future<T> Function() call, {String quota = 'likes'}) async {
  try {
    return await call();
  } catch (e) {
    throw toFailure(e, quota: quota);
  }
}
