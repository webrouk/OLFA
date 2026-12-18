import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/localization/bidi_text.dart';
import '../../../core/security/screen_guard.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/models/models.dart';
import '../../settings/presentation/report_sheet.dart';
import '../application/chat_controller.dart';
import '../application/chat_prefs.dart';
import '../data/messaging_repository_impl.dart';
import '../../../core/errors/failure.dart';
import 'conversations_screen.dart' show OfflineBar, showConversationMenu;
import '../../../shared/components/verification_ticks.dart';
import 'chat_widgets.dart';
import 'chat_wallpaper.dart';
import 'calls_sheet.dart';
import 'chat_share.dart';
import '../application/incoming_sounds.dart' show OpenChat;
import 'disappearing.dart';
import 'compat_widgets.dart';
import 'package:flutter/services.dart';

import '../../../core/routing/navigation.dart';

/// 19 — Private chat: realtime, paginated, optimistic, keyboard-aware.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.conversationId});
  final String conversationId;
  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _scroll = ScrollController();
  bool _showJump = false;
  late final ScreenGuard _guard = ref.read(screenGuardProvider);

  /// How many of their messages were unread when the chat opened: a
  /// "New messages" line sits above the first of them (until I send).
  late int _unreadAtOpen = ref.read(conversationIndexProvider).valueOrNull?.visible.where((c) => c.id == widget.conversationId).firstOrNull?.unread ?? 0;

  /// Their messages that arrived while I was scrolled up (shown on the jump button).
  int _newBelow = 0;
  StreamSubscription<void>? _shots;

  @override
  void initState() {
    super.initState();
    OpenChat.id = widget.conversationId;
    // conversations stay out of screenshots and recordings (Android: blocked; iOS: covered while recording)
    unawaited(_guard.protect(true));
    _shots = _guard.screenshots.listen((_) {
      if (mounted) showToast(context, AppLocalizations.of(context).screenshotNote);
    });
    _scroll.addListener(() {
      // reverse: true → offset 0 is the newest message.
      final far = _scroll.offset > 400;
      if (far != _showJump) setState(() => _showJump = far);
      if (_scroll.offset < 40 && _newBelow > 0) setState(() => _newBelow = 0);
      // back at the newest messages: drop pages scrolled through long ago (memory stays flat)
      if (_scroll.offset < 80) ref.read(chatControllerProvider(widget.conversationId).notifier).trimToRecent();
      if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 200) {
        ref.read(chatControllerProvider(widget.conversationId).notifier).loadOlder();
      }
    });
  }

  @override
  void dispose() {
    if (OpenChat.id == widget.conversationId) OpenChat.id = null;
    unawaited(_shots?.cancel());
    unawaited(_guard.protect(false));
    _scroll.dispose();
    super.dispose();
  }

  /// Index (newest = 0) of the oldest of their messages that were unread at open.
  int _firstUnreadIndex(List<ChatMessage> newestFirst) {
    var seen = 0;
    for (var i = 0; i < newestFirst.length; i++) {
      if (newestFirst[i].fromMe) continue;
      seen++;
      if (seen == _unreadAtOpen) return i;
    }
    return -1;
  }

  void _reply(ChatMessage m) {
    if (m.isPending || m.kind == MessageKind.compat || m.kind == MessageKind.system) return;
    HapticFeedback.selectionClick();
    ref.read(replyTargetProvider(widget.conversationId).notifier).state = quoteOf(m);
  }

  void _jumpToLatest() {
    if (_newBelow > 0) setState(() => _newBelow = 0);
    if (!_scroll.hasClients) return;
    _scroll.animateTo(0, duration: motion(context, const Duration(milliseconds: 250)), curve: Curves.easeOut);
  }

  /// Long-press a message: copy, or report a message from the other person.
  Future<void> _messageMenu(ChatMessage m, Conversation? conv) async {
    final l = AppLocalizations.of(context);
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: TileGroup(children: [
            if (!m.isPending && m.kind != MessageKind.compat && (conv?.canWrite ?? false))
              OlfaListTile(
                icon: Icons.reply_rounded,
                title: l.reply,
                showChevron: false,
                onTap: () {
                  Navigator.of(sheet).pop();
                  _reply(m);
                },
              ),
            if (m.fromMe && !m.isPending)
              OlfaListTile(
                icon: Icons.info_outline_rounded,
                title: l.messageInfo,
                showChevron: false,
                onTap: () {
                  Navigator.of(sheet).pop();
                  showMessageInfo(context, m);
                },
              ),
            if (m.body.isNotEmpty)
              OlfaListTile(
                icon: Icons.copy_rounded,
                title: l.copy,
                showChevron: false,
                onTap: () {
                  Clipboard.setData(ClipboardData(text: ChatShare.tryParse(m.kind, m.body)?.plainText ?? m.body));
                  Navigator.of(sheet).pop();
                  showToast(context, l.copied);
                },
              ),
            // still on this phone (waiting / failed): it can be removed before it is sent
            if (m.fromMe && (m.status == MessageStatus.queued || m.status == MessageStatus.failed))
              OlfaListTile(
                icon: Icons.delete_outline_rounded,
                title: l.deleteUnsent,
                danger: true,
                showChevron: false,
                onTap: () {
                  Navigator.of(sheet).pop();
                  ref.read(chatControllerProvider(widget.conversationId).notifier).discard(m.clientId);
                },
              ),
            if (!m.fromMe && conv?.peer != null)
              OlfaListTile(
                icon: Icons.flag_outlined,
                title: l.reportMessage,
                danger: true,
                showChevron: false,
                onTap: () {
                  Navigator.of(sheet).pop();
                  showReportSheet(context, ref, conv!.peer!, message: m);
                },
              ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    // The row the member tapped already has the name, photo and state: show them
    // at once; the full conversation replaces it when it arrives.
    final conv = ref.watch(conversationProvider(widget.conversationId)).valueOrNull ??
        ref.watch(conversationIndexProvider.select((v) => v.valueOrNull?.visible.where((c) => c.id == widget.conversationId).firstOrNull));
    final chat = ref.watch(chatControllerProvider(widget.conversationId));
    ref.listen(chatControllerProvider(widget.conversationId), (prev, next) {
      final a = prev?.valueOrNull?.messages, b = next.valueOrNull?.messages;
      if (a == null || b == null || b.length <= a.length || b.isEmpty) return;
      final last = b.last;
      if (last.fromMe) {
        if (_unreadAtOpen > 0) setState(() => _unreadAtOpen = 0); // I answered: the "new" line has served
      } else if (a.isNotEmpty && last.clientId != a.last.clientId && _showJump) {
        setState(() => _newBelow++);
      }
    });
    final online = ref.watch(connectionProvider);
    final typing = chat.valueOrNull?.peerTyping ?? false;

    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 0,
        shape: const Border(bottom: BorderSide(color: OlfaColors.gray)),
        title: conv == null
            ? const OlfaSkeleton(width: 120, height: 14)
            : InkWell(
                onTap: conv.peer == null ? null : () => context.pushOnce(Routes.profile(conv.peer!.id), extra: conv.peer),
                child: Row(children: [
                  if (conv.peer != null)
                    OlfaAvatar(size: 40, url: conv.peer!.mainPhoto?.thumbUrl, online: conv.peer!.online, activity: conv.peer!.activity, showActivity: conv.canWrite)
                  else
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: OlfaColors.primaryTint(), shape: BoxShape.circle),
                      child: const Icon(Icons.support_agent_rounded, color: OlfaColors.primary, size: 20),
                    ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(child: Text(conv.title, overflow: TextOverflow.ellipsis, style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700))),
                        if (conv.peer != null) ...[const SizedBox(width: 6), VerificationMark(profile: conv.peer!, size: 15)],
                      ]),
                      Text(
                        conv.isUnmatched
                            ? l.screenUnmatched
                            : typing
                                ? l.typing
                                : activityLevel(online: conv.peer?.online ?? false, activity: conv.peer?.activity) == null
                                    ? l.matchedRecently
                                    : activityLabel(l, online: conv.peer?.online ?? false, activity: conv.peer?.activity),
                        style: t.caption.copyWith(color: typing ? OlfaColors.primary : null),
                      ),
                    ]),
                  ),
                ]),
              ),
        actions: [
          // v0.65: the place for calls — the button only explains that calls aren't available yet
          if (conv != null && conv.peer != null && conv.canWrite)
            OlfaIconButton(icon: Icons.call_outlined, tooltip: l.callsAction, onPressed: () => showCallsSheet(context)),
          if (conv != null && conv.canWrite) _CompatAction(conversationId: widget.conversationId, peerName: conv.title),
          if (conv != null)
            OlfaIconButton(icon: Icons.more_horiz_rounded, tooltip: l.conversationMenu, onPressed: () => showConversationMenu(context, ref, conv)),
          const SizedBox(width: 6),
        ],
      ),
      body: Column(
        children: [
          if (!online) OfflineBar(text: l.offlineChat),
          if (conv != null && conv.expiringSoon && conv.expiresAt != null)
            _ExpiryBanner(days: daysUntil(conv.expiresAt!).clamp(0, 99).toInt()),
          if (conv != null && conv.canWrite && (chat.valueOrNull?.disappearSeconds ?? 0) > 0)
            _DisappearBanner(seconds: chat.valueOrNull!.disappearSeconds, onTap: () => showDisappearSheet(context, ref, widget.conversationId)),
          // v0.66: no compatibility bar above the chat — the icon in the top bar opens it
          Expanded(
            child: Stack(
              children: [
                // v0.63: Meetedia's own wallpaper behind the messages
                const Positioned.fill(child: ChatWallpaper()),
                chat.when(
                  skipLoadingOnReload: true,
                  loading: () => const Center(child: CircularProgressIndicator(color: OlfaColors.primary)),
                  error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(chatControllerProvider(widget.conversationId))),
                  data: (s) {
                    final items = s.messages.reversed.toList();
                    // "Seen 9:41" goes under my newest message the other person has read
                    final lastSeen = items.where((m) => m.fromMe && m.status == MessageStatus.read).firstOrNull;
                    return ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                      itemCount: items.length + (typing ? 1 : 0) + 1,
                      itemBuilder: (context, i) {
                        if (typing && i == 0) return const _TypingBubble();
                        final idx = i - (typing ? 1 : 0);
                        if (idx == items.length) {
                          return s.loadingMore
                              ? const Padding(padding: EdgeInsets.all(12), child: Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2, color: OlfaColors.primary))))
                              : (s.hasMore
                                  ? const SizedBox(height: 24)
                                  : Column(children: [
                                      const SecureChatIntro(),
                                      _SystemPill(text: l.matchedSayHello),
                                    ]));
                        }
                        final m = items[idx];
                        final older = idx + 1 < items.length ? items[idx + 1] : null;
                        final newer = idx > 0 ? items[idx - 1] : null;
                        final newDay = older == null || !DateUtils.isSameDay(older.sentAt, m.sentAt);
                        // messages from the same person within a few minutes read as one group:
                        // tight spacing, the tail only on the last bubble
                        bool together(ChatMessage? a, ChatMessage b) =>
                            a != null && a.kind != MessageKind.compat && a.kind != MessageKind.system && a.fromMe == b.fromMe && DateUtils.isSameDay(a.sentAt, b.sentAt) && a.sentAt.difference(b.sentAt).inMinutes.abs() < 5;
                        final groupStart = newDay || !together(older, m);
                        final groupEnd = !together(newer, m) || (newer != null && !DateUtils.isSameDay(newer.sentAt, m.sentAt));
                        // "New messages" above the first one that was unread when I opened the chat
                        final unreadLine = _unreadAtOpen > 0 && !m.fromMe && idx == _firstUnreadIndex(items);
                        // the compatibility result: its own card in the middle, not a bubble
                        if (m.kind == MessageKind.compat) {
                          return Column(key: ValueKey(m.clientId), children: [
                            if (newDay) _SystemPill(text: dayLabel(context, m.sentAt)),
                            if (m.compat != null) CompatResultCard(result: m.compat!, conversationId: m.conversationId),
                          ]);
                        }
                        // "disappearing messages turned on/off" — a notice in the middle, for both people
                        if (m.kind == MessageKind.system) {
                          return Column(key: ValueKey(m.clientId), children: [
                            if (newDay) _SystemPill(text: dayLabel(context, m.sentAt)),
                            _SystemPill(text: disappearNotice(l, m.body, mine: m.fromMe, peer: conv?.title ?? ''), icon: Icons.timer_outlined),
                          ]);
                        }
                        return Column(
                          key: ValueKey(m.clientId), // stable rows: no re-layout jumps when messages arrive
                          children: [
                          if (newDay) _SystemPill(text: dayLabel(context, m.sentAt)),
                          if (unreadLine) const _NewMessagesLine(),
                          _Bubble(
                            message: m,
                            groupStart: groupStart,
                            groupEnd: groupEnd,
                            peerName: conv?.title,
                            onReply: (conv?.canWrite ?? false) ? () => _reply(m) : null,
                            onLongPress: () => _messageMenu(m, conv),
                            onRetry: m.status == MessageStatus.failed
                                ? () => ref.read(chatControllerProvider(widget.conversationId).notifier).send(m.body, retryClientId: m.clientId)
                                : null,
                          ),
                          // v0.66: the small note under every shared item (advice + Meetedia's limit of responsibility)
                          if (ChatShare.isShare(m.kind))
                            Align(
                              alignment: m.fromMe ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(6, 3, 6, 4),
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.72),
                                  child: ShareNote(text: shareNoteFor(l, m.kind), alignEnd: m.fromMe),
                                ),
                              ),
                            ),
                          if (m.containsPhone)
                            Align(alignment: m.fromMe ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart, child: PhoneSafetyNote(mine: m.fromMe)),
                          if (identical(m, lastSeen))
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: Padding(
                                padding: const EdgeInsetsDirectional.only(end: 6, bottom: 2),
                                child: Text(
                                  m.readAt == null ? l.seen : l.seenAt(DateFormat.Hm().format(m.readAt!)),
                                  style: t.caption.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                        ]);
                      },
                    );
                  },
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: _guard.captured,
                  builder: (context, rec, _) => rec ? const Positioned.fill(child: _CaptureCover()) : const SizedBox.shrink(),
                ),
                if (_showJump)
                  PositionedDirectional(
                    bottom: 12,
                    end: 12,
                    child: Semantics(
                      label: _newBelow > 0 ? '${l.jumpToLatest}, ${l.newBelow(_newBelow)}' : null,
                      child: Stack(clipBehavior: Clip.none, children: [
                        OlfaIconButton(icon: Icons.keyboard_arrow_down_rounded, tooltip: l.jumpToLatest, style: OlfaIconStyle.elevated, circle: true, onPressed: _jumpToLatest),
                        if (_newBelow > 0) PositionedDirectional(top: -4, end: -4, child: ExcludeSemantics(child: CountBadge(count: _newBelow))),
                      ]),
                    ),
                  ),
              ],
            ),
          ),
          // Unmatched: messaging stops; one re-match request per conversation.
          if (conv != null && conv.isUnmatched) _UnmatchedPanel(conversation: conv) else ChatComposer(conversationId: widget.conversationId, peerName: conv?.title, onSent: _jumpToLatest),
        ],
      ),
    );
  }
}

