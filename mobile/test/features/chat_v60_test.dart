import 'package:flutter_test/flutter_test.dart';
import 'package:olfa/core/localization/bidi_text.dart';
import 'package:olfa/features/messaging/application/chat_controller.dart';
import 'package:olfa/features/messaging/data/chat_media.dart';
import 'package:olfa/shared/models/models.dart';
import 'package:flutter/widgets.dart' show TextDirection;

ChatMessage _m({String body = 'x', MessageKind kind = MessageKind.text, DateTime? expiresAt}) => ChatMessage(
      id: 'a',
      clientId: 'a',
      conversationId: 'c',
      fromMe: true,
      body: body,
      sentAt: DateTime(2026, 12, 11, 12),
      status: MessageStatus.sent,
      kind: kind,
      expiresAt: expiresAt,
    );

void main() {
  test('limits: 1,500 characters, 4 photos or 4 documents, 25 MB', () {
    expect(kMaxMessageChars, 1500);
    expect(kMaxPhotosPerMessage, 4);
    expect(kMaxDocumentsPerMessage, 4);
    expect(kMaxAttachmentBytes, 25 * 1024 * 1024);
    expect(kDisappearOptions, [60, 120, 300, 3600, 86400, 604800]);
  });

  test('a disappearing message leaves at its time', () {
    final now = DateTime(2026, 12, 11, 12, 0, 30);
    expect(_m(expiresAt: DateTime(2026, 12, 11, 12, 1)).isExpired(now), isFalse);
    expect(_m(expiresAt: DateTime(2026, 12, 11, 12)).isExpired(now), isTrue);
    expect(_m().isExpired(now), isFalse, reason: 'no timer: never expires');
  });

  test('timer notices set the chat timer for both people', () {
    expect(disappearOf(_m(body: 'disappear:300', kind: MessageKind.system)), 300);
    expect(disappearOf(_m(body: 'disappear:0', kind: MessageKind.system)), 0);
    expect(disappearOf(_m(body: 'disappear:300')), isNull, reason: 'only a system notice changes it');
  });

  test('each message follows its own language, not the app', () {
    expect(firstStrongDirection('السلام عليكم'), TextDirection.rtl);
    expect(firstStrongDirection('Hello سارة'), TextDirection.ltr);
    expect(firstStrongDirection('😊 123 مرحبا'), TextDirection.rtl, reason: 'emoji and digits are skipped');
    expect(firstStrongDirection('123'), isNull);
  });

  test('documents: allowed types and sizes on the bubble', () {
    expect(kDocumentTypes.keys, containsAll(['pdf', 'docx', 'xlsx', 'pptx', 'txt']));
    expect(kDocumentTypes.keys, isNot(contains('exe')));
    expect(fileSizeLabel(1258291), '1.2 MB');
    expect(fileSizeLabel(245760), '240 KB');
    const docs = OutgoingMedia.documents([PreparedDocument(path: '/tmp/a.pdf', name: 'a.pdf', mime: 'application/pdf', bytes: [1])]);
    expect(docs.isDocuments, isTrue);
    expect(docs.isVoice, isFalse);
  });
}
