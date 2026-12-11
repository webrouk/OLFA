import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/failure.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/profile_video.dart';
import '../../../shared/models/models.dart';
import '../../profile/application/photo_picker.dart';
import '../data/stories_repository.dart';

/// A round story bubble: a black ring when there is something new, grey once seen.
class StoryBubble extends StatelessWidget {
  const StoryBubble({super.key, required this.label, required this.onTap, this.imageUrl, this.seen = false, this.add = false, this.badge});
  final String label;
  final String? imageUrl;
  final bool seen;
  final bool add;
  final String? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 72,
          child: Column(children: [
            Container(
              width: 66,
              height: 66,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: add ? OlfaColors.gray : (seen ? OlfaColors.gray : OlfaColors.black), width: add ? 1.5 : 2.5),
              ),
              child: ClipOval(
                child: add
                    ? const ColoredBox(color: OlfaColors.gray, child: Center(child: Icon(Icons.add_rounded, size: 28, color: OlfaColors.black)))
                    : Stack(fit: StackFit.expand, children: [
                        imageUrl == null ? const ColoredBox(color: OlfaColors.gray, child: Icon(Icons.hourglass_top_rounded, color: OlfaColors.textMuted)) : OlfaImage(url: imageUrl),
                        if (badge != null)
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              width: double.infinity,
                              color: OlfaColors.black.withValues(alpha: 0.55),
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Text(badge!, textAlign: TextAlign.center, style: const TextStyle(color: OlfaColors.white, fontSize: 10, fontWeight: FontWeight.w600)),
                            ),
                          ),
                      ]),
              ),
            ),
            const SizedBox(height: 5),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.caption.copyWith(fontSize: 11.5, color: OlfaColors.black)),
          ]),
        ),
      ),
    );
  }
}

/// My stories on My profile: "+" to add (photo or video ≤ 15 s), then mine with their views.
class MyStoriesRow extends ConsumerStatefulWidget {
  const MyStoriesRow({super.key});
  @override
  ConsumerState<MyStoriesRow> createState() => _MyStoriesRowState();
}

class _MyStoriesRowState extends ConsumerState<MyStoriesRow> {
  bool _busy = false;

  Future<void> _add() async {
    final l = AppLocalizations.of(context);
    final choice = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (c) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(l.storyAddTitle, style: c.type.h3),
          const SizedBox(height: 4),
          Text(l.storyAddBody, style: c.type.caption),
          const SizedBox(height: 14),
          TileGroup(children: [
            OlfaListTile(icon: Icons.photo_outlined, title: l.storyAddPhoto, onTap: () => Navigator.pop(c, 'photo')),
            OlfaListTile(icon: Icons.videocam_outlined, title: l.storyAddVideo, subtitle: l.storyVideoLimit, onTap: () => Navigator.pop(c, 'video')),
            OlfaListTile(icon: Icons.photo_camera_outlined, title: l.storyRecord, subtitle: l.storyVideoLimit, onTap: () => Navigator.pop(c, 'camera')),
          ]),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    final picker = ref.read(photoPickerProvider);
    final picked = choice == 'photo' ? await picker.pick() : await picker.pickVideo(camera: choice == 'camera');
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(storiesRepositoryProvider).upload(bytes: picked.bytes, mimeType: picked.mimeType);
      ref.invalidate(myStoriesProvider);
      if (mounted) showToast(context, l.storyUploaded);
    } on Failure catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final mine = ref.watch(myStoriesProvider).valueOrNull ?? const <Story>[];
    final live = mine.where((s) => s.live).toList();
    return SizedBox(
      height: 96,
      child: ListView(scrollDirection: Axis.horizontal, children: [
        _busy
            ? const SizedBox(width: 72, child: Center(child: SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 2.5, color: OlfaColors.black))))
            : StoryBubble(label: l.storyAdd, add: true, onTap: _add),
        for (final s in mine)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 8),
            child: StoryBubble(
              label: s.live ? l.storyViews(s.views ?? 0) : (s.status == 'REJECTED' ? l.storyRejected : l.storyChecking),
              imageUrl: s.posterUrl ?? (s.isVideo ? null : s.url),
              seen: true,
              badge: s.isVideo ? '▶' : null,
              onTap: s.live ? () => openStories(context, live, start: live.indexOf(s), own: true) : () => showToast(context, s.status == 'REJECTED' ? l.storyRejected : l.storyCheckingLong),
            ),
          ),
      ]),
    );
  }
}

/// On a member's profile: their live stories, if any, as one bubble ("Stories · 2").
class ProfileStoriesButton extends ConsumerWidget {
  const ProfileStoriesButton({super.key, required this.profile});
  final UserProfile profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final list = ref.watch(profileStoriesProvider(profile)).valueOrNull ?? const <Story>[];
    if (list.isEmpty) return const SizedBox.shrink();
    final unseen = list.any((s) => !s.seen);
    final first = list.firstWhere((s) => !s.seen, orElse: () => list.first);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(children: [
        StoryBubble(label: l.storiesCount(list.length), imageUrl: first.posterUrl ?? first.url, seen: !unseen, onTap: () async {
          await openStories(context, list, start: list.indexOf(first), owner: profile.name);
          ref.invalidate(profileStoriesProvider(profile));
        }),
        const SizedBox(width: 12),
        Expanded(child: Text(unseen ? l.storiesNew : l.storiesSeenAll, style: context.type.caption)),
      ]),
    );
  }
}