class _Bubble extends StatefulWidget {
  const _Bubble({required this.message, this.onRetry, this.onLongPress, this.onReply, this.peerName, this.groupStart = true, this.groupEnd = true});
  final ChatMessage message;
  final bool groupStart, groupEnd;
  final VoidCallback? onRetry;
  final VoidCallback? onLongPress;

  /// Swipe the bubble toward the middle to answer it (like WhatsApp).
  final VoidCallback? onReply;
  final String? peerName;

  @override
  State<_Bubble> createState() => _BubbleState();
}

class _BubbleState extends State<_Bubble> {
  double _dx = 0;
  static const _trigger = 64.0;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final canSwipe = widget.onReply != null && !widget.message.isPending;
    // a reading-direction swipe toward the inside of the screen: start → end
    final sign = rtl ? -1.0 : 1.0;
    final progress = (_dx.abs() / _trigger).clamp(0.0, 1.0).toDouble();
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: !canSwipe
          ? null
          : (d) => setState(() => _dx = ((_dx + d.delta.dx) * sign).clamp(0.0, _trigger * 1.3).toDouble() * sign),
      onHorizontalDragEnd: !canSwipe
          ? null
          : (_) {
              if (progress >= 1) widget.onReply!();
              setState(() => _dx = 0);
            },
      onHorizontalDragCancel: () => setState(() => _dx = 0),
      child: Stack(alignment: AlignmentDirectional.centerStart, children: [
        if (progress > 0)
          PositionedDirectional(
            start: 4,
            child: Opacity(
              opacity: progress,
              child: Transform.scale(scale: 0.6 + 0.4 * progress, child: const Icon(Icons.reply_rounded, color: OlfaColors.primary)),
            ),
          ),
        AnimatedContainer(
          duration: _dx == 0 ? const Duration(milliseconds: 160) : Duration.zero,
          curve: Curves.easeOut,
          transform: Matrix4.translationValues(_dx, 0, 0),
          child: _BubbleBody(message: widget.message, onRetry: widget.onRetry, onLongPress: widget.onLongPress, peerName: widget.peerName, groupStart: widget.groupStart, groupEnd: widget.groupEnd),
        ),
      ]),
    );
  }
}

