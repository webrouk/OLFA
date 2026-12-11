import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Why the server refused this connection: 'VPN' · 'TOR' · 'PROXY' ·
/// 'DATACENTER' · 'BOT' (too many requests). Null = allowed. Set from the
/// server's NETWORK_BLOCKED error (any request) and from /net/check; the
/// app-level [NetworkGate] covers everything while it is set.
final networkBlock = ValueNotifier<String?>(null);

/// The device's own check, sent to the server as `X-Olfa-Net: vpn` (one
/// signal among several — the server decides). A VPN shows up as a tunnel
/// interface with an address: tun/ppp/ipsec/wg on Android, utun/ipsec/ppp on
/// iOS. iOS keeps a few utun interfaces for itself (iCloud, Handoff) with
/// link-local IPv6 only, so only a tunnel with a routable address counts.
class VpnProbe {
  VpnProbe._();
  static final instance = VpnProbe._();

  static final _tunnel = RegExp(r'^(tun|tap|ppp|pptp|l2tp|ipsec|utun|wg|nordlynx|proton)\d*', caseSensitive: false);
  bool _last = false;
  DateTime _at = DateTime.fromMillisecondsSinceEpoch(0);
  Future<bool>? _running;

  /// Cached for 20 s; never throws (no answer = no signal).
  Future<bool> active() async {
    if (kIsWeb) return false;
    if (DateTime.now().difference(_at) < const Duration(seconds: 20)) return _last;
    return _running ??= _probe().whenComplete(() => _running = null);
  }

  Future<bool> _probe() async {
    try {
      final list = await NetworkInterface.list(includeLoopback: false, includeLinkLocal: false).timeout(const Duration(milliseconds: 600));
      _last = list.any((i) => isTunnel(i.name, [for (final a in i.addresses) a.address]));
    } catch (_) {
      _last = false;
    }
    _at = DateTime.now();
    return _last;
  }

  /// A tunnel interface carrying a usable (not link-local) address.
  @visibleForTesting
  static bool isTunnel(String name, List<String> addresses) =>
      _tunnel.hasMatch(name) && addresses.any((a) => !a.toLowerCase().startsWith('fe80') && a != '::1' && !a.startsWith('127.'));
}
