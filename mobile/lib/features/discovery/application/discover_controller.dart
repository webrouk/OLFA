import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/failure.dart';
import '../../../shared/models/models.dart';
import '../../subscriptions/application/entitlements_controller.dart';
import '../data/discovery_repository_impl.dart';
import '../domain/swipe_use_cases.dart';

class DiscoverState {
  const DiscoverState({
    this.queue = const [],
    this.history = const [],
    this.browsed = const [],
    this.inFlight = const {},
    this.lastFailure,
    this.lastMatch,
    this.fetchingMore = false,
    this.moreFailed,
  });

  /// The last "load more" failed (offline, server error): an empty queue then
  /// shows a retry, not "no more profiles".
  final Failure? moreFailed;

  /// More suggestions are on the way: an empty queue shows a loading card,
  /// not "no more profiles".
  final bool fetchingMore;

  final List<UserProfile> queue; // queue.first is the visible card
  final List<({UserProfile profile, SwipeKind kind})> history; // for undo

  /// Scrolled past (swipe up) without a decision: a swipe down brings the last
  /// one back. Free on every plan — no like, pass or undo is spent.
  final List<UserProfile> browsed;
  final Set<String> inFlight; // double-submission guard
  final Failure? lastFailure; // one-shot, cleared by the UI
  final MatchItem? lastMatch; // one-shot, cleared by the UI

  UserProfile? get current => queue.isEmpty ? null : queue.first;
  UserProfile? get next => queue.length > 1 ? queue[1] : null;
  UserProfile? get previous => browsed.isEmpty ? null : browsed.last;

  DiscoverState copyWith({
    List<UserProfile>? queue,
    List<({UserProfile profile, SwipeKind kind})>? history,
    List<UserProfile>? browsed,
    Set<String>? inFlight,
    Failure? Function()? lastFailure,
    MatchItem? Function()? lastMatch,
    bool? fetchingMore,
    Failure? Function()? moreFailed,
  }) =>
      DiscoverState(
        queue: queue ?? this.queue,
        history: history ?? this.history,
        browsed: browsed ?? this.browsed,
        inFlight: inFlight ?? this.inFlight,
        lastFailure: lastFailure != null ? lastFailure() : this.lastFailure,
        lastMatch: lastMatch != null ? lastMatch() : this.lastMatch,
        fetchingMore: fetchingMore ?? this.fetchingMore,
        moreFailed: moreFailed != null ? moreFailed() : this.moreFailed,
      );
}

/// Active filters for discovery. Applying them reloads the queue; the server
/// rejects paid filters for free plans (see [EntitlementRequiredFailure]).
class FiltersController extends Notifier<DiscoverFilters> {
  @override
  DiscoverFilters build() => const DiscoverFilters();
  /// Unchanged filters keep the current queue (no reload, no lost cards).
  void set(DiscoverFilters f) {
    if (f != state) state = f;
  }
  void reset() => state = const DiscoverFilters();
}

final filtersProvider = NotifierProvider<FiltersController, DiscoverFilters>(FiltersController.new);

class DiscoverController extends AsyncNotifier<DiscoverState> {
  final _seen = <String>{};

  /// Bumped on every (re)load: late answers from an older search are dropped.
  int _generation = 0;

  @override
  Future<DiscoverState> build() async {
    final filters = ref.watch(filtersProvider);
    _generation++;
    _seen.clear();
    final list = await ref.read(discoveryRepositoryProvider).suggestions(filters);
    return DiscoverState(queue: _dedupe(list));
  }

  List<UserProfile> _dedupe(List<UserProfile> l) => [for (final p in l) if (_seen.add(p.id)) p];

  /// Optimistic swipe: the card leaves immediately; on failure it returns to
  /// the top of the queue and the failure is surfaced once.
  Future<void> swipe(SwipeKind kind, {String? compliment}) async {
    final s = state.valueOrNull;
    final p = s?.current;
    if (s == null || p == null || s.inFlight.contains(p.id)) return;
    final ent = ref.read(entitlementsProvider).valueOrNull;
    if (kind == SwipeKind.like && ent != null && ent.likesLeft <= 0) {
      state = AsyncData(s.copyWith(lastFailure: () => const QuotaExceededFailure('likes')));
      return;
    }

    state = AsyncData(s.copyWith(
      queue: s.queue.sublist(1),
      // decided: no longer one to scroll back to
      browsed: s.browsed.where((x) => x.id != p.id).toList(),
      inFlight: {...s.inFlight, p.id},
      history: [...s.history, (profile: p, kind: kind)],
    ));
    if (kind == SwipeKind.like) {
      ref.read(entitlementsProvider.notifier).applyLocal((e) => e.copyWith(likesUsed: e.likesUsed + 1, complimentsUsed: compliment == null ? null : e.complimentsUsed + 1));
    }
    _prefetchIfLow();

    final gen = _generation;
    try {
      final match = await ref.read(swipeUseCaseProvider).call(kind, p.id, ent ?? _fallbackEnt(), compliment: compliment);
      final cur = state.valueOrNull;
      if (cur == null) return;
      // A match is shown even if the filters changed meanwhile; the queue is not touched.
      state = AsyncData(cur.copyWith(inFlight: {...cur.inFlight}..remove(p.id), lastMatch: match == null ? null : () => match));
    } on AlreadyActedFailure {
      final cur = state.valueOrNull;
      if (cur != null) state = AsyncData(cur.copyWith(inFlight: {...cur.inFlight}..remove(p.id)));
    } on Failure catch (f) {
      final cur = state.valueOrNull;
      if (kind == SwipeKind.like) ref.read(entitlementsProvider.notifier).refresh();
      if (cur == null) return;
      state = AsyncData(cur.copyWith(
        // Back on top only in the same search; after a filter change it may not match any more.
        queue: gen == _generation && !cur.queue.any((x) => x.id == p.id) ? [p, ...cur.queue] : cur.queue,
        inFlight: {...cur.inFlight}..remove(p.id),
        history: [...cur.history]..removeWhere((h) => h.profile.id == p.id),
        lastFailure: () => f,
      ));
    }
  }