class _BubbleBody extends StatelessWidget {
  const _BubbleBody({required this.message, this.onRetry, this.onLongPress, this.peerName, this.groupStart = true, this.groupEnd = true});
  final ChatMessage message;
  final bool groupStart, groupEnd;
  final VoidCallback? onRetry;
  final VoidCallback? onLongPress;
  final String? peerName;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final me = message.fromMe;
    final maxW = MediaQuery.sizeOf(context).width * 0.78;
    final fg = me ? OlfaColors.white : OlfaColors.black;
    final share = ChatShare.tryParse(message.kind, message.body);
    const r = Radius.circular(20);
    const tail = Radius.circular(6);
    // a group reads as one block: the sender-side top corner is round only on the
    // first bubble, the small tail corner sits at the bottom of each one
    final topSide = groupStart ? r : tail;
    final statusIcon = switch (message.status) {
      MessageStatus.queued => Icons.cloud_off_rounded, // waiting for the connection, sent by itself
      MessageStatus.sending => Icons.schedule_rounded,
      MessageStatus.sent => Icons.check_rounded,
      MessageStatus.delivered => Icons.done_all_rounded,
      MessageStatus.read => Icons.done_all_rounded,
      MessageStatus.failed => Icons.error_outline_rounded,
    };
    return Align(
      alignment: me ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: Padding(
        padding: EdgeInsets.only(top: groupStart ? 6 : 1.5, bottom: groupEnd ? 2 : 0),
        child: Column(
          crossAxisAlignment: me ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Semantics(
              container: true,
              label: '${me ? l.msgFromYou : (peerName ?? '')}: ${share != null ? shareShortLabel(l, message.kind) : message.body.isEmpty ? switch (message.kind) { MessageKind.voice => l.voiceMessageShort, MessageKind.image => l.photoMessageShort, MessageKind.file => l.documentShort, _ => '' } : message.body}, ${DateFormat.Hm().format(message.sentAt)}',
              child: GestureDetector(
              onLongPress: onLongPress,
              child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxW),
              child: Container(
                padding: message.kind == MessageKind.image ? const EdgeInsets.fromLTRB(4, 4, 4, 6) : const EdgeInsets.fromLTRB(14, 10, 14, 6),
                decoration: BoxDecoration(
                  // v0.63: on the wallpaper, theirs are white cards with a hairline, mine stay black
                  color: me ? OlfaColors.primary : OlfaColors.white,
                  border: me ? null : Border.all(color: const Color(0xFFE6E6E6)),
                  boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 6, offset: Offset(0, 1.5))],
                  borderRadius: BorderRadiusDirectional.only(
                    topStart: me ? r : topSide,
                    topEnd: me ? topSide : r,
                    bottomStart: me ? r : tail,
                    bottomEnd: me ? tail : r,
                  ),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                  if (message.replyTo != null)
                    Container(
                      margin: EdgeInsets.only(bottom: 6, top: message.kind == MessageKind.image ? 4 : 0),
                      padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 10, 6),
                      decoration: BoxDecoration(
                        color: me ? OlfaColors.white.withValues(alpha: 0.16) : OlfaColors.gray,
                        borderRadius: OlfaRadius.all(12),
                        border: BorderDirectional(start: BorderSide(color: me ? OlfaColors.white : OlfaColors.primary, width: 3)),
                      ),
                      child: QuoteText(quote: message.replyTo!, peerName: peerName, onBubble: true, mine: me),
                    ),
                  if (message.kind == MessageKind.image && message.attachments.isNotEmpty) PhotoGrid(items: message.attachments, maxWidth: maxW - 8),
                  if (message.kind == MessageKind.voice && message.attachments.isNotEmpty) VoiceBubble(attachment: message.attachments.first, mine: me),
                  if (message.kind == MessageKind.file) for (final a in message.attachments) DocumentBubble(attachment: a, mine: me),
                  // v0.66: a shared location / contact / bank details is a card, not text
                  if (share != null) ShareCard(share: share, mine: me),
                  if (message.body.isNotEmpty && share == null)
                    Padding(
                      padding: message.kind == MessageKind.image ? const EdgeInsets.fromLTRB(10, 6, 10, 0) : (message.kind == MessageKind.file ? const EdgeInsets.only(top: 6) : EdgeInsets.zero),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        widthFactor: 1,
                        // each message reads in its own direction (an Arabic line stays right-to-left in an English app)
                        child: Consumer(
                          builder: (context, ref, _) {
                            final scale = ref.watch(chatPrefsProvider.select((p) => p.textSize.scale));
                            final base = context.type.bodyMedium;
                            return Text(
                              isolateNumbers(message.body),
                              textDirection: firstStrongDirection(message.body),
                              style: base.copyWith(color: fg, height: 1.45, fontSize: (base.fontSize ?? 15) * scale),
                            );
                          },
                        ),
                      ),
                    ),
                  const SizedBox(height: 2),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    // a disappearing message carries a small timer next to its time
                    if (message.expiresAt != null) ...[
                      Semantics(label: l.disappearingMessage, child: Icon(Icons.timer_outlined, size: 11, color: fg.withValues(alpha: 0.75))),
                      const SizedBox(width: 3),
                    ],
                    Text(DateFormat.Hm().format(message.sentAt), style: TextStyle(fontSize: 10.5, color: fg.withValues(alpha: 0.75), fontFamily: 'Montserrat')),
                    if (me) ...[
                      const SizedBox(width: 4),
                      Semantics(
                        label: switch (message.status) {
                          MessageStatus.queued => l.msgQueued,
                          MessageStatus.sending => l.sending,
                          MessageStatus.sent => l.msgSent,
                          MessageStatus.delivered => l.msgDelivered,
                          MessageStatus.read => l.msgRead,
                          MessageStatus.failed => l.notSentRetry,
                        },
                        // sent ✓ · delivered ✓✓ (dim) · read ✓✓ lit — the change animates so it is noticed
                        child: AnimatedSwitcher(
                          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 260),
                          transitionBuilder: (c, a) => ScaleTransition(scale: Tween(begin: 0.6, end: 1.0).animate(a), child: FadeTransition(opacity: a, child: c)),
                          child: Icon(
                            statusIcon,
                            key: ValueKey(message.status),
                            size: message.status == MessageStatus.read ? 16 : 14,
                            color: message.status == MessageStatus.read ? OlfaColors.white : fg.withValues(alpha: 0.55),
                            shadows: message.status == MessageStatus.read ? const [Shadow(color: Color(0x66FFFFFF), blurRadius: 6)] : null,
                          ),
                        ),
                      ),
                    ],
                  ]),
                ]),
              ),
            ),
            ),
            ),
            if (me && message.status == MessageStatus.queued)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(l.msgQueuedNote, style: context.type.caption),
              ),
            if (onRetry != null)
              TextButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(l.notSentRetry),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              ),
          ],
        ),
      ),
    );
  }
}

