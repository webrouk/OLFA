import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../../shared/models/models.dart';

/// Up to 4 photos (or 4 documents) per message.
const kMaxPhotosPerMessage = 4;
const kMaxDocumentsPerMessage = 4;

/// Photos and documents up to 25 MB each (the server enforces the same).
const kMaxAttachmentBytes = 25 * 1024 * 1024;

/// Voice notes stop on their own at one minute.
const kMaxVoice = Duration(seconds: 60);

/// Picks up to [max] photos and sends them at their ORIGINAL size: the pixels
/// are kept (no downscaling), only the metadata — EXIF, GPS position — is
/// removed on the device (a near-lossless re-save, quality 95). The server
/// re-checks that nothing survives and makes a light preview for the bubble;
/// the original opens full screen.
Future<List<PreparedPhoto>> pickChatPhotos({int max = kMaxPhotosPerMessage, bool camera = false}) async {
  final picker = ImagePicker();
  final picked = camera
      ? [if (await picker.pickImage(source: ImageSource.camera, requestFullMetadata: false) case final x?) x]
      : await picker.pickMultiImage(limit: max, requestFullMetadata: false);
  return Future.wait([for (final x in picked.take(max)) compressChatPhoto(x.path)]); // prepared in parallel
}

Future<PreparedPhoto> compressChatPhoto(String path) async {
  // the original size, read from the header only (no full decode of a 48 MP photo)
  final (w0, h0) = await _encodedSize(await File(path).readAsBytes());
  final long = math.max(w0, h0);
  final dir = await getTemporaryDirectory();
  final target = '${dir.path}/olfa_${DateTime.now().microsecondsSinceEpoch}.jpg';
  final file = await FlutterImageCompress.compressAndGetFile(
    path,
    target,
    minWidth: long,
    minHeight: long, // the long side either way (rotated photos too): never scaled down
    quality: 95,
    keepExif: false, // GPS position and camera data stay on the phone
    format: CompressFormat.jpeg, // HEIC → JPEG so every phone can open it
  );
  final bytes = await File(file?.path ?? path).readAsBytes();
  if (bytes.length > kMaxAttachmentBytes) throw const FileTooLargeException();
  final (w, h) = await _encodedSize(bytes);
  return PreparedPhoto(path: file?.path ?? path, bytes: bytes, width: w, height: h);
}

Future<(int, int)> _encodedSize(List<int> bytes) async {
  final buf = await ui.ImmutableBuffer.fromUint8List(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
  final d = await ui.ImageDescriptor.encoded(buf);
  final size = (d.width, d.height);
  d.dispose();
  buf.dispose();
  return size;
}

/// A photo or document over 25 MB.
class FileTooLargeException implements Exception {
  const FileTooLargeException();
}

/// Document types that can be sent: nothing executable, no archives.
const kDocumentTypes = <String, String>{
  'pdf': 'application/pdf',
  'doc': 'application/msword',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'txt': 'text/plain',
  'csv': 'text/csv',
};

/// Picks up to [max] documents (PDF, Word, Excel, PowerPoint, text), ≤ 25 MB each.
/// Larger files are left out and reported through [onTooLarge].
Future<List<PreparedDocument>> pickChatDocuments({int max = kMaxDocumentsPerMessage, void Function(String name)? onTooLarge}) async {
  final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: kDocumentTypes.keys.toList(), allowMultiple: max > 1, withData: false);
  if (r == null) return const [];
  final out = <PreparedDocument>[];
  for (final f in r.files.take(max)) {
    final path = f.path;
    final ext = (f.extension ?? '').toLowerCase();
    final mime = kDocumentTypes[ext];
    if (path == null || mime == null) continue;
    if (f.size > kMaxAttachmentBytes) {
      onTooLarge?.call(f.name);
      continue;
    }
    out.add(PreparedDocument(path: path, name: f.name, mime: mime, bytes: await File(path).readAsBytes()));
  }
  return out;
}

/// "2.4 MB" / "830 KB" for the document bubble.
String fileSizeLabel(int? bytes) {
  if (bytes == null || bytes <= 0) return '';
  if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  return '${(bytes / 1024).ceil()} KB';
}

/// Records a voice note: AAC-LC, 48 kHz mono, 96 kbps (clear speech at a
/// small size), noise suppression and echo cancellation on, auto-stop at 60 s.
/// Collects a 48-bar waveform from the input level.
class VoiceRecorder {
  final _rec = AudioRecorder();
  final _levels = <double>[];
  StreamSubscription<Amplitude>? _amp;
  Timer? _limit;
  DateTime? _started;
  String? _path;
  final _elapsed = StreamController<Duration>.broadcast();
  void Function()? onAutoStop;

  Stream<Duration> get elapsed => _elapsed.stream;
  bool get isRecording => _started != null;

  Future<bool> hasPermission() => _rec.hasPermission();

  Future<bool> start() async {
    if (!await _rec.hasPermission()) return false;
    final dir = await getTemporaryDirectory();
    _path = '${dir.path}/olfa_voice_${DateTime.now().microsecondsSinceEpoch}.m4a';
    _levels.clear();
    await _rec.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        sampleRate: 48000,
        bitRate: 96000,
        numChannels: 1,
        noiseSuppress: true,
        echoCancel: true,
        autoGain: true,
      ),
      path: _path!,
    );
    _started = DateTime.now();
    _amp = _rec.onAmplitudeChanged(const Duration(milliseconds: 100)).listen((a) {
      // dBFS (-60..0) → 0..1
      _levels.add(((a.current + 60) / 60).clamp(0.0, 1.0).toDouble());
      _elapsed.add(DateTime.now().difference(_started!));
    });
    _limit = Timer(kMaxVoice, () => onAutoStop?.call());
    return true;
  }

  /// Finishes the note; null if it was shorter than half a second.
  Future<VoiceClip?> stop() async {
    final started = _started;
    _limit?.cancel();
    await _amp?.cancel();
    final path = await _rec.stop();
    _started = null;
    if (path == null || started == null) return null;
    final ms = math.min(DateTime.now().difference(started).inMilliseconds, kMaxVoice.inMilliseconds);
    if (ms < 500) return null;
    final bytes = await File(path).readAsBytes();
    return VoiceClip(path: path, bytes: bytes, durationMs: ms, waveform: waveformOf(_levels));
  }

  Future<void> cancel() async {
    _limit?.cancel();
    await _amp?.cancel();
    await _rec.cancel();
    _started = null;
  }

  Future<void> dispose() async {
    await cancel();
    await _elapsed.close();
    _rec.dispose();
  }
}

/// Resamples input levels to [bars] peaks in 0..100 (shown in the bubble).
List<int> waveformOf(List<double> levels, {int bars = 48}) {
  if (levels.isEmpty) return List.filled(bars, 8);
  return List.generate(bars, (i) {
    final a = (i * levels.length / bars).floor();
    final b = math.max(a + 1, ((i + 1) * levels.length / bars).floor());
    final peak = levels.sublist(a, math.min(b, levels.length)).fold<double>(0, math.max);
    return (8 + peak * 92).round().clamp(0, 100);
  });
}
