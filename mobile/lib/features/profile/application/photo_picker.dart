import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../shared/models/models.dart' show kMaxVideoSeconds;

typedef PickedPhoto = ({Uint8List bytes, String mimeType});

/// Picks a profile photo or video.
/// Photos: high resolution (≤ 3072 px, JPEG 92 %) — the server makes the
/// 2048 / 1080 / 320 px variants. Videos: the system picker / camera trims to
/// 15 s where it can (iOS editor, Android camera); the server trims again to
/// the first 15 s and re-encodes for every phone, so a longer clip is never kept.
class PhotoPicker {
  final _picker = ImagePicker();

  Future<PickedPhoto?> pick() async {
    final x = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 3072, maxHeight: 3072, imageQuality: 92, requestFullMetadata: false);
    if (x == null) return null;
    final bytes = await x.readAsBytes();
    final name = x.name.toLowerCase();
    final mime = x.mimeType ??
        (name.endsWith('.png')
            ? 'image/png'
            : name.endsWith('.webp')
                ? 'image/webp'
                : name.endsWith('.heic')
                    ? 'image/heic'
                    : 'image/jpeg');
    return (bytes: bytes, mimeType: mime);
  }

  /// A short video of the member (gallery or camera), ≤ 15 s.
  Future<PickedPhoto?> pickVideo({bool camera = false}) async {
    final x = await _picker.pickVideo(
      source: camera ? ImageSource.camera : ImageSource.gallery,
      maxDuration: const Duration(seconds: kMaxVideoSeconds),
      preferredCameraDevice: CameraDevice.front,
    );
    if (x == null) return null;
    final bytes = await x.readAsBytes();
    final name = x.name.toLowerCase();
    final mime = x.mimeType ??
        (name.endsWith('.mov')
            ? 'video/quicktime'
            : name.endsWith('.webm')
                ? 'video/webm'
                : name.endsWith('.3gp')
                    ? 'video/3gpp'
                    : 'video/mp4');
    return (bytes: bytes, mimeType: mime);
  }
}

final photoPickerProvider = Provider<PhotoPicker>((_) => PhotoPicker());