/// Today · Yesterday · the weekday within the last week · the date.
String dayLabel(BuildContext context, DateTime d) {
  final l = AppLocalizations.of(context);
  final lang = Localizations.localeOf(context).languageCode;
  final now = DateTime.now();
  final days = DateUtils.dateOnly(now).difference(DateUtils.dateOnly(d)).inDays;
  if (days == 0) return l.dayToday;
  if (days == 1) return l.dayYesterday;
  if (days < 7) return DateFormat.EEEE(lang).format(d);
  return d.year == now.year ? DateFormat.MMMMd(lang).format(d) : DateFormat.yMMMd(lang).format(d);
}

/// "New messages" — where reading starts when the chat opens with unread messages.
class _NewMessagesLine extends StatelessWidget {
  const _NewMessagesLine();
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          const Expanded(child: Divider(color: OlfaColors.primary, thickness: 1)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(AppLocalizations.of(context).newMessagesDivider, style: context.type.caption.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w700)),
          ),
          const Expanded(child: Divider(color: OlfaColors.primary, thickness: 1)),
        ]),
      );
}

class _SystemPill extends StatelessWidget {
  const _SystemPill({required this.text, this.icon});
  final String text;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 24),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(color: OlfaColors.white, border: Border.all(color: const Color(0xFFE6E6E6)), borderRadius: OlfaRadius.all(12)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 14, color: OlfaColors.black), const SizedBox(width: 6)],
            Flexible(child: Text(text, textAlign: TextAlign.center, style: context.type.caption.copyWith(color: OlfaColors.black))),
          ]),
        ),
      );
}

