import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/failure.dart';
import '../../../shared/models/models.dart';
import '../data/messaging_repository_impl.dart';
import '../data/outbox.dart';
import '../domain/thread_order.dart';
import '../domain/messaging_repository.dart';

class ChatState {
  const ChatState({this.messages = const [], this.hasMore = true, this.loadingMore = false, this.peerTyping = false, this.disappearSeconds = 0});
  final List<ChatMessage> messages; // oldest → newest
  final bool hasMore;
  final bool loadingMore;
  final bool peerTyping;

  /// Disappearing messages in this chat (0 = off).
  final int disappearSeconds;

  ChatState copyWith({List<ChatMessage>? messages, bool? hasMore, bool? loadingMore, bool? peerTyping, int? disappearSeconds}) => ChatState(
        messages: messages ?? this.messages,
        hasMore: hasMore ?? this.hasMore,
        loadingMore: loadingMore ?? this.loadingMore,
        peerTyping: peerTyping ?? this.peerTyping,
        disappearSeconds: disappearSeconds ?? this.disappearSeconds,
      );
}

/// The timer a "disappearing messages" notice sets ("disappear:300" → 300; 0 = off).
int? disappearOf(ChatMessage m) {
  if (m.kind != MessageKind.system || !m.body.startsWith('disappear:')) return null;
  return int.tryParse(m.body.substring('disappear:'.length));
}

/// RFC 4122 v4 UUID — the server's idempotency key for messages.
String newClientId() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// One open conversation. Auto-disposed when the chat screen closes, so every
/// open re-reads the server, marks the thread read and stops "typing…".
///
/// Ordering: the thread is kept sorted by the server position of each message
/// (`seq`), with messages still on the phone after them ([mergeThread]); the same
/// message never shows twice. Sync: a jump in positions (a missed event) or a
/// reconnect fetches exactly what is missing (`afterSeq`). Sending goes through the
/// persistent [Outbox], so offline messages wait on the phone and go out by themselves.
class ChatController extends AutoDisposeFamilyAsyncNotifier<ChatState, String> {
  StreamSubscription<dynamic>? _sub;
  StreamSubscription<OutboxResult>? _outSub;
  Timer? _readDebounce;
  Timer? _peerTypingOff;
  Timer? _expiry; // the next disappearing message to hide
  bool _catchingUp = false;
  int? _peerRead;
  int? _peerDelivered;

  /// Captured in [build]: `ref` can't be used from dispose callbacks.
  late MessagingRepository _repo;
  late Outbox _outbox;

  void _set(List<ChatMessage> messages, {bool? hasMore, bool? loadingMore, bool? peerTyping, int? disappearSeconds}) {
    final cur = state.valueOrNull;
    if (cur == null) return;
    final now = DateTime.now();
    state = AsyncData(cur.copyWith(
      // a disappearing message leaves both phones at its time (the server deletes it within a minute)
      messages: applyPeerPositions([for (final m in messages) if (!m.isExpired(now)) m], deliveredUpTo: _peerDelivered, readUpTo: _peerRead),
      hasMore: hasMore,
      loadingMore: loadingMore,
      peerTyping: peerTyping,
      disappearSeconds: disappearSeconds,
    ));
    _armExpiry();
  }

  /// One timer for the soonest deadline in the thread: at that second the message goes.
  void _armExpiry() {
    _expiry?.cancel();
    final next = state.valueOrNull?.messages.map((m) => m.expiresAt).whereType<DateTime>().fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
    if (next == null) return;
    final wait = next.difference(DateTime.now());
    _expiry = Timer(wait.isNegative ? Duration.zero : wait + const Duration(milliseconds: 50), () {
      final s = state.valueOrNull;
      if (s != null) _set(s.messages);
    });
  }

  /// Turns disappearing messages on (seconds) or off (0); both people see a notice.
  Future<Failure?> setDisappearing(int seconds) async {
    final s = state.valueOrNull;
    if (s == null) return null;
    final before = s.disappearSeconds;
    state = AsyncData(s.copyWith(disappearSeconds: seconds)); // shown at once
    try {
      await _repo.setDisappearing(arg, seconds);
      return null;
    } on Failure catch (e) {
      final now = state.valueOrNull;
      if (now != null) state = AsyncData(now.copyWith(disappearSeconds: before));
      return e;
    }
  }

