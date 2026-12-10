import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/localization/generated/app_localizations.dart';
import '../../core/network/api_client.dart';
import '../../core/network/network_guard.dart';
import '../../core/theme/olfa_colors.dart';
import '../../core/theme/olfa_typography.dart';
import '../../core/widgets/olfa_widgets.dart';

/// Asks the server once at start whether this connection is allowed, and
/// covers the whole app while it is not (VPN, proxy, Tor, a data center, or
/// too many requests). "I turned it off" asks again; nothing else works
/// until the connection is direct. The server enforces this on every request
/// anyway — this screen only explains it.
class NetworkGate extends ConsumerStatefulWidget {
  const NetworkGate({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<NetworkGate> createState() => _NetworkGateState();
}

class _NetworkGateState extends ConsumerState<NetworkGate> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // back from Settings (where the VPN was turned off): ask again by itself
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && networkBlock.value != null) unawaited(_check());
  }

  Future<bool> _check() async {
    if (!useApi) return true;
    try {
      final vpn = await VpnProbe.instance.active();
      final r = await ref.read(apiClientProvider).dio.get<Map<String, dynamic>>('/net/check', options: ApiClient.public().copyWith(headers: {if (vpn) 'X-Olfa-Net': 'vpn'}));
      final allowed = r.data?['allowed'] != false;
      networkBlock.value = allowed ? null : (r.data?['reason'] as String? ?? 'VPN');
      return allowed;
    } catch (_) {
      return networkBlock.value == null; // no answer: nothing changes (the server still decides per request)
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
        valueListenable: networkBlock,
        builder: (context, reason, child) => Stack(children: [
          // the app underneath is kept (no state lost) but not reachable
          ExcludeSemantics(excluding: reason != null, child: AbsorbPointer(absorbing: reason != null, child: child)),
          if (reason != null) Positioned.fill(child: NetworkBlockedScreen(reason: reason, onRetry: _check)),
        ]),
        child: widget.child,
      );
}

class NetworkBlockedScreen extends StatefulWidget {
  const NetworkBlockedScreen({super.key, required this.reason, required this.onRetry});
  final String reason;
  final Future<bool> Function() onRetry;
  @override
  State<NetworkBlockedScreen> createState() => _NetworkBlockedScreenState();
}

class _NetworkBlockedScreenState extends State<NetworkBlockedScreen> {
  bool _checking = false;

  Future<void> _retry() async {
    setState(() => _checking = true);
    final ok = await widget.onRetry();
    if (!mounted) return;
    setState(() => _checking = false);
    if (!ok) showToast(context, AppLocalizations.of(context).netStillBlocked);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final (title, body) = switch (widget.reason) {
      'TOR' => (l.netTorTitle, l.netTorBody),
      'PROXY' => (l.netProxyTitle, l.netProxyBody),
      'DATACENTER' => (l.netDcTitle, l.netDcBody),
      'BOT' => (l.netBusyTitle, l.netBusyBody),
      _ => (l.netVpnTitle, l.netVpnBody),
    };
    final busy = widget.reason == 'BOT';
    return Material(
      color: OlfaColors.white,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 20),
          child: Column(children: [
            const Spacer(flex: 3),
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(color: OlfaColors.primaryTint(), shape: BoxShape.circle),
              child: Icon(busy ? Icons.hourglass_top_rounded : Icons.vpn_lock_rounded, size: 36, color: OlfaColors.primary),
            ),
            const SizedBox(height: 22),
            Semantics(header: true, child: Text(title, style: t.h2, textAlign: TextAlign.center)),
            const SizedBox(height: 10),
            Text(body, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted), textAlign: TextAlign.center),
            if (!busy) ...[
              const SizedBox(height: 22),
              _Step(n: 1, text: l.netStep1),
              _Step(n: 2, text: l.netStep2),
              _Step(n: 3, text: l.netStep3),
            ],
            const Spacer(flex: 4),
            PrimaryButton(label: busy ? l.netRetry : l.netTurnedOff, loading: _checking, onPressed: _checking ? null : _retry),
            const SizedBox(height: 10),
            Text(l.netWhy, style: t.caption, textAlign: TextAlign.center),
          ]),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.text});
  final int n;
  final String text;
  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: const BoxDecoration(color: OlfaColors.gray, shape: BoxShape.circle),
          child: Text('$n', style: t.caption.copyWith(fontWeight: FontWeight.w700, color: OlfaColors.black)),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: t.bodySmall)),
      ]),
    );
  }
}