/// A strip under the header while disappearing messages are on (tap to change).
class _DisappearBanner extends StatelessWidget {
  const _DisappearBanner({required this.seconds, required this.onTap});
  final int seconds;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Material(
      color: OlfaColors.gray,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: [
            const Icon(Icons.timer_outlined, size: 16),
            const SizedBox(width: 8),
            Expanded(child: Text(l.disappearOnBanner(disappearLabel(l, seconds)), style: context.type.caption.copyWith(color: OlfaColors.black))),
            Text(l.change, style: context.type.caption.copyWith(color: OlfaColors.black, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}

class _TypingBubble extends StatefulWidget {
  const _TypingBubble();
  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(color: OlfaColors.white, border: Border.all(color: const Color(0xFFE6E6E6)), borderRadius: OlfaRadius.all(20)),
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, __) => Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(3, (i) {
              final phase = ((_c.value * 3) - i).clamp(0.0, 1.0).toDouble();
              final double o = reduceMotion(context) ? 0.6 : 0.3 + 0.7 * (1 - (phase - 0.5).abs() * 2).clamp(0.0, 1.0).toDouble();
              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 2),
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: OlfaColors.black.withValues(alpha: o * 0.5), shape: BoxShape.circle),
              );
            }),
          ),
        ),
      ),
    );
  }
}

