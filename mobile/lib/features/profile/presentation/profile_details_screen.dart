import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/bidi_text.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/labels.dart';
import '../../../shared/components/profile_video.dart';
import '../../../core/media/media_prefs.dart';
import '../../settings/presentation/report_sheet.dart';
import '../../../shared/models/models.dart';
import '../../discovery/application/discover_controller.dart';
import '../../discovery/domain/swipe_use_cases.dart';
import '../../discovery/presentation/discover_screen.dart' show showComplimentSheet;
import '../application/profile_controllers.dart';
import '../../discovery/data/discovery_repository_impl.dart';
import '../../matching/data/matching_repository_impl.dart';
import '../../matching/presentation/match_actions.dart';
import '../../matching/presentation/match_dialog.dart';
import '../../subscriptions/application/entitlements_controller.dart';
import '../../../shared/components/reference_pickers.dart';
import '../../../shared/components/verification_ticks.dart';
import '../../../shared/components/profile_card.dart';

/// 13 — Profile details with a paginated, lazily loaded photo gallery.
///
/// Opens instantly: the card the member tapped ([initial], already on screen
/// with its photos cached) is shown at once and replaced in place by the full
/// profile when it arrives — no spinner, no second page.
class ProfileDetailsScreen extends ConsumerWidget {
  const ProfileDetailsScreen({super.key, required this.userId, this.initial});
  final String userId;
  final UserProfile? initial;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // My own profile ("see it as others do"): from my profile, never the public endpoint.
    final me = ref.watch(myProfileProvider).valueOrNull;
    if (me != null && me.id == userId) {
      return Scaffold(body: _Details(key: ValueKey(userId), profile: me, complete: true, own: true));
    }
    final value = ref.watch(profileByIdProvider(userId));
    final seed = initial != null && initial!.id == userId ? initial : null;
    final full = value.valueOrNull;
    final shown = full ?? (value.hasError ? null : seed);
    return Scaffold(
      body: shown != null
          ? _Details(key: ValueKey(userId), profile: shown, complete: full != null)
          : AsyncView<UserProfile>(
              value: value,
              onRetry: () => ref.invalidate(profileByIdProvider(userId)),
              data: (p) => _Details(key: ValueKey(userId), profile: p, complete: true),
            ),
    );
  }
}

class _Details extends ConsumerStatefulWidget {
  const _Details({super.key, required this.profile, required this.complete, this.own = false});
  final UserProfile profile;

  /// False while only the tapped card's data is known: the photo, name and age
  /// show at once; the other sections show placeholders (never half-filled data).
  final bool complete;

  /// Viewing my own profile: no actions, no report.
  final bool own;
  @override
  ConsumerState<_Details> createState() => _DetailsState();
}

class _DetailsState extends ConsumerState<_Details> {
  final _pager = PageController();
  /// The floating column only sits on the photo. Whenever the photo does not reach
  /// the bottom of the screen (tall phones at the top, or once it is scrolled away)
  /// the column would cover the text, so the same buttons dock into a bar instead.
  bool? _docked;
  /// The photo has scrolled away: the status-bar area turns the page's white.
  bool _photoGone = false;

  bool _dockFor(double offset, Size screen) => screen.width * 4 / 3 - offset < screen.height - 8;
  int _page = 0;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  bool _busy = false;

  Future<void> _act(SwipeKind kind) async {
    final ctrl = ref.read(discoverControllerProvider.notifier);
    final s = ref.read(discoverControllerProvider).valueOrNull;
    // Only act if this profile is the visible discovery card; otherwise just go back.
    if (s?.current?.id == widget.profile.id) await ctrl.swipe(kind);
    if (mounted) context.pop();
  }

