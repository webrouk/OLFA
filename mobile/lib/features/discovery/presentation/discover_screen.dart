import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/failure.dart';
import '../../../core/media/media_prefs.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/profile_card.dart';
import '../../ads/application/discovery_ads_controller.dart';
import '../../ads/presentation/discovery_ad_card.dart';
import '../../boosts/presentation/boost_sheet.dart';
import '../../matching/presentation/match_dialog.dart';
import '../../subscriptions/application/entitlements_controller.dart';
import '../../subscriptions/presentation/paywall_sheet.dart';
import '../application/discover_controller.dart';
import '../domain/swipe_use_cases.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../shared/models/models.dart';
import '../../../core/routing/navigation.dart';
import '../../verification/presentation/verification_status_sheet.dart';

/// 12 — Discover / Home
class DiscoverScreen extends ConsumerStatefulWidget {
  const DiscoverScreen({super.key});
  @override
  ConsumerState<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends ConsumerState<DiscoverScreen> with SingleTickerProviderStateMixin {
  Offset _drag = Offset.zero;

  /// The first clear move decides the gesture: sideways = like / pass (as
  /// before), up / down = browse to the next / previous profile (free).
  Axis? _axis;
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
  Animation<Offset>? _flight;
  bool _animating = false;

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      final f = _flight;
      if (f != null) setState(() => _drag = f.value);
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  Future<void> _animateTo(Offset target, {Duration duration = const Duration(milliseconds: 260)}) async {
    _flight = Tween(begin: _drag, end: target).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
    _anim.duration = motion(context, duration);
    await _anim.forward(from: 0);
    _flight = null;
  }

  /// Swipe right = like, left = pass (platform convention, same in RTL).
  /// Accounts under review browse only (the server refuses likes and profiles too).
  bool _blockedWhilePending() {
    final ent = ref.read(entitlementsProvider).valueOrNull;
    if (ent == null || ent.accountActive) return false;
    // browse only: every action shows where the verification stands
    showVerificationStatusSheet(context);
    return true;
  }

  void _open(UserProfile p) {
    if (_blockedWhilePending()) return;
    context.pushOnce(Routes.profile(p.id), extra: p);
  }

  Future<void> _compliment(UserProfile p) async {
    if (_blockedWhilePending()) return;
    final text = await showComplimentSheet(context, ref, p);
    if (text == null || !mounted) return;
    if (_animating) return;
    _animating = true;
    _axis = Axis.horizontal; // buttons fly the card sideways, even right after a vertical browse
    final w = MediaQuery.sizeOf(context).width;
    await _animateTo(Offset(w * 1.3, _drag.dy + 30));
    await _swipeAndCount(SwipeKind.like, compliment: text);
    if (mounted) setState(() => _drag = Offset.zero);
    _animating = false;
  }

  Future<void> _decide(SwipeKind kind) async {
    if (_animating) return; // double-submission guard (UI side)
    if (_blockedWhilePending()) {
      await _animateTo(Offset.zero);
      return;
    }
    final ent = ref.read(entitlementsProvider).valueOrNull;
    if (kind == SwipeKind.like && ent != null && ent.likesLeft <= 0) {
      await _animateTo(Offset.zero);
      if (mounted) showPaywall(context, PaywallReason.likes); // why + the plans; the card stays
      return;
    }
    _animating = true;
    _axis = Axis.horizontal; // buttons fly the card sideways, even right after a vertical browse
    final w = MediaQuery.sizeOf(context).width;
    await _animateTo(Offset((kind == SwipeKind.like ? 1 : -1) * w * 1.3, _drag.dy + 30));
    await _swipeAndCount(kind);
    if (mounted) setState(() => _drag = Offset.zero);
    _animating = false;
  }

  /// Card height (one "page") — the vertical browse moves exactly one page.
  double _pageH = 600;
  static const double _pageGap = 14;

  /// Up: the next profile follows the finger in from below, like a page.
  /// Down: the previous one comes back from above. Quick (≈ 200 ms) and free
  /// on every plan. A light flick is enough; a slow pull needs ~12 % of the card.
  Future<void> _browse({required bool next}) async {
    if (_animating) return;
    final ctrl = ref.read(discoverControllerProvider.notifier);
    final s = ref.read(discoverControllerProvider).valueOrNull;
    if (s == null || (next ? s.next == null : s.previous == null)) {
      await _animateTo(Offset.zero, duration: const Duration(milliseconds: 180)); // nothing there: spring back
      return;
    }
    _animating = true;
    _axis = Axis.vertical; // buttons / screen-reader actions use the same page motion
    HapticFeedback.selectionClick();
    await _animateTo(Offset(0, (next ? -1 : 1) * (_pageH + _pageGap)), duration: const Duration(milliseconds: 200));
    if (!mounted) return;
    // same frame: the neighbour that was sliding in becomes the card on top, in place
    next ? ctrl.browseNext() : ctrl.browsePrevious();
    setState(() => _drag = Offset.zero);
    _animating = false;
  }

  final _prefetched = <String>{};

  /// Downloads the next cards' photos while the member looks at this one, so
  /// the next card appears with its photo, not a placeholder.
  /// Decoded at the card's own size (same cache key as the card's image), so
  /// the photo is ready in memory, not only on disk, and no full-size bitmap is kept.
  void _prefetch(List<UserProfile> queue) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final w = ((MediaQuery.sizeOf(context).width - 16) * dpr).round();
    // data saver: only the very next card's photo ahead
    for (final p in queue.skip(1).take(ref.read(mediaPrefsProvider).dataSaver ? 1 : 3)) {
      final url = p.mainPhoto?.cardUrl;
      if (url == null || !_prefetched.add(url)) continue;
      precacheImage(ResizeImage(CachedNetworkImageProvider(url), width: w), context).ignore();
    }
    if (_prefetched.length > 200) _prefetched.clear();
  }