/// App-bar entry to the compatibility questions; a dot when the other person
/// finished and I haven't.
class _CompatAction extends ConsumerWidget {
  const _CompatAction({required this.conversationId, required this.peerName});
  final String conversationId;
  final String peerName;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final s = ref.watch(compatControllerProvider(conversationId)).valueOrNull;
    if (s != null && !s.enabled) return const SizedBox.shrink();
    final nudge = s != null && s.peerCompleted && !s.iCompleted && s.status != CompatStatus.result;
    return Stack(clipBehavior: Clip.none, children: [
      OlfaIconButton(icon: Icons.join_inner_rounded, tooltip: l.compatShort, onPressed: () => showCompatSheet(context, conversationId: conversationId, peerName: peerName)),
      if (nudge)
        PositionedDirectional(
          top: 10,
          end: 10,
          child: Container(width: 9, height: 9, decoration: BoxDecoration(color: OlfaColors.primary, shape: BoxShape.circle, border: Border.all(color: OlfaColors.white, width: 1.5))),
        ),
    ]);
  }
}

class _ExpiryBanner extends StatelessWidget {
  const _ExpiryBanner({required this.days});
  final int days;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        color: OlfaColors.primaryTint(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        child: Row(children: [
          const Icon(Icons.schedule_rounded, size: 17, color: OlfaColors.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(AppLocalizations.of(context).expiresInDays(days), style: context.type.bodySmall)),
        ]),
      );
}