/// Full-screen stories: bars at the top, tap the sides to move, hold to pause;
/// a photo shows 5 s, a video plays its length (≤ 15 s). Mine show views and can be deleted.
Future<void> openStories(BuildContext context, List<Story> stories, {int start = 0, String? owner, bool own = false}) {
  if (stories.isEmpty) return Future.value();
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
    opaque: true,
    pageBuilder: (_, __, ___) => _StoryViewer(stories: stories, start: start.clamp(0, stories.length - 1).toInt(), owner: owner, own: own),
    transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
  ));
}

class _StoryViewer extends ConsumerStatefulWidget {
  const _StoryViewer({required this.stories, required this.start, this.owner, this.own = false});
  final List<Story> stories;
  final int start;
  final String? owner;
  final bool own;
  @override
  ConsumerState<_StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends ConsumerState<_StoryViewer> with SingleTickerProviderStateMixin {
  late int _i = widget.start;
  late final AnimationController _t = AnimationController(vsync: this)..addStatusListener((s) {
      if (s == AnimationStatus.completed) _next();
    });

  Story get _s => widget.stories[_i];

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    final ms = _s.isVideo ? (_s.durationMs ?? 15000).clamp(1000, 15000).toInt() : 5000;
    _t
      ..duration = Duration(milliseconds: ms)
      ..forward(from: 0);
    if (!widget.own) unawaited(ref.read(storiesRepositoryProvider).markViewed(_s.id).catchError((_) {}));
  }

  void _next() {
    if (_i + 1 >= widget.stories.length) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() => _i++);
    _start();
  }

  void _prev() {
    if (_i == 0) return _start();
    setState(() => _i--);
    _start();
  }

  Future<void> _delete() async {
    final l = AppLocalizations.of(context);
    _t.stop();
    final ok = await showConfirmation(context, title: l.storyDeleteTitle, body: l.storyDeleteBody, confirmLabel: l.storyDelete, destructive: true, icon: Icons.delete_outline_rounded);
    if (!mounted) return;
    if (!ok) return _t.forward();
    await ref.read(storiesRepositoryProvider).delete(_s.id).catchError((_) {});
    ref.invalidate(myStoriesProvider);
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final top = MediaQuery.paddingOf(context).top;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final s = _s;
    final ago = DateTime.now().difference(s.postedAt);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: OlfaColors.black,
        body: GestureDetector(
          onLongPressStart: (_) => _t.stop(),
          onLongPressEnd: (_) => _t.forward(),
          onTapUp: (d) {
            final left = d.localPosition.dx < MediaQuery.sizeOf(context).width / 3;
            // the reading-start side goes back (right in Arabic)
            (left != rtl) ? _prev() : _next();
          },
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) > 300) Navigator.of(context).maybePop();
          },
          child: Stack(fit: StackFit.expand, children: [
            KeyedSubtree(
              key: ValueKey(s.id),
              child: s.isVideo && s.url != null
                  ? ProfileVideo(url: s.url!, posterUrl: s.posterUrl, active: true, muted: false)
                  : OlfaImage(url: s.url, placeholderUrl: s.posterUrl, fit: BoxFit.contain),
            ),
            // bars, who and when, close
            Positioned(
              top: top + 8,
              left: 10,
              right: 10,
              child: Column(children: [
                Row(children: [
                  for (var k = 0; k < widget.stories.length; k++)
                    Expanded(
                      child: Container(
                        height: 3,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(color: OlfaColors.white.withValues(alpha: 0.35), borderRadius: OlfaRadius.all(2)),
                        child: k < _i
                            ? const SizedBox.expand(child: DecoratedBox(decoration: BoxDecoration(color: OlfaColors.white)))
                            : k == _i
                                ? AnimatedBuilder(
                                    animation: _t,
                                    builder: (_, __) => FractionallySizedBox(
                                      alignment: AlignmentDirectional.centerStart,
                                      widthFactor: _t.value,
                                      child: const DecoratedBox(decoration: BoxDecoration(color: OlfaColors.white)),
                                    ),
                                  )
                                : null,
                      ),
                    ),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: Text(
                      '${widget.own ? l.storyMine : (widget.owner ?? '')} · ${ago.inHours > 0 ? l.hoursAgoShort(ago.inHours) : l.minutesAgoShort(ago.inMinutes.clamp(1, 59).toInt())}',
                      style: const TextStyle(color: OlfaColors.white, fontWeight: FontWeight.w600, fontSize: 14, shadows: [Shadow(blurRadius: 6, color: Color(0x88000000))]),
                    ),
                  ),
                  IconButton(onPressed: () => Navigator.of(context).maybePop(), tooltip: MaterialLocalizations.of(context).closeButtonTooltip, icon: const Icon(Icons.close_rounded, color: OlfaColors.white)),
                ]),
              ]),
            ),
            if (widget.own)
              Positioned(
                bottom: MediaQuery.paddingOf(context).bottom + 16,
                left: 16,
                right: 16,
                child: Row(children: [
                  const Icon(Icons.visibility_outlined, color: OlfaColors.white, size: 20),
                  const SizedBox(width: 6),
                  Text(l.storyViews(s.views ?? 0), style: const TextStyle(color: OlfaColors.white, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  IconButton(onPressed: _delete, tooltip: l.storyDelete, icon: const Icon(Icons.delete_outline_rounded, color: OlfaColors.white)),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}