  /// Swipes, and counts the profile towards the next ad slot only if the swipe went through.
  Future<void> _swipeAndCount(SwipeKind kind, {String? compliment}) async {
    final before = ref.read(discoverControllerProvider).valueOrNull?.current?.id;
    await ref.read(discoverControllerProvider.notifier).swipe(kind, compliment: compliment);
    if (!mounted) return;
    final after = ref.read(discoverControllerProvider).valueOrNull?.current?.id;
    if (before != null && after != before) ref.read(discoveryAdsProvider.notifier).onProfileDecided();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final state = ref.watch(discoverControllerProvider);
    final ent = ref.watch(entitlementsProvider).valueOrNull;
    // Free plan only: a native ad card takes the place of the next profile now and then.
    final ads = ref.watch(discoveryAdsProvider);
    final adOnScreen = ads.showing && ads.ad != null && state.valueOrNull?.current != null;

    ref.listen(discoverControllerProvider, (prev, next) {
      final s = next.valueOrNull;
      if (s == null) return;
      _prefetch(s.queue);
      if (s.lastFailure != null) {
        final f = s.lastFailure!;
        ref.read(discoverControllerProvider.notifier).clearEvents();
        // A plan limit (likes, undos, compliments): explain it and offer the plans;
        // the card stays where it was, so nothing is lost either way.
        final reason = f is QuotaExceededFailure ? paywallReasonFor(f.quota) : null;
        if (reason != null) {
          showPaywall(context, reason);
        } else {
          showToast(context, failureMessage(context, f));
        }
      }
      if (s.lastMatch != null) {
        final m = s.lastMatch!;
        ref.read(discoverControllerProvider.notifier).clearEvents();
        showMatchDialog(context, ref, m);
      }
    });

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ContentWidth(
          max: 520,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Row(
                  children: [
                    const OlfaLogo(size: 34),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l.navDiscover, style: t.h3.copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
                          if (ent != null)
                            Text(
                              ent.resetsAt == null
                                  ? l.likesLeftToday(ent.likesLeft)
                                  : '${l.likesLeftToday(ent.likesLeft)} · ${l.quotaResetsAt(MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(ent.resetsAt!)))}',
                              style: t.caption,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    // boost: one credit per plan interval (48 / 24 / 12 h), kept 3 days
                    const BoostButton(),
                    const SizedBox(width: 8),
                    // today's picks (free): a fixed set each day, new faces first
                    OlfaIconButton(icon: Icons.auto_awesome_outlined, tooltip: l.dailyPicks, style: OlfaIconStyle.soft, onPressed: () {
                      if (!_blockedWhilePending()) context.push(Routes.dailyPicks);
                    }),
                    const SizedBox(width: 8),
                    OlfaIconButton(icon: Icons.notifications_none_rounded, tooltip: l.screenNotifications, style: OlfaIconStyle.soft, onPressed: () => context.push(Routes.notifications)),
                    const SizedBox(width: 8),
                    Consumer(builder: (context, ref, _) {
                      final n = ref.watch(filtersProvider.select((f) => f.activeCount));
                      return Stack(clipBehavior: Clip.none, children: [
                        OlfaIconButton(icon: Icons.tune_rounded, tooltip: n == 0 ? l.screenSearch : '${l.screenSearch} · ${l.filtersCount(n)}', style: OlfaIconStyle.soft, onPressed: () {
                          if (!_blockedWhilePending()) context.pushOnce(Routes.search);
                        }),
                        if (n > 0) PositionedDirectional(top: -4, end: -4, child: CountBadge(count: n)),
                      ]);
                    }),
                  ],
                ),
              ),
              if (ent != null && !ent.accountActive)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: InkWell(
                    borderRadius: OlfaRadius.all(14),
                    onTap: () => showVerificationStatusSheet(context),
                    child: InfoBanner(accent: true, icon: Icons.hourglass_top_rounded, text: l.pendingDiscoverBanner),
                  ),
                ),
              Expanded(
                child: state.when(
                  skipLoadingOnReload: true,
                  loading: () => const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 0), child: OlfaSkeleton(height: double.infinity, radius: OlfaRadius.profileCard)),
                  error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(discoverControllerProvider)),
                  data: (s) {
                    final cur = s.current;
                    if (cur == null && s.fetchingMore) {
                      return const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 0), child: OlfaSkeleton(height: double.infinity, radius: OlfaRadius.profileCard));
                    }
                    if (cur == null && s.moreFailed != null) {
                      return ErrorState(error: s.moreFailed!, onRetry: () => ref.read(discoverControllerProvider.notifier).loadMore());
                    }
                    if (cur == null) {
                      return EmptyState(
                        icon: Icons.explore_outlined,
                        title: l.noMoreTitle,
                        body: l.noMoreBody,
                        action: PrimaryButton(label: l.adjustFilters, expand: false, onPressed: () {
                          if (!_blockedWhilePending()) context.push(Routes.search);
                        }),
                      );
                    }
                    if (adOnScreen) {
                      // Same frame, padding and action column as a profile card. The ad card
                      // has no swipe: its touches belong to the ad only; the column offers
                      // "Remove ads" and "Continue" in place of pass / like.
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(8, 6, 8, 12),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: IgnorePointer(
                                child: ExcludeSemantics(
                                  child: Transform.scale(scale: 0.95, child: ProfileCard(key: ValueKey('next-${cur.id}'), profile: cur, actionsInset: _kActionsInset)),
                                ),
                              ),
                            ),
                            Positioned.fill(child: DiscoveryAdCard(key: ObjectKey(ads.ad), ad: ads.ad!, actionsInset: _kActionsInset)),
                            PositionedDirectional(
                              start: 12,
                              bottom: 16,
                              child: _AdActionColumn(
                                onRemoveAds: () => context.push(Routes.plans),
                                onContinue: () => ref.read(discoveryAdsProvider.notifier).dismiss(),
                              ),
                            ),
                          ],
                        ),
                      );
                    }
                    return LayoutBuilder(
                      builder: (context, c) {
                        final vertical = _axis == Axis.vertical;
                        final dx = vertical ? 0.0 : _drag.dx;
                        // pulling down with nothing above: a short rubber band only
                        final dy = vertical ? (_drag.dy > 0 && s.previous == null ? _drag.dy * 0.25 : _drag.dy) : _drag.dy * 0.15;
                        final w = c.maxWidth;
                        final h = c.maxHeight - 18; // the card (padding 6 + 12)
                        _pageH = h;
                        final progress = (dx.abs() / (w * 0.3)).clamp(0.0, 1.0).toDouble();
                        // vertical: the neighbour is a full page that moves with the finger
                        // (next from below, previous from above); sideways: the next waits behind.
                        final neighbour = vertical ? (dy > 0 ? s.previous : (dy < 0 ? s.next : null)) : s.next;
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(8, 6, 8, 12),
                          child: Stack(
                            clipBehavior: vertical ? Clip.hardEdge : Clip.none,
                            children: [
                              if (neighbour != null)
                                Positioned.fill(
                                  child: vertical
                                      ? Transform.translate(
                                          offset: Offset(0, dy + (dy > 0 ? -1 : 1) * (h + _pageGap)),
                                          child: ExcludeSemantics(child: ProfileCard(key: ValueKey(neighbour.id), profile: neighbour, actionsInset: _kActionsInset)),
                                        )
                                      : Transform.scale(
                                          scale: 0.95 + 0.05 * progress,
                                          child: ExcludeSemantics(child: ProfileCard(key: ValueKey('next-${neighbour.id}'), profile: neighbour, actionsInset: _kActionsInset)),
                                        ),
                                ),
                              Positioned.fill(
                                child: Semantics(
                                  // the same as swiping up / down, for screen readers and switch access
                                  customSemanticsActions: {
                                    if (s.next != null) CustomSemanticsAction(label: l.nextProfile): () => _browse(next: true),
                                    if (s.previous != null) CustomSemanticsAction(label: l.previousProfile): () => _browse(next: false),
                                  },
                                  child: GestureDetector(
                                  onPanStart: _animating ? null : (_) => _axis = null,
                                  onPanUpdate: _animating
                                      ? null
                                      : (d) => setState(() {
                                            _drag += d.delta;
                                            if (_axis == null && _drag.distance > 12) {
                                              _axis = _drag.dy.abs() > _drag.dx.abs() * 1.2 ? Axis.vertical : Axis.horizontal;
                                            }
                                          }),
                                  onPanEnd: _animating
                                      ? null
                                      : (d) {
                                          final v = d.velocity.pixelsPerSecond;
                                          if (vertical) {
                                            if (dy < -h * 0.12 || v.dy < -500) {
                                              _browse(next: true);
                                            } else if (dy > h * 0.12 || v.dy > 500) {
                                              _browse(next: false);
                                            } else {
                                              _animateTo(Offset.zero, duration: const Duration(milliseconds: 180));
                                            }
                                          } else if (dx.abs() > w * 0.28 || v.dx.abs() > 900) {
                                            _decide((dx + v.dx / 10) > 0 ? SwipeKind.like : SwipeKind.pass);
                                          } else {
                                            _animateTo(Offset.zero);
                                          }
                                        },
                                  child: Transform.translate(
                                    offset: Offset(dx, dy),
                                    child: Transform.rotate(
                                      angle: reduceMotion(context) || vertical ? 0 : dx / w * 0.3,
                                      child: ProfileCard(
                                        key: ValueKey(cur.id),
                                        profile: cur,
                                        active: !vertical || dy.abs() < 4,
                                        likeOpacity: dx / 90,
                                        passOpacity: -dx / 90,
                                        actionsInset: _kActionsInset,
                                        onOpen: () => _open(cur),
                                      ),
                                    ),
                                  ),
                                ),
                                ),
                              ),
                              // Actions on the photo, in a column on the reading-start side
                              // (right in Arabic, left in English); the heart is lowest, nearest the thumb.
                              PositionedDirectional(
                                start: 12,
                                bottom: 16,
                                child: _ActionColumn(
                                  canUndo: !(state.valueOrNull?.history.isEmpty ?? true),
                                  onUndo: () {
                                    if (_blockedWhilePending()) return;
                                    if ((ent?.undosLeft ?? 0) <= 0) {
                                      showPaywall(context, PaywallReason.undos);
                                      return;
                                    }
                                    ref.read(discoverControllerProvider.notifier).undo();
                                  },
                                  complimentsLeft: ent?.complimentsLeft,
                                  onCompliment: () => _compliment(cur),
                                  onPass: () => _decide(SwipeKind.pass),
                                  onLike: () => _decide(SwipeKind.like),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              SizedBox(height: OlfaSize.navBarClearance(context)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The ad's column, in the same place and sizes as [_ActionColumn]:
/// "Remove ads" (small) and "Continue" (large, filled, nearest the thumb).
class _AdActionColumn extends StatelessWidget {
  const _AdActionColumn({required this.onRemoveAds, required this.onContinue});
  final VoidCallback onRemoveAds;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        OlfaIconButton(icon: Icons.workspace_premium_outlined, tooltip: l.adRemove, style: OlfaIconStyle.elevated, circle: true, size: 48, onPressed: onRemoveAds),
        const SizedBox(height: 12),
        OlfaIconButton(icon: Icons.arrow_forward_rounded, tooltip: l.adContinue, style: OlfaIconStyle.filled, circle: true, size: 62, onPressed: onContinue),
      ],
    );
  }
}

/// Space the card's details leave on the actions' side.
const double _kActionsInset = 70;

/// The card's actions, stacked on the photo: undo · compliment · pass · heart.
class _ActionColumn extends StatelessWidget {
  const _ActionColumn({required this.canUndo, required this.onUndo, required this.complimentsLeft, required this.onCompliment, required this.onPass, required this.onLike});
  final bool canUndo;
  final VoidCallback onUndo;
  final int? complimentsLeft;
  final VoidCallback onCompliment;
  final VoidCallback onPass;
  final VoidCallback onLike;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        OlfaIconButton(icon: Icons.undo_rounded, tooltip: l.undo, style: OlfaIconStyle.elevated, circle: true, size: 44, onPressed: canUndo ? onUndo : null),
        const SizedBox(height: 12),
        _ComplimentButton(left: complimentsLeft, onPressed: onCompliment),
        const SizedBox(height: 12),
        OlfaIconButton(icon: Icons.close_rounded, tooltip: l.pass, style: OlfaIconStyle.elevated, circle: true, size: 56, onPressed: onPass),
        const SizedBox(height: 12),
        OlfaIconButton(icon: Icons.favorite_rounded, tooltip: l.like, style: OlfaIconStyle.filled, circle: true, size: 62, onPressed: onLike),
      ],
    );
  }
}

class _ComplimentButton extends StatelessWidget {
  const _ComplimentButton({required this.left, required this.onPressed});
  final int? left;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Stack(clipBehavior: Clip.none, children: [
      OlfaIconButton(icon: Icons.auto_awesome_rounded, tooltip: l.sendCompliment, style: OlfaIconStyle.elevated, circle: true, size: 48, onPressed: onPressed),
      if (left != null)
        PositionedDirectional(
          top: -4,
          end: -4,
          child: CountBadge(count: left!, inverted: left! == 0),
        ),
    ]);
  }
}