/// Replaces the composer after an unmatch.
class _UnmatchedPanel extends ConsumerStatefulWidget {
  const _UnmatchedPanel({required this.conversation});
  final Conversation conversation;
  @override
  ConsumerState<_UnmatchedPanel> createState() => _UnmatchedPanelState();
}

class _UnmatchedPanelState extends ConsumerState<_UnmatchedPanel> {
  bool _busy = false;

  Future<void> _do(Future<void> Function() op, String done) async {
    setState(() => _busy = true);
    try {
      await op();
      if (mounted) showToast(context, done);
    } on Failure catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final c = widget.conversation;
    final actions = ref.read(conversationActionsProvider);
    final rm = c.rematch;
    final text = switch (rm?.status) {
      RematchStatus.pending => rm!.byMe ? l.rematchWaiting(c.title) : l.rematchIncoming(c.title),
      RematchStatus.declined || RematchStatus.accepted => rm!.status == RematchStatus.declined ? l.rematchDeclined : l.rematchAlreadyUsed,
      null => l.chatClosedUnmatched,
    };
    return DecoratedBox(
      decoration: const BoxDecoration(color: OlfaColors.white, border: Border(top: BorderSide(color: OlfaColors.gray))),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.link_off_rounded, size: 19, color: OlfaColors.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(text, style: context.type.bodySmall)),
            ]),
            const SizedBox(height: 10),
            if (c.canRequestRematch) ...[
              PrimaryButton(label: l.rematchRequest, loading: _busy, onPressed: _busy ? null : () => _do(() => actions.requestRematch(c.id), l.rematchSent)),
              const SizedBox(height: 4),
              Text(l.rematchRequestBody, textAlign: TextAlign.center, style: context.type.caption),
            ] else if (c.canAnswerRematch)
              Row(children: [
                Expanded(child: SecondaryButton(label: l.rematchDecline, onPressed: _busy ? null : () => _do(() => actions.respondRematch(c.id, accept: false), l.rematchDeclined))),
                const SizedBox(width: 10),
                Expanded(child: PrimaryButton(label: l.rematchAccept, loading: _busy, onPressed: _busy ? null : () => _do(() => actions.respondRematch(c.id, accept: true), l.rematchAccepted))),
              ])
            else
              Center(child: OlfaTag(rm?.status == RematchStatus.pending ? l.rematchPendingTag : l.rematchUsedTag, icon: Icons.hourglass_empty_rounded)),
          ]),
        ),
      ),
    );
  }
}

