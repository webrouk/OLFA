import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/widgets/olfa_widgets.dart';

/// A profile video (≤ 15 s, H.264/AAC MP4 re-encoded by the server).
///
/// Shows the poster frame at once, then plays by itself — muted and looping —
/// while [active] (the card on top, the app in front). Off screen, under the
/// next card or with the app in the background it pauses and keeps nothing
/// running. A failed load simply stays on the poster.
class ProfileVideo extends StatefulWidget {
  const ProfileVideo({super.key, required this.url, this.posterUrl, this.active = true, this.muted = true});
  final String url;
  final String? posterUrl;
  final bool active;
  final bool muted;

  @override
  State<ProfileVideo> createState() => _ProfileVideoState();
}

class _ProfileVideoState extends State<ProfileVideo> with WidgetsBindingObserver {
  VideoPlayerController? _c;
  bool _ready = false;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.active) _load();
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
    if (widget.active && _foreground) {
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
      if (widget.active) _load();
      return;
    }
    if (widget.active && _c == null) _load();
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

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Stack(fit: StackFit.expand, children: [
      OlfaImage(url: widget.posterUrl),
      if (c != null && _ready)
        // fills the card like the photos (cover), keeping the video's shape
        FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c)),
        ),
    ]);
  }
}
