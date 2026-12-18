import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Settings › Media & data, remembered on this device:
/// - [autoplay]: profile videos play by themselves (muted, looping). Off: the
///   poster shows with a play button; a tap plays it.
/// - [dataSaver]: the lighter 720p video everywhere (not only in Discover),
///   and fewer photos fetched ahead.
class MediaPrefs {
  const MediaPrefs({this.autoplay = true, this.dataSaver = false});
  final bool autoplay;
  final bool dataSaver;
  MediaPrefs copyWith({bool? autoplay, bool? dataSaver}) => MediaPrefs(autoplay: autoplay ?? this.autoplay, dataSaver: dataSaver ?? this.dataSaver);
}

class MediaPrefsController extends Notifier<MediaPrefs> {
  static const _store = FlutterSecureStorage();
  static const _kAuto = 'olfa.media.autoplay';
  static const _kSaver = 'olfa.media.dataSaver';

  @override
  MediaPrefs build() {
    Future.wait([_store.read(key: _kAuto), _store.read(key: _kSaver)]).then((v) {
      state = MediaPrefs(autoplay: v[0] != 'off', dataSaver: v[1] == 'on');
    }).catchError((_) {});
    return const MediaPrefs();
  }

  void setAutoplay(bool on) {
    state = state.copyWith(autoplay: on);
    _store.write(key: _kAuto, value: on ? 'on' : 'off').catchError((_) {});
  }

  void setDataSaver(bool on) {
    state = state.copyWith(dataSaver: on);
    _store.write(key: _kSaver, value: on ? 'on' : 'off').catchError((_) {});
  }
}

final mediaPrefsProvider = NotifierProvider<MediaPrefsController, MediaPrefs>(MediaPrefsController.new);