/// The opening of every conversation: a friendly shield with a smile, saying the
/// chat is protected (sent encrypted, phone number hidden, no screenshots, report
/// and block at any time).
class SecureChatIntro extends StatelessWidget {
  const SecureChatIntro({super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    return Semantics(
      container: true,
      label: '${l.secureChatTitle}. ${l.secureChatBody}',
      child: ExcludeSemantics(
        child: Container(
          margin: const EdgeInsets.fromLTRB(18, 14, 18, 4),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
          decoration: BoxDecoration(color: OlfaColors.white, borderRadius: OlfaRadius.all(20), border: Border.all(color: OlfaColors.gray)),
          child: Column(children: [
            const SizedBox(width: 64, height: 64, child: CustomPaint(painter: _SmileShieldPainter())),
            const SizedBox(height: 10),
            Text(l.secureChatTitle, style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700), textAlign: TextAlign.center),
            const SizedBox(height: 4),
            Text(l.secureChatBody, style: t.caption, textAlign: TextAlign.center),
            const SizedBox(height: 10),
            Wrap(alignment: WrapAlignment.center, spacing: 6, runSpacing: 6, children: [
              for (final (ic, txt) in [(Icons.lock_outline_rounded, l.secureEncrypted), (Icons.phone_disabled_outlined, l.securePhoneHidden), (Icons.no_photography_outlined, l.secureNoScreenshots)])
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(12)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(ic, size: 14, color: OlfaColors.primary), const SizedBox(width: 4), Text(txt, style: t.caption.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w600))]),
                ),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// A black shield with a calm smile (vector, no asset).
class _SmileShieldPainter extends CustomPainter {
  const _SmileShieldPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final shield = Path()
      ..moveTo(w * .5, h * .04)
      ..lineTo(w * .88, h * .18)
      ..cubicTo(w * .88, h * .58, w * .74, h * .82, w * .5, h * .96)
      ..cubicTo(w * .26, h * .82, w * .12, h * .58, w * .12, h * .18)
      ..close();
    canvas.drawPath(shield, Paint()..color = OlfaColors.primary);
    final ink = Paint()
      ..color = OlfaColors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * .055
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(Offset(w * .38, h * .42), w * .035, Paint()..color = OlfaColors.white);
    canvas.drawCircle(Offset(w * .62, h * .42), w * .035, Paint()..color = OlfaColors.white);
    canvas.drawArc(Rect.fromCenter(center: Offset(w * .5, h * .5), width: w * .38, height: h * .3), .35, 2.44, false, ink);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Covers the thread while the screen is recorded or mirrored (iOS).
class _CaptureCover extends StatelessWidget {
  const _CaptureCover();
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return ColoredBox(
      color: OlfaColors.white,
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.visibility_off_outlined, size: 40, color: OlfaColors.primary),
          const SizedBox(height: 10),
          Text(l.recordingHidden, style: context.type.bodyMedium, textAlign: TextAlign.center),
        ]),
      ),
    );
  }
}

/// "Message info": when it was sent, delivered and read (read only when both keep receipts on).
Future<void> showMessageInfo(BuildContext context, ChatMessage m) {
  final l = AppLocalizations.of(context);
  final lang = Localizations.localeOf(context).languageCode;
  String when(DateTime? d) => d == null ? l.notYet : DateFormat.MMMd(lang).add_Hm().format(d);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l.messageInfo, style: sheet.type.h3),
          const SizedBox(height: 12),
          TileGroup(children: [
            OlfaListTile(icon: Icons.check_rounded, title: l.msgSentAt, trailing: Text(when(m.sentAt), style: sheet.type.caption), showChevron: false),
            OlfaListTile(icon: Icons.done_all_rounded, title: l.msgDeliveredAt, trailing: Text(when(m.deliveredAt ?? (m.status == MessageStatus.read ? m.readAt : null)), style: sheet.type.caption), showChevron: false),
            OlfaListTile(icon: Icons.visibility_outlined, title: l.msgReadAt, accent: m.readAt != null, trailing: Text(when(m.readAt), style: sheet.type.caption), showChevron: false),
          ]),
          const SizedBox(height: 10),
          Text(l.readReceiptsNote, style: sheet.type.caption),
        ]),
      ),
    ),
  );
}