  Future<void> undo() async {
    final s = state.valueOrNull;
    if (s == null || s.history.isEmpty) return;
    final last = s.history.last;
    final ent = ref.read(entitlementsProvider).valueOrNull ?? _fallbackEnt();
    try {
      await ref.read(undoUseCaseProvider).call(last.profile.id, ent);
      final cur = state.valueOrNull;
      if (cur != null) {
        state = AsyncData(cur.copyWith(
          queue: [last.profile, ...cur.queue.where((x) => x.id != last.profile.id)],
          history: [...cur.history]..removeWhere((h) => h.profile.id == last.profile.id),
        ));
      }
      await ref.read(entitlementsProvider.notifier).refresh();
    } on Failure catch (f) {
      final cur = state.valueOrNull;
      if (cur != null) state = AsyncData(cur.copyWith(lastFailure: () => f));
    }
  }

  /// Swipe up: the next profile, deciding nothing on this one (free on every
  /// plan; nothing is sent). It stays undecided and may be suggested again later.
  void browseNext() {
    final s = state.valueOrNull;
    final p = s?.current;
    if (s == null || p == null || s.queue.length < 2 && !s.fetchingMore) return;
    final kept = [...s.browsed.where((x) => x.id != p.id), p];
    state = AsyncData(s.copyWith(queue: s.queue.sublist(1), browsed: kept.length > 50 ? kept.sublist(kept.length - 50) : kept));
    _prefetchIfLow();
  }

  /// Swipe down: back to the profile scrolled past before — free, not an undo.
  void browsePrevious() {
    final s = state.valueOrNull;
    if (s == null || s.browsed.isEmpty) return;
    final p = s.browsed.last;
    state = AsyncData(s.copyWith(queue: [p, ...s.queue.where((x) => x.id != p.id)], browsed: s.browsed.sublist(0, s.browsed.length - 1)));
  }

  void clearEvents() {
    final s = state.valueOrNull;
    if (s != null) state = AsyncData(s.copyWith(lastFailure: () => null, lastMatch: () => null));
  }

  /// Next page while 4 cards are left (their photos are already downloading),
  /// one request at a time; results for an older search are dropped. The server
  /// never repeats a profile it showed in the last day, so asking again is the
  /// next page; [_seen] also drops repeats within this session.
  Future<void> _prefetchIfLow({bool force = false}) async {
    final s = state.valueOrNull;
    if (s == null || s.fetchingMore || (!force && s.queue.length > 4)) return;
    final gen = _generation;
    final filters = ref.read(filtersProvider);
    state = AsyncData(s.copyWith(fetchingMore: true, moreFailed: () => null));
    try {
      final more = await ref.read(discoveryRepositoryProvider).suggestions(filters);
      final cur = state.valueOrNull;
      if (cur != null && gen == _generation) state = AsyncData(cur.copyWith(queue: [...cur.queue, ..._dedupe(more)], fetchingMore: false));
    } on Failure catch (f) {
      final cur = state.valueOrNull;
      if (cur != null && gen == _generation) state = AsyncData(cur.copyWith(fetchingMore: false, moreFailed: () => f));
    } finally {
      final cur = state.valueOrNull;
      if (cur != null && cur.fetchingMore && gen == _generation) state = AsyncData(cur.copyWith(fetchingMore: false));
    }
  }

  /// "Try again" on the empty card after a failed page.
  Future<void> loadMore() => _prefetchIfLow(force: true);

  Entitlements _fallbackEnt() => const Entitlements(
        plan: PlanCode.free, dailyLikes: 1, likesUsed: 0, dailyMessages: 0, messagesUsed: 0,
        dailyUndos: 0, undosUsed: 0, advancedFilters: false, seeWhoLikedYou: false, incognito: false,
      );
}

final discoverControllerProvider = AsyncNotifierProvider<DiscoverController, DiscoverState>(DiscoverController.new);