  /// Answer a like received (from the Likes tab).
  Future<void> _answerLike({required bool like}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final repo = ref.read(discoveryRepositoryProvider);
    try {
      final m = like ? await repo.like(widget.profile.id) : null;
      if (!like) await repo.pass(widget.profile.id);
      ref
        ..invalidate(likesReceivedProvider)
        ..invalidate(matchesProvider);
      ref.read(entitlementsProvider.notifier).refresh();
      if (!mounted) return;
      if (m != null) await showMatchDialog(context, ref, m); // may open the chat
      // Leave the profile unless the dialog already took the member to the chat.
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) context.pop();
    } catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chat(MatchItem m) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await openMatchChat(context, ref, m);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Like with a compliment, from inside the profile (same sheet as Explore).
  Future<void> _complimentHere() async {
    final text = await showComplimentSheet(context, ref, widget.profile);
    if (text == null || !mounted) return;
    final ctrl = ref.read(discoverControllerProvider.notifier);
    if (ref.read(discoverControllerProvider).valueOrNull?.current?.id == widget.profile.id) await ctrl.swipe(SwipeKind.like, compliment: text);
    if (mounted) context.pop();
  }

  /// The right actions for where the member came from. Explore keeps its
  /// vertical column on the card; inside the profile the same actions sit in one
  /// centred row: pass · heart · compliment (the heart largest, in the middle).
  Widget? _actions(AppLocalizations l) {
    if (widget.own) return null;
    final id = widget.profile.id;
    if (ref.watch(discoverControllerProvider.select((s) => s.valueOrNull?.current?.id)) == id) {
      final left = ref.watch(entitlementsProvider.select((v) => v.valueOrNull?.complimentsLeft));
      return ProfileActionBar(
        onPass: () => _act(SwipeKind.pass),
        onLike: () => _act(SwipeKind.like),
        onCompliment: _complimentHere,
        complimentsLeft: left,
      );
    }
    final match = ref.watch(matchesProvider.select((v) => v.valueOrNull?.where((m) => m.peer.id == id).firstOrNull));
    if (match != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: PrimaryButton(
          label: match.conversationId != null ? l.openChat : l.startConversation,
          icon: Icons.chat_bubble_outline_rounded,
          loading: _busy,
          onPressed: () => _chat(match),
        ),
      );
    }
    final likedMe = ref.watch(likesReceivedProvider.select((v) => v.valueOrNull == null ? false : [...v.valueOrNull!.items, ...v.valueOrNull!.compliments].any((x) => x.profile.id == id)));
    if (likedMe) {
      return ProfileActionBar(
        busy: _busy,
        likeLabel: l.likeBack,
        onPass: () => _answerLike(like: false),
        onLike: () => _answerLike(like: true),
      );
    }
    return null;
  }

  // Section jump bar: Photos · About · Basics · Background · Marriage · Interests · Trust
  final _keys = {for (final k in _Section.values) k: GlobalKey()};
  _Section _current = _Section.photos;

  void _jump(_Section s) {
    setState(() => _current = s);
    final ctx = _keys[s]!.currentContext;
    // land just under the pinned jump bar (status bar + 52 px)
    final under = ((MediaQuery.paddingOf(context).top + 60) / MediaQuery.sizeOf(context).height).clamp(0.0, 0.4).toDouble();
    if (ctx != null) Scrollable.ensureVisible(ctx, duration: motion(context, const Duration(milliseconds: 280)), curve: Curves.easeOut, alignmentPolicy: ScrollPositionAlignmentPolicy.explicit, alignment: s == _Section.photos ? 0 : under);
  }

  void _photo(int delta) {
    final n = widget.profile.photos.length;
    if (n < 2) return;
    final next = (_page + delta).clamp(0, n - 1).toInt();
    if (next != _page) _pager.animateToPage(next, duration: motion(context, const Duration(milliseconds: 220)), curve: Curves.easeOut);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _precacheAround(0);
  }

  /// The next photos are fetched before they are swiped to (no blank frame).
  void _precacheAround(int i) {
    final photos = widget.profile.photos;
    for (final j in [i + 1, i + 2]) {
      final u = j < photos.length ? photos[j].fullUrl : null;
      if (u != null) precacheImage(CachedNetworkImageProvider(u), context).ignore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final p = widget.profile;
    final top = MediaQuery.paddingOf(context).top;
    final photos = p.photos;
    final actions = _actions(l);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final lang = langOf(context);
    String? yn(bool? v, String yes, String no) => v == null ? null : (v ? yes : no);
    // Each section lists only what the member shared; an empty section is left out.
    final basics = <(String, String)>[
      if (p.showLocation && p.countryIso.isNotEmpty) (l.countryOfResidence, countryLabel(context, p.countryIso)),
      if (p.showLocation && p.regionCode != null) (l.region, regionLabel(context, p.regionCode)),
      if (p.showLocation && p.city.isNotEmpty) (l.cityOrArea, p.city),
      if (p.nationality != null) (l.nationality, nationalityByIso(p.nationality)?.label(lang, female: p.gender == Gender.female) ?? p.nationality!),
      if (p.languages.isNotEmpty) (l.languagesSpoken, [for (final c in p.languages) languageLabel(context, c)].join(listSeparator(lang))),
    ];
    final family = <(String, String)>[
      (l.maritalStatus, l.maritalLabel(p.maritalStatus)),
      if (yn(p.hasChildren, l.yes, l.no) case final v?) (l.hasChildrenQ, v),
      if (yn(p.wantsChildren, l.yes, l.no) case final v?) (l.wantsChildrenQ, v),
    ];
    final work = <(String, String)>[
      (l.education, l.educationLabel(p.education)),
      (l.occupation, occupationLabel(context, p.occupation)),
      if (occupationByKey(p.occupation) case final o?) (l.fieldOfWork, occupationCategoryLabel(l, o.category)),
    ];
    final faith = <(String, String)>[
      if (p.religion != null) (l.religion, religionLabel(context, p.religion)),
      if (p.sect != null && sectLabel(context, p.religion, p.sect).isNotEmpty) (l.sect, sectLabel(context, p.religion, p.sect)),
      if (p.religiosity != null) (l.religiosity, religiosityLabel(l, p.religiosity!)),
      if (ethnicityLabel(context, p.ethnicity).isNotEmpty) (l.ethnicity, ethnicityLabel(context, p.ethnicity)),
    ];
    final lifestyle = <(String, String)>[
      if (p.heightCm != null) (l.height, '${p.heightCm} ${l.cm}'),
      if (p.weightKg != null) (l.weight, '${p.weightKg} ${l.kg}'),
      if (yn(p.smoking, l.smoker, l.nonSmoker) case final v?) (l.smokingQ, v),
      if (yn(p.willingToRelocate, l.yes, l.no) case final v?) (l.relocateQ, v),
    ];
    final sections = <_Section, String>{
      _Section.photos: l.profileSectionPhotos,
      _Section.about: l.profileSectionAbout,
      _Section.basics: l.secBasics,
      _Section.family: l.secFamily,
      _Section.work: l.secWork,
      if (faith.isNotEmpty) _Section.faith: l.secFaith,
      if (lifestyle.isNotEmpty) _Section.lifestyle: l.secLifestyle,
      _Section.marriage: l.profileSectionMarriage,
      _Section.trust: l.profileSectionTrust,
    };
    const icons = {
      _Section.about: Icons.chat_bubble_outline_rounded,
      _Section.basics: Icons.person_outline_rounded,
      _Section.family: Icons.family_restroom_rounded,
      _Section.work: Icons.work_outline_rounded,
      _Section.faith: Icons.diversity_3_outlined,
      _Section.lifestyle: Icons.spa_outlined,
      _Section.marriage: Icons.favorite_border_rounded,
      _Section.trust: Icons.verified_user_outlined,
    };

    // One section: its heading (icon tile + title) above a white card.
    Widget card(_Section s, List<Widget> children, {EdgeInsets padding = const EdgeInsets.fromLTRB(16, 14, 16, 14)}) => Padding(
          key: _keys[s],
          padding: const EdgeInsets.only(top: 22),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(
              header: true,
              child: Row(children: [
                if (icons[s] != null) ...[
                  ExcludeSemantics(
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(9)),
                      child: Icon(icons[s], size: 17, color: OlfaColors.primary),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(child: Text(sections[s]!, style: t.bodyLarge.copyWith(fontWeight: FontWeight.w700))),
              ]),
            ),
            const SizedBox(height: 10),
            OlfaCard(padding: padding, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
          ]),
        );

    // The decision buttons float over the profile (no bar behind them) and stay
    // put while it scrolls; the content ends with room so nothing hides under them.
    return Stack(
      children: [
        Positioned.fill(
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
                // the photo is 4:3 of the width
                final screen = MediaQuery.sizeOf(context);
                final docked = _dockFor(n.metrics.pixels, screen);
                final gone = n.metrics.pixels > screen.width * 4 / 3 * 0.75;
                if (docked != _docked || gone != _photoGone) {
                  setState(() {
                    _docked = docked;
                    _photoGone = gone;
                  });
                }
              }
              return false;
            },
            child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: AspectRatio(
                  key: _keys[_Section.photos],
                  aspectRatio: 3 / 4, // photo first: most of the first screen
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // PageView builds pages lazily; each uses the full-size
                      // variant only here, and the cache keeps it for re-entry.
                      PageView.builder(
                        controller: _pager,
                        itemCount: photos.isEmpty ? 1 : photos.length,
                        onPageChanged: (i) {
                          setState(() => _page = i);
                          _precacheAround(i);
                        },
                        // The card-size photo (already cached from Discovery) shows until the full one loads.
                        // a video plays here in HD (muted, looping) while its page is shown
                        itemBuilder: (_, i) => photos.isNotEmpty && photos[i].isVideo
                            ? ProfileVideo(url: (ref.watch(mediaPrefsProvider.select((m) => m.dataSaver)) ? photos[i].videoSdUrl : null) ?? photos[i].videoUrl!, posterUrl: photos[i].cardUrl, active: i == _page)
                            : OlfaImage(url: photos.isEmpty ? null : photos[i].fullUrl, placeholderUrl: photos.isEmpty ? null : photos[i].cardUrl),
                      ),
                      // the first part reads like the Explore card: name, age, faith… on the photo
                      Semantics(
                        container: true,
                        label: nameAge(context, p.name, p.age),
                        child: ProfileIdentityOverlay(profile: p, bottomInset: photos.length > 1 ? 34 : 18),
                      ),
                      // tap the sides to move between photos (like swiping)
                      if (photos.length > 1)
                        Row(children: [
                          Expanded(child: GestureDetector(behavior: HitTestBehavior.translucent, onTap: () => _photo(rtl ? 1 : -1))),
                          Expanded(child: GestureDetector(behavior: HitTestBehavior.translucent, onTap: () => _photo(rtl ? -1 : 1))),
                        ]),
                      PositionedDirectional(
                        top: top + 6,
                        start: 12,
                        end: 12,
                        child: Row(
                          children: [
                            OlfaIconButton(icon: Icons.arrow_back_rounded, tooltip: MaterialLocalizations.of(context).backButtonTooltip, style: OlfaIconStyle.elevated, onPressed: () => context.pop()),
                            const Spacer(),
                            if (!widget.own) OlfaIconButton(icon: Icons.more_horiz_rounded, tooltip: l.reportOrBlock, style: OlfaIconStyle.elevated, onPressed: () => showReportSheet(context, ref, p)),
                          ],
                        ),
                      ),
                      if (photos.length > 1) ...[
                        PositionedDirectional(
                          bottom: 14,
                          start: 16,
                          end: 16,
                          child: Row(
                            children: [
                              for (var i = 0; i < photos.length; i++)
                                Expanded(
                                  child: Container(
                                    height: 3,
                                    margin: const EdgeInsets.symmetric(horizontal: 2),
                                    decoration: BoxDecoration(color: OlfaColors.white.withValues(alpha: i == _page ? 1 : 0.55), borderRadius: OlfaRadius.all(2)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        PositionedDirectional(
                          top: top + 60,
                          end: 16,
                          child: Semantics(
                            label: l.photoOf(_page + 1, photos.length),
                            excludeSemantics: true,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                              decoration: BoxDecoration(color: OlfaColors.black.withValues(alpha: 0.55), borderRadius: OlfaRadius.all(10)),
                              child: Text('${_page + 1}/${photos.length}', textDirection: TextDirection.ltr, style: const TextStyle(color: OlfaColors.white, fontSize: 12, fontWeight: FontWeight.w600, fontFamily: 'Montserrat')),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              // header: who, where, how compatible
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      if (p.showLocation)
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.place_outlined, size: 16, color: OlfaColors.textMuted),
                          const SizedBox(width: 4),
                          Text('${p.city} · ${countryLabel(context, p.countryIso)}', style: t.caption),
                          if (p.distanceKm != null) Text(' · ${l.kmAway(p.distanceKm!)}', style: t.caption),
                        ]),
                      if (!widget.own && activityLevel(online: p.online, activity: p.activity) != null)
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          ActivityDot(level: activityLevel(online: p.online, activity: p.activity)!, size: 9, border: 0),
                          const SizedBox(width: 5),
                          Text(activityLabel(l, online: p.online, activity: p.activity), style: t.caption),
                        ]),
                    ]),
                    if (widget.complete) ...[
                      const SizedBox(height: 14),
                      // at a glance: the four answers most people look for first
                      _Highlights(items: [
                        if (!widget.own && p.compatibility > 0) (Icons.people_alt_outlined, '${p.compatibility}%', l.compatShort),
                        (Icons.event_outlined, l.timelineLabel(p.timeline), l.glTimeline),
                        (Icons.favorite_border_rounded, l.maritalLabel(p.maritalStatus), l.glMarital),
                        (Icons.school_outlined, l.educationLabel(p.education), l.glEducation),
                      ]),
                      if (p.managedBy != null) ...[
                        const SizedBox(height: 12),
                        InfoBanner(icon: Icons.family_restroom_rounded, text: '${l.managedBy(relationLabel(l, p.managedBy!))}. ${l.managedByBody}'),
                      ],
                    ],
                  ]),
                ),
              ),
              if (widget.complete)
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _JumpBar(
                    top: top,
                    items: sections,
                    current: _current,
                    onTap: _jump,
                  ),
                ),
              SliverPadding(
                // room at the end for the floating decision buttons
                padding: EdgeInsets.fromLTRB(20, 0, 20, actions is ProfileActionBar ? 220 + MediaQuery.paddingOf(context).bottom : actions != null ? 132 + MediaQuery.paddingOf(context).bottom : 28),
                sliver: SliverList.list(
                  children: [
                    if (!widget.complete) ...const [
                      SizedBox(height: 18),
                      OlfaSkeleton(width: 200, height: 26, radius: 13),
                      SizedBox(height: 26),
                      OlfaSkeleton(width: 90),
                      SizedBox(height: 12),
                      OlfaSkeleton(height: 12),
                      SizedBox(height: 8),
                      OlfaSkeleton(height: 12),
                      SizedBox(height: 8),
                      OlfaSkeleton(width: 220, height: 12),
                      SizedBox(height: 26),
                      OlfaSkeleton(height: 120, radius: 14),
                    ] else ...[
                      card(_Section.about, [
                        Text(p.bio.isEmpty ? '—' : p.bio, style: t.bodyMedium),
                        if (p.interests.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Wrap(spacing: 8, runSpacing: 8, children: [for (final k in p.interests) OlfaTag(interestLabel(context, k))]),
                        ],
                      ]),
                      card(_Section.basics, [_FactList(items: basics)], padding: _rowPad),
                      card(_Section.family, [_FactList(items: family)], padding: _rowPad),
                      card(_Section.work, [_FactList(items: work)], padding: _rowPad),
                      if (faith.isNotEmpty) card(_Section.faith, [_FactList(items: faith)], padding: _rowPad),
                      if (lifestyle.isNotEmpty) card(_Section.lifestyle, [_FactList(items: lifestyle)], padding: _rowPad),
                      card(_Section.marriage, padding: _rowPad, [
                        _FactList(items: [(l.marriageTimeline, l.timelineLabel(p.timeline))]),
                        if (!widget.own && p.compatibility > 0) ...[
                          const SizedBox(height: 4),
                          Row(children: [
                            Expanded(
                              child: ClipRRect(
                                borderRadius: OlfaRadius.all(4),
                                child: LinearProgressIndicator(value: p.compatibility / 100, minHeight: 6, color: OlfaColors.primary, backgroundColor: OlfaColors.gray),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(l.compatibility(p.compatibility), style: t.bodySmall.copyWith(fontWeight: FontWeight.w600)),
                          ]),
                          const SizedBox(height: 12),
                        ],
                      ]),
                      card(_Section.trust, [
                        TileGroup(children: [
                          _VerifRow(icon: Icons.face_retouching_natural_outlined, label: l.realPerson, ok: p.livenessVerified, pendingLabel: '—'),
                          _VerifRow(icon: Icons.badge_outlined, label: p.identityVerified ? l.identityVerified : l.identityNotVerified, ok: p.identityVerified, pendingLabel: '—'),
                          _VerifRow(icon: Icons.image_outlined, label: l.photosReviewed, ok: p.photosReviewed, pendingLabel: l.statusPending),
                        ]),
                        if (p.managedBy != null) ...[
                          const SizedBox(height: 10),
                          Row(children: [
                            const Icon(Icons.family_restroom_rounded, size: 18, color: OlfaColors.primary),
                            const SizedBox(width: 8),
                            Expanded(child: Text(l.managedBy(relationLabel(l, p.managedBy!)), style: t.bodySmall.copyWith(fontWeight: FontWeight.w600))),
                          ]),
                        ],
                      ]),
                      if (!widget.own) ...[
                        const SizedBox(height: 14),
                        Center(
                          child: TextButton.icon(
                            onPressed: () => showReportSheet(context, ref, p),
                            icon: const Icon(Icons.flag_outlined, size: 18),
                            label: Text(l.reportOrBlock),
                            style: TextButton.styleFrom(foregroundColor: OlfaColors.textMuted),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
          ),
        ),
        // once the photo is gone the status bar area is the page's white (no text under the clock)
        if (_photoGone) Positioned(top: 0, left: 0, right: 0, height: top, child: const ColoredBox(color: OlfaColors.white)),
        if (actions is ProfileActionBar)
          // like Discover: over the photo the decision buttons are a column on the
          // reading-start side (right in Arabic), the heart lowest, nearest the thumb.
          // Past the photo they dock into one bar at the bottom (still starting on that
          // side), so they never sit on top of the text being read.
          PositionedDirectional(
            start: 0,
            end: 0,
            bottom: 0,
            child: AnimatedSwitcher(
              duration: motion(context, const Duration(milliseconds: 200)),
              transitionBuilder: (child, a) => FadeTransition(opacity: a, child: SizeTransition(sizeFactor: a, axisAlignment: 1, child: child)),
              child: (_docked ?? _dockFor(0, MediaQuery.sizeOf(context)))
                  ? PinnedGlassBar(key: const ValueKey('docked'), child: Align(alignment: AlignmentDirectional.centerStart, child: actions.horizontal()))
                  : Align(
                      key: const ValueKey('column'),
                      alignment: AlignmentDirectional.bottomStart,
                      child: Padding(padding: EdgeInsetsDirectional.only(start: 12, bottom: 16 + MediaQuery.paddingOf(context).bottom), child: actions),
                    ),
            ),
          )
        else if (actions != null)
          PositionedDirectional(
            start: 0,
            end: 0,
            bottom: 0,
            // one action (open the chat): pinned to the bottom in glass, like the tab bar
            child: PinnedGlassBar(child: actions),
          ),
      ],
    );
  }
}

/// The profile's decisions, the same column as on the Discover card:
/// compliment · pass · heart (the heart lowest and largest, a brand-colour
/// disc). Each has its name as tooltip and screen-reader label.
class ProfileActionBar extends StatelessWidget {
  const ProfileActionBar({super.key, required this.onPass, required this.onLike, this.onCompliment, this.complimentsLeft, this.likeLabel, this.busy = false, this.axis = Axis.vertical});
  final Axis axis;

  /// The same buttons in one row (the docked bar): compliment · pass · heart.
  ProfileActionBar horizontal() => ProfileActionBar(onPass: onPass, onLike: onLike, onCompliment: onCompliment, complimentsLeft: complimentsLeft, likeLabel: likeLabel, busy: busy, axis: Axis.horizontal);
  final VoidCallback onPass;
  final VoidCallback onLike;
  final VoidCallback? onCompliment;
  final int? complimentsLeft;
  final String? likeLabel;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final row = axis == Axis.horizontal;
    final gap = SizedBox(width: row ? 10 : 0, height: row ? 0 : 12);
    return Flex(
      direction: axis,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onCompliment != null) ...[
          Stack(clipBehavior: Clip.none, children: [
            OlfaIconButton(icon: Icons.auto_awesome_rounded, tooltip: l.sendCompliment, style: OlfaIconStyle.elevated, circle: true, size: row ? 44 : 48, onPressed: busy ? null : onCompliment),
            if (complimentsLeft != null) PositionedDirectional(top: -4, end: -4, child: CountBadge(count: complimentsLeft!, inverted: complimentsLeft! == 0)),
          ]),
          gap,
        ],
        OlfaIconButton(icon: Icons.close_rounded, tooltip: l.pass, style: OlfaIconStyle.elevated, circle: true, size: row ? 48 : 56, onPressed: busy ? null : onPass),
        gap,
        OlfaIconButton(icon: Icons.favorite_rounded, tooltip: likeLabel ?? l.like, style: OlfaIconStyle.filled, circle: true, size: row ? 52 : 62, onPressed: busy ? null : onLike),
      ],
    );
  }
}

enum _Section { photos, about, basics, family, work, faith, lifestyle, marriage, trust }

/// Pinned chips under the header: jump to any part of the profile.
class _JumpBar extends SliverPersistentHeaderDelegate {
  _JumpBar({required this.top, required this.items, required this.current, required this.onTap});
  final double top;
  final Map<_Section, String> items;
  final _Section current;
  final ValueChanged<_Section> onTap;

  static const double _h = 52;
  @override
  double get minExtent => _h + top;
  @override
  double get maxExtent => _h + top;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => Container(
        color: OlfaColors.white,
        padding: EdgeInsets.only(top: top),
        alignment: Alignment.center,
        child: Row(children: [
          const SizedBox(width: 8),
          OlfaIconButton(icon: Icons.arrow_back_rounded, tooltip: MaterialLocalizations.of(context).backButtonTooltip, onPressed: () => Navigator.of(context).maybePop()),
          Expanded(
           child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsetsDirectional.fromSTEB(4, 8, 20, 8),
          children: [
            for (final e in items.entries) ...[
              OlfaChoice(label: e.value, selected: e.key == current, small: true, onTap: () => onTap(e.key)),
              const SizedBox(width: 8),
            ],
          ],
           ),
          ),
        ]),
      );

  @override
  bool shouldRebuild(_JumpBar old) => old.current != current || old.items.length != items.length || old.top != top;
}

