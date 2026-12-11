import { test } from 'node:test';
import assert from 'node:assert/strict';
import { charCount, DISAPPEAR_OPTIONS, isAllowedFile, MAX_MESSAGE_CHARS, safeFileName, sniffDocument } from '../../src/domain/chat-files';
import { previewText, syncTopicsOf } from '../../src/domain/push-preview';

const PDF = 'application/pdf';
const DOCX = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';

test('limits: 1,500 characters; timers 1 min … 1 week', () => {
  assert.equal(MAX_MESSAGE_CHARS, 1500);
  assert.deepEqual([...DISAPPEAR_OPTIONS], [60, 120, 300, 3600, 86_400, 604_800]);
  assert.equal(charCount('مرحبا'), 5);
  assert.equal(charCount('👨‍👩‍👧 hi'), 4, 'a family emoji is one character, as in the app');
  assert.equal(charCount('é'.normalize('NFD')), 1);
  assert.equal(charCount('x'.repeat(1500)), 1500);
});

test('file names: no folders, no control or bidi tricks, extension follows the real type', () => {
  assert.equal(safeFileName('../../etc/report.pdf', PDF), 'report.pdf');
  assert.equal(safeFileName('C:\\\\Users\\\\me\\\\CV.PDF', PDF), 'CV.pdf');
  // a right-to-left override that would show "fdp.exe" as "exe.pdf"
  assert.equal(safeFileName('invoice\u202Efdp.exe', PDF), 'invoicefdp.pdf');
  assert.equal(safeFileName('عقد الزواج.docx', DOCX), 'عقد الزواج.docx');
  assert.equal(safeFileName('', PDF), 'document.pdf');
  assert.ok([...safeFileName('a'.repeat(400) + '.pdf', PDF)].length <= 120);
  assert.ok(isAllowedFile('x.pdf', PDF));
  assert.ok(!isAllowedFile('x.exe', PDF));
  assert.ok(!isAllowedFile('x.pdf', 'application/x-msdownload'));
});

test('documents are checked by their bytes, not their declared type', () => {
  assert.ok(sniffDocument(Buffer.from('%PDF-1.7\n…'), PDF));
  assert.ok(!sniffDocument(Buffer.from('MZ\x90\x00 not a pdf'), PDF));
  const ole = Buffer.concat([Buffer.from([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]), Buffer.alloc(64)]);
  assert.ok(sniffDocument(ole, 'application/msword'));
  const ooxml = Buffer.concat([Buffer.from([0x50, 0x4b, 0x03, 0x04]), Buffer.from('....[Content_Types].xml....word/document.xml')]);
  assert.ok(sniffDocument(ooxml, DOCX));
  const macro = Buffer.concat([ooxml, Buffer.from('word/vbaProject.bin')]);
  assert.ok(!sniffDocument(macro, DOCX), 'macro-enabled documents are refused');
  assert.ok(sniffDocument(Buffer.from('مرحبا, hello\n'), 'text/plain'));
  assert.ok(!sniffDocument(Buffer.from([0x68, 0x00, 0x69]), 'text/plain'));
  assert.ok(!sniffDocument(Buffer.from([0xff, 0xfe, 0xfd]), 'text/csv'));
});

test('push previews: first 120 characters, or the kind of attachment', () => {
  assert.equal(previewText('push.new_message', '  hello   there ', 'en'), 'hello there');
  assert.equal(previewText('push.new_photo', '', 'ar'), '📷 صورة');
  assert.equal(previewText('push.new_file', 'the contract', 'en'), '📄 Document · the contract');
  const long = previewText('push.new_message', 'ي'.repeat(300), 'ar');
  assert.equal([...long].length, 120);
  assert.ok(long.endsWith('…'));
});

test('live updates: each notification refreshes the right part of the app', () => {
  assert.deepEqual(syncTopicsOf('NEW_LIKE'), ['notifications', 'likes']);
  assert.deepEqual(syncTopicsOf('NEW_MATCH'), ['notifications', 'matches', 'conversations']);
  assert.deepEqual(syncTopicsOf('SUBSCRIPTION'), ['notifications', 'plan']);
  assert.deepEqual(syncTopicsOf('SYSTEM'), ['notifications']);
});