/// Compose a compliment (2–300 characters, no contact details). Returns the text.
Future<String?> showComplimentSheet(BuildContext context, WidgetRef ref, UserProfile p) {
  final l = AppLocalizations.of(context);
  final ent = ref.read(entitlementsProvider).valueOrNull;
  final ctrl = TextEditingController();
  final contact = RegExp(r'(\+?\d[\d\s-]{7,})|@|https?://|www\.', caseSensitive: false);
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => StatefulBuilder(builder: (sheet, set) {
      final text = ctrl.text.trim();
      final err = contact.hasMatch(text) ? l.complimentNoContact : null;
      final left = ent?.complimentsLeft ?? 0;
      return Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: BorderRadius.circular(15)),
              child: const Icon(Icons.auto_awesome_rounded, color: OlfaColors.primary),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(l.complimentTitle(p.name), style: sheet.type.h3)),
          ]),
          const SizedBox(height: 10),
          Text(l.complimentBody, style: sheet.type.bodySmall.copyWith(color: OlfaColors.textMuted)),
          const SizedBox(height: 14),
          OlfaTextField(label: l.yourCompliment, hint: l.complimentHint, controller: ctrl, maxLines: 3, maxLength: 300, counter: true, error: err, onChanged: (_) => set(() {})),
          Text(
            ent == null ? '' : l.complimentsLeftMonth(left, ent.monthlyCompliments),
            style: sheet.type.caption.copyWith(color: left == 0 ? OlfaColors.primary : null),
          ),
          const SizedBox(height: 12),
          if (left == 0)
            PrimaryButton(label: l.upgradeForCompliments, icon: Icons.workspace_premium_outlined, onPressed: () {
              Navigator.of(sheet).pop();
              showPaywall(context, PaywallReason.compliments);
            })
          else
            PrimaryButton(label: l.sendWithLike, icon: Icons.favorite_rounded, onPressed: text.length < 2 || err != null ? null : () => Navigator.of(sheet).pop(text)),
        ]),
      );
    }),
  ).whenComplete(ctrl.dispose);
}
