import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Size of message text in conversations.
enum ChatTextSize { small, normal, large }

extension ChatTextSizeScale on ChatTextSize {
  /// Multiplier applied to the bubble and composer text (on top of the
  /// system text size, never instead of it).
  double get scale => switch (this) { ChatTextSize.small => 0.9, ChatTextSize.normal => 1.0, ChatTextSize.large => 1.15 };
}

/// Personal chat preferences that only change how this device shows and
/// sends messages. Anything others can see (read receipts, online status)
/// lives in the server-side privacy settings instead.
class ChatPrefs {
  const ChatPrefs({this.enterToSend = false, this.textSize = ChatTextSize.normal, this.showPreviews = true});

  /// The keyboard's return key sends instead of starting a new line.
  final bool enterToSend;
  final ChatTextSize textSize;

  /// Show the last message text in the conversations list (off → "New message").
  final bool showPreviews;

  ChatPrefs copyWith({bool? enterToSend, ChatTextSize? textSize, bool? showPreviews}) =>
      ChatPrefs(enterToSend: enterToSend ?? this.enterToSend, textSize: textSize ?? this.textSize, showPreviews: showPreviews ?? this.showPreviews);

  Map<String, Object> toJson() => {'enter': enterToSend, 'size': textSize.name, 'previews': showPreviews};

  factory ChatPrefs.fromJson(Map<String, dynamic> j) => ChatPrefs(
        enterToSend: j['enter'] as bool? ?? false,
        textSize: ChatTextSize.values.where((s) => s.name == j['size']).firstOrNull ?? ChatTextSize.normal,
        showPreviews: j['previews'] as bool? ?? true,
      );
}

/// Remembered on the device (secure storage, like the language and sounds).
class ChatPrefsController extends Notifier<ChatPrefs> {
  static const _key = 'olfa.chatPrefs';
  static const _store = FlutterSecureStorage();

  @override
  ChatPrefs build() {
    _store.read(key: _key).then((v) {
      if (v == null) return;
      try {
        state = ChatPrefs.fromJson(jsonDecode(v) as Map<String, dynamic>);
      } catch (_) {
        // a damaged value falls back to the defaults
      }
    }).catchError((_) {});
    return const ChatPrefs();
  }

  void update(ChatPrefs next) {
    state = next;
    _store.write(key: _key, value: jsonEncode(next.toJson())).catchError((_) {});
  }
}

final chatPrefsProvider = NotifierProvider<ChatPrefsController, ChatPrefs>(ChatPrefsController.new);