  @override
  Future<ChatState> build(String conversationId) async {
    final repo = _repo = ref.watch(messagingRepositoryProvider);
    final outbox = _outbox = ref.watch(outboxProvider);
    _sub = repo.events().where((e) => e.conversationId == conversationId || e.reconnected).listen(_onEvent);
    _outSub = outbox.results.where((r) => r.entry.conversationId == conversationId).listen(_onOutbox);
    // this thread is on screen: its new messages are read, not "unread" in the list
    final open = ref.read(openConversationProvider.notifier);
    Future.microtask(() => open.state = conversationId);
    ref.onDispose(() {
      _sub?.cancel();
      _outSub?.cancel();
      _readDebounce?.cancel();
      _peerTypingOff?.cancel();
      _expiry?.cancel();
      _stopTyping();
      Future.microtask(() {
        if (open.mounted && open.state == conversationId) open.state = null;
      });
    });
    final page = await repo.page(conversationId);
    _peerDelivered = page.peerDeliveredSeq;
    _peerRead = page.peerReadSeq;
    unawaited(repo.markRead(conversationId)); // opening the thread reads it
    await outbox.ready;
    final waiting = [
      for (final e in outbox.pendingFor(conversationId)) e.toBubble(status: e.failedCode != null ? MessageStatus.failed : MessageStatus.queued),
    ];
    Future.microtask(_armExpiry);
    return ChatState(
      messages: applyPeerPositions(mergeThread(page.items, waiting), deliveredUpTo: _peerDelivered, readUpTo: _peerRead),
      hasMore: page.hasMore,
      disappearSeconds: page.disappearSeconds,
    );
  }

  void _onEvent(ChatEvent e) {
    final s = state.valueOrNull;
    if (s == null) return;
    if (e.reconnected) {
      unawaited(_catchUp());
      return;
    }
    if (e.typing != null) {
      _peerTypingOff?.cancel();
      // If the "stopped typing" event is lost, the indicator still clears.
      if (e.typing!) _peerTypingOff = Timer(const Duration(seconds: 8), () => _setPeerTyping(false));
      _setPeerTyping(e.typing!);
    }
    if (e.readUpTo != null || e.deliveredUpTo != null) {
      if (e.readUpTo != null) _peerRead = e.readUpTo! > (_peerRead ?? 0) ? e.readUpTo : _peerRead;
      if (e.deliveredUpTo != null) _peerDelivered = e.deliveredUpTo! > (_peerDelivered ?? 0) ? e.deliveredUpTo : _peerDelivered;
      _set(s.messages);
    }
    if (e.readClientId != null) {
      // older servers: "read" without a position = everything I sent so far
      _set([
        for (final m in s.messages)
          (m.fromMe && !m.isPending && (e.readClientId == '*' || m.clientId == e.readClientId)) ? m.copyWith(status: MessageStatus.read) : m,
      ]);
    }
    final msg = e.message;
    if (msg != null) {
      final last = lastSeqOf(s.messages);
      // a jump means an event was missed: fetch exactly what is missing first
      if (msg.seq != null && last > 0 && msg.seq! > last + 1) {
        unawaited(_catchUp());
      }
      _peerTypingOff?.cancel();
      // a timer notice from either person changes this chat's timer for both
      _set(mergeThread(s.messages, [msg]), peerTyping: msg.fromMe ? s.peerTyping : false, disappearSeconds: disappearOf(msg));
      // A message arriving while the chat is open is read straight away.
      if (!msg.fromMe) _scheduleRead();
    }
  }

  void _onOutbox(OutboxResult r) {
    final s = state.valueOrNull;
    if (s == null) return;
    if (r.saved != null) {
      _set(mergeThread(s.messages, [r.saved!]));
      if (r.saved!.kind == MessageKind.voice) ref.invalidate(voiceQuotaProvider(arg));
    } else if (r.removed) {
      _set(s.messages.where((m) => m.clientId != r.entry.clientId).toList());
    } else if (r.queued) {
      _set([for (final m in s.messages) m.clientId == r.entry.clientId && m.isPending ? m.copyWith(status: MessageStatus.queued) : m]);
    } else if (r.failure != null) {
      _set([for (final m in s.messages) m.clientId == r.entry.clientId ? m.copyWith(status: MessageStatus.failed) : m]);
    }
  }

