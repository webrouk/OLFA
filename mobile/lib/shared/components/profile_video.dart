import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../core/localization/generated/app_localizations.dart';
import '../../core/media/media_prefs.dart';
import '../../core/theme/olfa_colors.dart';
import '../../core/widgets/olfa_widgets.dart';

/// A profile video (≤ 15 s, H.264/AAC MP4 re-encoded by the server).
///
/// Shows the poster frame at once, then plays by itself — muted and looping —
/// while [active] (the card on top, the app in front). Off screen, under the
/// next card or with the app in the background it pauses and keeps nothing
/// running. A failed load simply stays on the poster. With autoplay off
/// (Settings › Media & data) the poster shows a play button; a tap plays it.
class ProfileVideo extends ConsumerStatefulWidget {
  const ProfileVideo({super.key, required this.url, this.posterUrl, this.active = true, this.muted = true});
  final String url;
  final String? posterUrl;
  final bool active;
  final bool muted;

  @override
  ConsumerState<ProfileVideo> createState() => _ProfileVideoState();
}

class _ProfileVideoState extends ConsumerState<ProfileVideo> with WidgetsBindingObserver {
  VideoPlayerController? _c;
  bool _ready = false;
  bool _foreground = true;
  bool _tapped = false; // autoplay off: the member pressed play

  bool get _auto => ref.read(mediaPrefsProvider).autoplay || _tapped;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.active && _auto) _load();
  }

  Future<void> _load() async {
    if (_c != null) return;
    final c = VideoPlayerController.networkUrl(
      Uri.parse(widget.url),
      // never interrupts the member's music or a call
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    _c = c;
    try {
      await c.initialize();
      await c.setLooping(true);
      await c.setVolume(widget.muted ? 0 : 1);
      if (!mounted || _c != c) return;
      setState(() => _ready = true);
      _sync();
    } catch (_) {
      // stays on the poster
    }
  }

  void _sync() {
    final c = _c;
    if (c == null || !_ready) return;
    if (widget.active && _foreground && _auto) {
      if (!c.value.isPlaying) c.play();
    } else if (c.value.isPlaying) {
      c.pause();
    }
  }

  @override
  void didUpdateWidget(ProfileVideo old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) {
      _dispose();
      _tapped = false;
      if (widget.active && _auto) _load();
      return;
    }
    if (!widget.active) _tapped = false;
    if (widget.active && _auto && _c == null) _load();
    if (old.muted != widget.muted) _c?.setVolume(widget.muted ? 0 : 1);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _dispose() {
    final c = _c;
    _c = null;
    _ready = false;
    c?.dispose();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dispose();
    super.dispose();
  }

  void _play() {
    setState(() => _tapped = true);
    _c == null ? _load() : _sync();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final auto = ref.watch(mediaPrefsProvider.select((m) => m.autoplay));
    ref.listen(mediaPrefsProvider.select((m) => m.autoplay), (_, on) {
      if (on && widget.active) {
        _c == null ? _load() : _sync();
      } else {
        _sync();
      }
    });
    return Stack(fit: StackFit.expand, children: [
      OlfaImage(url: widget.posterUrl),
      if (c != null && _ready)
        // fills the card like the photos (cover), keeping the video's shape
        FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c)),
        ),
      if (!auto && !_tapped && widget.active)
        Center(
          child: Semantics(
            button: true,
            label: AppLocalizations.of(context).playVideo,
            child: GestureDetector(
              onTap: _play,
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(color: OlfaColors.black.withValues(alpha: 0.45), shape: BoxShape.circle),
                child: const Icon(Icons.play_arrow_rounded, color: OlfaColors.white, size: 38),
              ),
            ),
          ),
        ),
    ]);
  }
}