const EdgeInsets _rowPad = EdgeInsets.fromLTRB(16, 2, 16, 2);

/// A section's answers as rows: the question in grey on the reading side,
/// the answer in bold on the other, thin lines between them.
class _FactList extends StatelessWidget {
  const _FactList({required this.items});
  final List<(String, String)> items;

  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Column(children: [
      for (var i = 0; i < items.length; i++) ...[
        if (i > 0) const Divider(height: 1, thickness: 1, color: OlfaColors.gray),
        MergeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 13),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 5, child: Text(items[i].$1, style: t.bodySmall.copyWith(color: OlfaColors.textMuted))),
              const SizedBox(width: 12),
              Expanded(flex: 6, child: Text(items[i].$2, textAlign: TextAlign.end, style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600))),
            ]),
          ),
        ),
      ],
    ]);
  }
}

/// "At a glance": up to four key answers side by side — icon, answer, question.
class _Highlights extends StatelessWidget {
  const _Highlights({required this.items});
  final List<(IconData, String, String)> items;

  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Semantics(
      label: AppLocalizations.of(context).profileHighlights,
      container: true,
      child: OlfaCard(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
        child: IntrinsicHeight(
          child: Row(children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const VerticalDivider(width: 1, thickness: 1, color: OlfaColors.gray),
              Expanded(
                child: MergeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Column(children: [
                      Icon(items[i].$1, size: 20, color: OlfaColors.primary),
                      const SizedBox(height: 6),
                      Text(items[i].$2, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySmall.copyWith(fontWeight: FontWeight.w700, color: OlfaColors.black)),
                      const SizedBox(height: 2),
                      Text(items[i].$3, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption.copyWith(fontSize: 11)),
                    ]),
                  ),
                ),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class _VerifRow extends StatelessWidget {
  const _VerifRow({required this.icon, required this.label, required this.ok, required this.pendingLabel});
  final IconData icon;
  final String label;
  final bool ok;
  final String pendingLabel;

  @override
  Widget build(BuildContext context) => OlfaListTile(
        icon: icon,
        title: label,
        accent: ok,
        trailing: ok ? const Icon(Icons.check_rounded, color: OlfaColors.primary) : Text(pendingLabel, style: context.type.caption),
      );
}