  /// Fetches everything after the last known position (after a reconnect or a gap).
  Future<void> _catchUp() async {
    if (_catchingUp) return;
    _catchingUp = true;
    try {
      var after = lastSeqOf(state.valueOrNull?.messages ?? const []);
      while (true) {
        final p = await _repo.page(arg, afterSeq: after);
        if (p.peerDeliveredSeq != null) _peerDelivered = p.peerDeliveredSeq;
        if (p.peerReadSeq != null) _peerRead = p.peerReadSeq;
        final cur = state.valueOrNull;
        if (cur == null) return;
        _set(mergeThread(cur.messages, p.items));
        final next = lastSeqOf(p.items);
        if (!p.hasMore || next <= after) break;
        after = next;
      }
      if ((state.valueOrNull?.messages ?? const []).any((m) => !m.fromMe)) _scheduleRead();
    } on Failure {
      // offline again: the next reconnect retries
    } finally {
      _catchingUp = false;
    }
  }

  void _setPeerTyping(bool on) {
    final s = state.valueOrNull;
    if (s != null && s.peerTyping != on) state = AsyncData(s.copyWith(peerTyping: on));
  }

  void _scheduleRead() {
    _readDebounce?.cancel();
    _readDebounce = Timer(const Duration(milliseconds: 600), () => _repo.markRead(arg));
  }

  /// Older messages when scrolling up (pages of 30, never the whole history).
  Future<void> loadOlder() async {
    final s = state.valueOrNull;
    if (s == null || !s.hasMore || s.loadingMore || s.messages.isEmpty) return;
    state = AsyncData(s.copyWith(loadingMore: true));
    try {
      final first = s.messages.firstWhere((m) => m.seq != null, orElse: () => s.messages.first);
      final page = await _repo.page(arg, beforeSeq: first.seq, before: first.seq == null ? first.sentAt : null);
      final cur = state.valueOrNull!;
      _set(mergeThread(page.items, cur.messages), hasMore: page.hasMore, loadingMore: false);
    } on Failure {
      state = AsyncData(state.valueOrNull!.copyWith(loadingMore: false));
    }
  }

  /// Keeps memory flat in long threads: once the person is back at the newest
  /// messages, only the latest [keep] stay loaded (older pages load again on scroll).
  void trimToRecent({int keep = 150, int above = 300}) {
    final s = state.valueOrNull;
    if (s == null || s.loadingMore || s.messages.length <= above) return;
    state = AsyncData(s.copyWith(messages: s.messages.sublist(s.messages.length - keep), hasMore: true));
  }

  Timer? _typingOff;
  bool _typing = false;

  /// Called on every keystroke: tells the other person "typing…" and stops
  /// after 3 s without input (or when the field is cleared / sent).
  void onInput(String text) {
    final repo = _repo;
    if (text.trim().isEmpty) return _stopTyping();
    if (!_typing) {
      _typing = true;
      repo.setTyping(arg, true);
    }
    _typingOff?.cancel();
    _typingOff = Timer(const Duration(seconds: 3), _stopTyping);
  }

  void _stopTyping() {
    _typingOff?.cancel();
    if (_typing) _repo.setTyping(arg, false);
    _typing = false;
  }

  /// Optimistic send through the persistent outbox (idempotency key = clientId).
  /// Offline → the bubble shows "waiting for network" and goes out by itself.
  /// Returns the failure (e.g. voice-note quota) so the screen can explain it;
  /// a [NetworkFailure] only means "queued".
  Future<Failure?> send(String body, {String? retryClientId, OutgoingMedia? media, MessageQuote? replyTo, ChatShare? share}) async {
    if (retryClientId != null) {
      final s = state.valueOrNull;
      if (s != null) _set([for (final m in s.messages) m.clientId == retryClientId ? m.copyWith(status: MessageStatus.sending) : m]);
      await _outbox.retry(retryClientId);
      return null;
    }
    final text = body.trim();
    final s = state.valueOrNull;
    if (s == null || (text.isEmpty && media == null && share == null)) return null;
    _stopTyping();
    final entry = OutboxEntry(
      clientId: newClientId(),
      conversationId: arg,
      body: share == null ? text : '',
      createdAt: DateTime.now(),
      share: share,
      photos: media == null || media.isVoice ? const [] : [for (final f in media.files) (path: f.path, width: f.width, height: f.height)],
      documents: media == null ? const [] : [for (final d in media.documents) (path: d.path, name: d.name, mime: d.mime, bytes: d.bytes.length)],
      voice: media?.voice == null ? null : (path: media!.voice!.path, durationMs: media.voice!.durationMs, waveform: media.voice!.waveform),
      // only a message the server already has can be quoted
      replyTo: replyTo != null && !replyTo.id.startsWith('local-') ? replyTo : null,
    );
    _set(mergeThread(s.messages, [entry.toBubble(status: ref.read(connectionProvider) ? MessageStatus.sending : MessageStatus.queued)]));
    // Leaving the chat mid-send must not drop the result: the outbox keeps it either way.
    final keep = ref.keepAlive();
    try {
      await _outbox.send(entry);
      return null;
    } on NetworkFailure catch (e) {
      return e; // queued: sent automatically when the connection returns
    } on Failure catch (e) {
      return e;
    } finally {
      keep.close();
    }
  }

  /// Removes a message that is still on the phone (failed or waiting).
  Future<void> discard(String clientId) => _outbox.discard(clientId);
}

final chatControllerProvider = AsyncNotifierProvider.autoDispose.family<ChatController, ChatState, String>(ChatController.new);

/// The message being answered in a conversation (the composer shows it quoted).
final replyTargetProvider = StateProvider.autoDispose.family<MessageQuote?, String>((ref, id) => null);

/// A message as a quote (what the reply shows of it).
MessageQuote quoteOf(ChatMessage m) => MessageQuote(id: m.id, fromMe: m.fromMe, kind: m.kind, body: m.body.length > 160 ? m.body.substring(0, 160) : m.body);

/// Voice notes left in a conversation (Free 15 · Premium unlimited).
final voiceQuotaProvider = FutureProvider.autoDispose.family<({int limit, int? remaining}), String>(
  (ref, id) => ref.watch(messagingRepositoryProvider).voiceQuota(id),
);

/// Instant search results for the Messages page (debounced by the field).
final chatSearchProvider = FutureProvider.autoDispose.family<ChatSearchResult, String>((ref, q) async {
  if (q.trim().length < 2) return ChatSearchResult.empty;
  return ref.watch(messagingRepositoryProvider).search(q.trim());
});


/// The compatibility questionnaire of one chat. Stays in step with the other
/// person through realtime events; answering never reloads the conversation.
class CompatController extends AutoDisposeFamilyAsyncNotifier<CompatState, String> {
  late MessagingRepository _repo;

  @override
  Future<CompatState> build(String conversationId) async {
    _repo = ref.watch(messagingRepositoryProvider);
    final sub = _repo.events().where((e) => e.conversationId == conversationId && (e.compatChangedFlag || e.message?.kind == MessageKind.compat)).listen((_) => _refresh());
    ref.onDispose(sub.cancel);
    return _repo.compat(conversationId);
  }

  Future<void> _refresh() async {
    try {
      state = AsyncData(await _repo.compat(arg));
    } catch (_) {
      // keep what is shown; the next event or open retries
    }
  }

  Future<void> start() async {
    state = AsyncData(await _repo.startCompat(arg));
  }

  /// Optimistic: the choice shows at once; reverted if the server refuses it.
  Future<void> answer(String questionId, String optionKey) async {
    final cur = state.valueOrNull;
    if (cur == null) return;
    final wasNew = cur.questions.any((q) => q.id == questionId && q.answer == null);
    state = AsyncData(cur.copyWithAnswers(
      myAnswered: cur.myAnswered + (wasNew ? 1 : 0),
      questions: [for (final q in cur.questions) q.id == questionId ? q.answered(optionKey) : q],
    ));
    try {
      state = AsyncData(await _repo.answerCompat(arg, {questionId: optionKey}));
    } catch (_) {
      state = AsyncData(cur);
      rethrow;
    }
  }
}

final compatControllerProvider = AsyncNotifierProvider.autoDispose.family<CompatController, CompatState, String>(CompatController.new);
