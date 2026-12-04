import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/failure.dart';
import '../../../core/localization/bidi_text.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/routes.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/components/labels.dart';
import '../../../shared/models/models.dart';
import '../../../shared/utils/text_fold.dart';
import '../../settings/presentation/report_sheet.dart';
import '../application/chat_controller.dart';
import '../application/chat_prefs.dart';
import '../../matching/data/matching_repository_impl.dart';
import '../../matching/presentation/match_actions.dart';
import 'chat_settings_sheet.dart';
import '../data/messaging_repository_impl.dart';
import '../../../shared/components/verification_ticks.dart';
import '../../../core/routing/navigation.dart';

/// 18 — Messages: search, Archive and Unmatched shortcuts, the plan's
/// visible-conversation meter, consultation chats, expiry chips and the
/// locked rows past the plan's limit.
class ConversationsScreen extends ConsumerStatefulWidget {
  const ConversationsScreen({super.key});
  @override
  ConsumerState<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends ConsumerState<ConversationsScreen> {
  final _search = TextEditingController();
  String _q = ''; // debounced query sent to the server
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String v) {
    setState(() {}); // local name filter updates on every keystroke
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () => setState(() => _q = v.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final online = ref.watch(connectionProvider);
    final ix = ref.watch(conversationIndexProvider);
    final counts = ix.valueOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.screenConversations),
        automaticallyImplyLeading: false,
        actions: [
          OlfaIconButton(icon: Icons.tune_rounded, tooltip: l.chatSettingsTitle, onPressed: () => showChatSettings(context)),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          if (!online) OfflineBar(text: l.offlineBanner),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(20, 4, 14, 10),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  onChanged: _onSearch,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: l.searchNamesMessages,
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: l.clear,
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () {
                              _search.clear();
                              _onSearch('');
                            },
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _HeaderShortcut(
                icon: Icons.inventory_2_outlined,
                label: l.screenArchive,
                // only what needs attention: unread archived chats
                count: counts?.section(ConversationSection.archive).where((c) => c.unread > 0).length ?? 0,
                onTap: () => context.pushOnce(Routes.archive),
              ),
              _HeaderShortcut(
                icon: Icons.link_off_rounded,
                label: l.screenUnmatched,
                // a re-match request waiting for my answer
                count: counts?.section(ConversationSection.unmatched).where((c) => c.canAnswerRematch).length ?? 0,
                onTap: () => context.pushOnce(Routes.unmatched),
              ),
            ]),
          ),
          Expanded(
            child: AsyncView<ConversationIndex>(
              value: ix,
              onRetry: () => ref.invalidate(conversationIndexProvider),
              data: (ix) {
                // archived consultation chats live in the Archive screen
                final consult = ix.section(ConversationSection.consultation).where((c) => c.consultState != ConsultChatState.archived).toList();
                final inbox = ix.section(ConversationSection.inbox);
                final locked = ix.lockedIn(ConversationSection.inbox);
                final typed = _search.text.trim();
                if (typed.length >= 2) return _SearchResults(query: _q.isEmpty ? typed : _q, typed: typed, index: ix);
                if (consult.isEmpty && inbox.isEmpty && locked.isEmpty) {
                  return EmptyState(
                    icon: Icons.chat_bubble_outline_rounded,
                    title: l.noChatsTitle,
                    body: l.noChatsBody,
                    action: PrimaryButton(label: l.screenMatches, expand: false, onPressed: () => context.go(Routes.matches)),
                  );
                }
                // Lazy list: only the rows on screen are built, however long the inbox.
                // Consultation chats and member chats are labelled when both exist.
                final both = consult.isNotEmpty && inbox.isNotEmpty;
                return RefreshIndicator(
                  color: OlfaColors.primary,
                  onRefresh: () => ref.refresh(conversationIndexProvider.future),
                  child: CustomScrollView(slivers: [
                    SliverToBoxAdapter(child: _MatchesStrip(index: ix)),
                    SliverToBoxAdapter(child: _PlanMeter(index: ix)),
                    if (both) SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: SectionLabel(l.screenConsultations, top: 8))),
                    SliverList.builder(itemCount: consult.length, itemBuilder: (_, i) => ConversationTile(key: ValueKey(consult[i].id), conversation: consult[i])),
                    if (both) SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: SectionLabel(l.screenConversations, top: 12))),
                    SliverList.builder(itemCount: inbox.length, itemBuilder: (_, i) => ConversationTile(key: ValueKey(inbox[i].id), conversation: inbox[i])),
                    SliverPadding(
                    padding: EdgeInsets.only(bottom: OlfaSize.navBarClearance(context)),
                    sliver: SliverList.list(children: [
                      if (locked.isNotEmpty) ...[
                        Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: SectionLabel(l.lockedConversationsTitle)),
                        for (final _ in locked.take(4)) const LockedConversationTile(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                          child: InfoBanner(
                            accent: true,
                            icon: Icons.workspace_premium_outlined,
                            text: '${l.lockedConversationsCount(locked.length)}. ${l.lockedLimitBody(ix.visibleLimit)}',
                            trailing: TextButton(onPressed: () => context.push(Routes.plans), child: Text(l.upgrade)),
                          ),
                        ),
                      ],
                      Padding(
                        padding: const EdgeInsets.fromLTRB(28, 16, 28, 20),
                        child: Text(l.retentionNote, textAlign: TextAlign.center, style: context.type.caption),
                      ),
                    ]),
                    ),
                  ]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Your matches in one row above the chats: new matches (no chat yet) first
/// with a burgundy ring and a dot, then matches with unread messages (burgundy
/// ring), then the rest (light ring). A tap opens the chat — or starts it, with
/// the same confirmation and daily credit as the Matches page. Hidden when
/// there are no matches. Names are one line under a fixed 64-pt column, so the
/// row never shifts; it scrolls sideways with the same 20-pt inset as the list.
class _MatchesStrip extends ConsumerWidget {
  const _MatchesStrip({required this.index});
  final ConversationIndex index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final all = ref.watch(matchesProvider).valueOrNull ?? const <MatchItem>[];
    if (all.isEmpty) return const SizedBox.shrink();
    final unread = {for (final c in index.visible) if (c.unread > 0) c.id};
    int rank(MatchItem m) => m.conversationId == null ? 0 : (unread.contains(m.conversationId) ? 1 : 2);
    final list = [...all]..sort((a, b) {
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : b.createdAt.compareTo(a.createdAt);
      });
    final shown = list.take(15).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: SectionLabel(
          l.screenMatches,
          top: 2,
          trailing: TextButton(onPressed: () => context.go(Routes.matches), child: Text(l.seeAllMatches)),
        ),
      ),
      SizedBox(
        height: 96,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          itemCount: shown.length,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (context, i) {
            final m = shown[i];
            final r = rank(m);
            final isNew = r == 0;
            return Semantics(
              button: true,
              label: isNew ? '${m.peer.name}, ${l.newMatchTag}' : m.peer.name,
              excludeSemantics: true,
              child: PressScale(
                child: InkWell(
                  borderRadius: OlfaRadius.all(14),
                  onTap: () => openMatchChat(context, ref, m),
                  child: SizedBox(
                    width: 64,
                    child: Column(children: [
                      Stack(clipBehavior: Clip.none, children: [
                        Container(
                          padding: const EdgeInsets.all(2.5),
                          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: r < 2 ? OlfaColors.primary : OlfaColors.gray, width: 2)),
                          child: Opacity(opacity: m.paused ? 0.55 : 1, child: OlfaAvatar(size: 54, url: m.peer.mainPhoto?.thumbUrl)),
                        ),
                        if (isNew)
                          PositionedDirectional(
                            top: 1,
                            end: 1,
                            child: Container(
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(color: OlfaColors.primary, shape: BoxShape.circle, border: Border.all(color: OlfaColors.white, width: 2.5)),
                            ),
                          ),
                      ]),
                      const SizedBox(height: 6),
                      Text(
                        m.peer.name.split(' ').first,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: t.caption.copyWith(color: OlfaColors.black, fontWeight: isNew ? FontWeight.w700 : FontWeight.w500),
                      ),
                    ]),
                  ),
                ),
              ),
            );
          },
        ),
      ),
      const SizedBox(height: 6),
    ]);
  }
}

/// Archive — inbox + archive share the plan's limit.
class ArchiveScreen extends ConsumerWidget {
  const ArchiveScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    return _SectionScreen(
      title: l.screenArchive,
      note: l.archiveNote,
      icon: Icons.inventory_2_outlined,
      section: ConversationSection.archive,
      emptyTitle: l.archiveEmpty,
      emptyBody: l.archiveEmptyBody,
    );
  }
}

/// Unmatched — unlimited; deleted a month after the unmatch.
class UnmatchedScreen extends ConsumerWidget {
  const UnmatchedScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    return _SectionScreen(
      title: l.screenUnmatched,
      note: l.unmatchedNote,
      icon: Icons.link_off_rounded,
      section: ConversationSection.unmatched,
      emptyTitle: l.unmatchedEmpty,
      emptyBody: l.unmatchedEmptyBody,
    );
  }
}

enum _SectionFilter { all, unread, expiring }

/// Archive / Unmatched: search (names here and now; message text on the
/// server, limited to this section), filters (all · unread · expiring soon),
/// a one-line summary, then the rows with their deletion countdown.
class _SectionScreen extends ConsumerStatefulWidget {
  const _SectionScreen({required this.title, required this.note, required this.icon, required this.section, required this.emptyTitle, required this.emptyBody});
  final String title, note, emptyTitle, emptyBody;
  final IconData icon;
  final ConversationSection section;

  @override
  ConsumerState<_SectionScreen> createState() => _SectionScreenState();
}

class _SectionScreenState extends ConsumerState<_SectionScreen> {
  final _search = TextEditingController();
  String _q = ''; // debounced query sent to the server
  Timer? _debounce;
  _SectionFilter _filter = _SectionFilter.all;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String v) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _q = v.trim());
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: AsyncView<ConversationIndex>(
        value: ref.watch(conversationIndexProvider),
        onRetry: () => ref.invalidate(conversationIndexProvider),
        data: (ix) {
          final all = [
            ...ix.section(widget.section),
            // archived consultation chats (same 30-day rule) sit with the archived member chats
            if (widget.section == ConversationSection.archive) ...ix.section(ConversationSection.consultation).where((c) => c.consultState == ConsultChatState.archived),
          ];
          final locked = ix.lockedIn(widget.section);
          if (all.isEmpty && locked.isEmpty) return EmptyState(icon: widget.icon, title: widget.emptyTitle, body: widget.emptyBody);
          final typed = _search.text.trim();
          final searching = typed.length >= 2;
          final filtered = all.where((c) => switch (_filter) {
                _SectionFilter.all => true,
                _SectionFilter.unread => c.unread > 0,
                _SectionFilter.expiring => c.expiringSoon,
              });
          final rows = searching ? filtered.where((c) => foldedContains(c.title, typed)).toList() : filtered.toList();
          // message text: server search, kept to the conversations of this section
          final ids = {for (final c in all) c.id};
          final res = searching && _q.length >= 2 ? ref.watch(chatSearchProvider(_q)) : null;
          final byId = {for (final c in all) c.id: c};
          final messages = (res?.valueOrNull?.messages ?? const <ChatMessage>[]).where((m) => ids.contains(m.conversationId)).toList();
          final expiring = all.where((c) => c.expiringSoon).length;
          final unread = all.where((c) => c.unread > 0).length;
          return RefreshIndicator(
            color: OlfaColors.primary,
            onRefresh: () => ref.refresh(conversationIndexProvider.future),
            child: CustomScrollView(slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: TextField(
                    controller: _search,
                    onChanged: _onSearch,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: l.searchNamesMessages,
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: l.clear,
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                _search.clear();
                                _onSearch('');
                              },
                            ),
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: ChoiceWrap<_SectionFilter>(
                    options: _SectionFilter.values,
                    label: (f) => switch (f) {
                      _SectionFilter.all => '${l.all} · ${all.length}',
                      _SectionFilter.unread => '${l.unreadFilter} · $unread',
                      _SectionFilter.expiring => '${l.expiringFilter} · $expiring',
                    },
                    isSelected: (f) => _filter == f,
                    onTap: (f) => setState(() => _filter = f),
                  ),
                ),
              ),
              if (!searching)
                SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 10), child: InfoBanner(icon: widget.icon, text: widget.note))),
              if (res?.isLoading ?? false) const SliverToBoxAdapter(child: LinearProgressIndicator(minHeight: 2, color: OlfaColors.primary, backgroundColor: OlfaColors.gray)),
              if (searching && rows.isNotEmpty) SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: SectionLabel(l.searchPeople, top: 4))),
              SliverList.builder(itemCount: rows.length, itemBuilder: (_, i) => ConversationTile(key: ValueKey(rows[i].id), conversation: rows[i])),
              if (messages.isNotEmpty) ...[
                SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: SectionLabel(l.searchMessages))),
                SliverList.builder(
                  itemCount: messages.length,
                  itemBuilder: (_, i) {
                    final m = messages[i];
                    return InkWell(
                      onTap: () => context.pushOnce(Routes.chatWith(m.conversationId)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Icon(Icons.chat_bubble_outline_rounded, size: 20, color: OlfaColors.primary),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Expanded(child: Text(byId[m.conversationId]?.title ?? '', style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
                                Text(shortTime(context, m.sentAt), style: t.caption),
                              ]),
                              const SizedBox(height: 2),
                              _Highlighted(text: (m.fromMe ? '${l.you}: ' : '') + m.body, query: _q),
                            ]),
                          ),
                        ]),
                      ),
                    );
                  },
                ),
              ],
              if (rows.isEmpty && messages.isEmpty && !(res?.isLoading ?? false))
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(children: [
                      Text(searching ? l.noResultsFor(typed) : l.noConversationsFiltered, textAlign: TextAlign.center, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted)),
                      if (_filter != _SectionFilter.all) TextButton(onPressed: () => setState(() => _filter = _SectionFilter.all), child: Text(l.showAll)),
                    ]),
                  ),
                ),
              if (!searching && _filter == _SectionFilter.all)
                SliverPadding(
                  padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
                  sliver: SliverList.builder(itemCount: locked.length, itemBuilder: (_, __) => const LockedConversationTile()),
                )
              else
                SliverToBoxAdapter(child: SizedBox(height: 24 + MediaQuery.paddingOf(context).bottom)),
            ]),
          );
        },
      ),
    );
  }
}

class _HeaderShortcut extends StatelessWidget {
  const _HeaderShortcut({required this.icon, required this.label, required this.count, required this.onTap});
  final IconData icon;
  final String label;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: count > 0 ? '$label, $count' : label,
      button: true,
      excludeSemantics: true,
      child: Stack(clipBehavior: Clip.none, children: [
        OlfaIconButton(icon: icon, tooltip: label, style: OlfaIconStyle.soft, size: 48, onPressed: onTap),
        if (count > 0)
          PositionedDirectional(
            top: -3,
            end: -3,
            child: CountBadge(count: count),
          ),
      ]),
    );
  }
}

/// "3/5 conversations on your plan" with a thin meter.
class _PlanMeter extends ConsumerWidget {
  const _PlanMeter({required this.index});
  final ConversationIndex index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final total = index.count(ConversationSection.inbox) + index.count(ConversationSection.archive);
    final unlimited = index.visibleLimit < 0;
    final used = unlimited ? total : total.clamp(0, index.visibleLimit);
    final ratio = unlimited ? 1.0 : (index.visibleLimit == 0 ? 1.0 : (total / index.visibleLimit).clamp(0.0, 1.0).toDouble());
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: OlfaColors.white, border: Border.all(color: OlfaColors.gray), borderRadius: OlfaRadius.all(14)),
        child: Row(children: [
          const Icon(Icons.chat_bubble_outline_rounded, size: 16, color: OlfaColors.primary),
          const SizedBox(width: 8),
          Text(l.conversationsOnPlan('$used', unlimited ? '∞' : '${index.visibleLimit}'), style: context.type.bodySmall.copyWith(fontWeight: FontWeight.w500)),
          const SizedBox(width: 10),
          Expanded(
            child: ClipRRect(
              borderRadius: OlfaRadius.all(4),
              child: LinearProgressIndicator(value: ratio, minHeight: 5, color: OlfaColors.primary, backgroundColor: OlfaColors.gray),
            ),
          ),
        ]),
      ),
    );
  }
}

/// One conversation row: who, when, the last message (with my ticks, or
/// "typing…"), unread count and countdowns. Swipe toward the start to archive
/// (or restore); long-press for the full menu.
class ConversationTile extends ConsumerWidget {
  const ConversationTile({super.key, required this.conversation});
  final Conversation conversation;

  Future<bool> _swipe(BuildContext context, WidgetRef ref) async {
    final l = AppLocalizations.of(context);
    final c = conversation;
    final actions = ref.read(conversationActionsProvider);
    final messenger = ScaffoldMessenger.of(context);
    final archived = c.section == ConversationSection.archive || c.consultState == ConsultChatState.archived;
    HapticFeedback.mediumImpact();
    try {
      await (archived ? actions.restore(c.id) : actions.archive(c.id));
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(archived ? l.restored : l.archived),
          action: SnackBarAction(label: l.undo, onPressed: () => unawaited((archived ? actions.archive(c.id) : actions.restore(c.id)).catchError((_) {}))),
        ));
    } on Failure catch (e) {
      if (context.mounted) showToast(context, failureMessage(context, e));
    }
    return false; // the list reloads from the server; the row is not removed by hand
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final c = conversation;
    final unread = c.unread > 0 && !c.isUnmatched;
    final typing = !c.isUnmatched && ref.watch(typingConversationsProvider.select((s) => s.contains(c.id)));
    final days = c.expiresAt == null ? null : daysUntil(c.expiresAt!).clamp(0, 99).toInt();
    // ended consultation chats always show their countdown; member chats only near the end
    final showCountdown = days != null && (c.isConsultation || c.expiringSoon);
    final previewStyle = t.bodySmall.copyWith(color: unread ? OlfaColors.black : OlfaColors.textMuted, fontWeight: unread ? FontWeight.w600 : FontWeight.w400);

    Widget preview() {
      if (typing) return Text(l.typing, maxLines: 1, style: t.bodySmall.copyWith(color: OlfaColors.primary, fontWeight: FontWeight.w600));
      if (c.isUnmatched) {
        final text = switch (c.rematch?.status) {
          RematchStatus.pending => c.rematch!.byMe ? l.rematchWaiting(c.title) : l.rematchIncoming(c.title),
          RematchStatus.declined => l.rematchDeclined,
          _ => (c.unmatchedByMe ?? false) ? l.unmatchedByYou : l.unmatchedByThem(c.title),
        };
        return Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: previewStyle);
      }
      final (IconData? icon, String text) = switch (c.lastMessageKind) {
        MessageKind.voice => (Icons.mic_none_rounded, l.voiceMessageShort),
        MessageKind.compat => (Icons.join_inner_rounded, l.compatResultPreview),
        MessageKind.image => (Icons.photo_outlined, (c.lastMessage ?? '').isEmpty ? l.photoMessageShort : c.lastMessage!),
        _ => (null, (c.lastMessage ?? '').isEmpty ? (c.isConsultation ? l.consultationChatNote : l.saySalam) : c.lastMessage!),
      };
      final mine = c.lastFromMe && c.lastAt != null;
      // "Message previews" off (chat settings): the list never shows what was written
      if (!ref.watch(chatPrefsProvider.select((p) => p.showPreviews)) && c.lastAt != null && c.lastMessageKind != MessageKind.compat) {
        return Row(children: [
          if (mine && c.lastStatus != null) ...[MessageTicks(status: c.lastStatus!, size: 16), const SizedBox(width: 3)],
          Flexible(child: Text(unread ? l.chatPreviewHiddenNew : l.chatPreviewHidden, maxLines: 1, overflow: TextOverflow.ellipsis, style: previewStyle)),
        ]);
      }
      return Row(children: [
        if (mine && c.lastStatus != null) ...[MessageTicks(status: c.lastStatus!, size: 16), const SizedBox(width: 3)],
        if (icon != null) ...[Icon(icon, size: 16, color: previewStyle.color), const SizedBox(width: 3)],
        Flexible(
          child: Text(
            text.replaceAll('\n', ' '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textDirection: firstStrongDirection(text),
            style: previewStyle,
          ),
        ),
      ]);
    }

    final row = InkWell(
      onTap: () => context.pushOnce(Routes.chatWith(c.id)),
      onLongPress: () => c.isConsultation ? showConsultChatMenu(context, ref, c) : showConversationMenu(context, ref, c),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(children: [
          if (c.peer != null)
            OlfaAvatar(size: 56, url: c.peer!.mainPhoto?.thumbUrl, online: c.peer!.online && !c.isUnmatched)
          else
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: OlfaColors.primaryTint(), shape: BoxShape.circle),
              child: const Icon(Icons.support_agent_rounded, color: OlfaColors.primary),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(
                    c.title,
                    overflow: TextOverflow.ellipsis,
                    style: t.bodyMedium.copyWith(fontWeight: unread ? FontWeight.w700 : FontWeight.w600, color: c.isUnmatched ? OlfaColors.textMuted : null),
                  ),
                ),
                if (c.peer != null) ...[const SizedBox(width: 6), VerificationMark(profile: c.peer!, size: 15)],
                if (c.isConsultation) ...[const SizedBox(width: 6), OlfaTag(l.consultationTag, style: OlfaTagStyle.accent)],
                const Spacer(),
                if (c.lastAt != null)
                  Text(
                    shortTime(context, c.lastAt!),
                    style: t.caption.copyWith(color: unread ? OlfaColors.primary : null, fontWeight: unread ? FontWeight.w700 : null),
                  ),
              ]),
              const SizedBox(height: 3),
              Row(children: [
                Expanded(child: preview()),
                if (showCountdown) ...[
                  const SizedBox(width: 8),
                  OlfaTag(c.isConsultation ? l.consultDaysLeft(days) : l.expiresShort(days), style: c.expiringSoon ? OlfaTagStyle.accent : OlfaTagStyle.neutral, icon: Icons.schedule_rounded),
                ],
                if (c.isUnmatched && c.rematch?.status == RematchStatus.pending) ...[
                  const SizedBox(width: 8),
                  OlfaTag(l.rematchPendingTag, style: OlfaTagStyle.accent),
                ],
                if (unread)
                  Container(
                    margin: const EdgeInsetsDirectional.only(start: 8),
                    constraints: const BoxConstraints(minWidth: 22),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: OlfaColors.primary, borderRadius: OlfaRadius.all(11)),
                    child: Text(
                      c.unread > 99 ? '99+' : '${c.unread}',
                      textAlign: TextAlign.center,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(color: OlfaColors.white, fontSize: 11.5, fontWeight: FontWeight.w700, fontFamily: 'Montserrat', height: 1.35),
                    ),
                  ),
              ]),
            ]),
          ),
        ]),
      ),
    );

    // one spoken line: name, unread, typing or the last message, time
    final semantics = Semantics(
      container: true,
      button: true,
      label: [
        c.title,
        if (unread) l.unreadCount(c.unread),
        if (typing) l.typing,
      ].join(', '),
      child: row,
    );
    final canSwipe = c.section == ConversationSection.inbox || c.section == ConversationSection.archive || c.isConsultation;
    if (!canSwipe) return semantics;
    final archived = c.section == ConversationSection.archive || c.consultState == ConsultChatState.archived;
    return Dismissible(
      key: ValueKey('swipe-${c.id}'),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) => _swipe(context, ref),
      background: Container(
        color: OlfaColors.black,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        alignment: AlignmentDirectional.centerEnd,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(archived ? Icons.unarchive_outlined : Icons.inventory_2_outlined, color: OlfaColors.white),
          const SizedBox(width: 8),
          Text(archived ? l.restoreAction : l.archiveAction, style: t.bodySmall.copyWith(color: OlfaColors.white, fontWeight: FontWeight.w600)),
        ]),
      ),
      child: semantics,
    );
  }
}

/// Sent ✓ · delivered ✓✓ · read ✓✓ in burgundy — the same marks as in the chat.
class MessageTicks extends StatelessWidget {
  const MessageTicks({super.key, required this.status, this.size = 15});
  final MessageStatus status;
  final double size;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final (icon, color, label) = switch (status) {
      MessageStatus.read => (Icons.done_all_rounded, OlfaColors.primary, l.msgRead),
      MessageStatus.delivered => (Icons.done_all_rounded, OlfaColors.textMuted, l.msgDelivered),
      MessageStatus.sent => (Icons.check_rounded, OlfaColors.textMuted, l.msgSent),
      MessageStatus.failed => (Icons.error_outline_rounded, OlfaColors.primary, l.notSentRetry),
      _ => (Icons.schedule_rounded, OlfaColors.textMuted, l.sending),
    };
    return Semantics(label: label, child: Icon(icon, size: size, color: color));
  }
}

/// A row past the plan's limit: no name, photo or preview reach the device.
class LockedConversationTile extends StatelessWidget {
  const LockedConversationTile({super.key});
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return InkWell(
      onTap: () => context.push(Routes.plans),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(children: [
          Container(
            width: 56,
            height: 56,
            decoration: const BoxDecoration(color: OlfaColors.gray, shape: BoxShape.circle),
            child: Icon(Icons.lock_outline_rounded, color: OlfaColors.textMuted),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.hiddenConversation, style: context.type.bodyMedium.copyWith(fontWeight: FontWeight.w500, color: OlfaColors.textMuted)),
              const SizedBox(height: 6),
              Container(height: 10, width: 140, decoration: BoxDecoration(color: OlfaColors.gray, borderRadius: OlfaRadius.all(5))),
            ]),
          ),
          const Icon(Icons.workspace_premium_outlined, color: OlfaColors.primary, size: 20),
        ]),
      ),
    );
  }
}

/// Archive / restore / unmatch / report for a match conversation.
Future<void> showConversationMenu(BuildContext context, WidgetRef ref, Conversation c) async {
  final l = AppLocalizations.of(context);
  final actions = ref.read(conversationActionsProvider);
  final messenger = ScaffoldMessenger.of(context);
  Future<void> run(Future<void> Function() op, String done) async {
    try {
      await op();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(done)));
    } on Failure catch (e) {
      if (context.mounted) showToast(context, failureMessage(context, e));
    }
  }

  await showModalBottomSheet<void>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 12), child: Text(c.title, style: sheet.type.h3)),
          TileGroup(children: [
            if (c.section == ConversationSection.inbox)
              OlfaListTile(
                icon: Icons.inventory_2_outlined,
                title: l.archiveAction,
                showChevron: false,
                onTap: () {
                  Navigator.of(sheet).pop();
                  run(() => actions.archive(c.id), l.archived);
                },
              ),
            if (c.section == ConversationSection.archive)
              OlfaListTile(
                icon: Icons.unarchive_outlined,
                title: l.restoreAction,
                showChevron: false,
                onTap: () {
                  Navigator.of(sheet).pop();
                  run(() => actions.restore(c.id), l.restored);
                },
              ),
            if (!c.isUnmatched)
              OlfaListTile(
                icon: Icons.link_off_rounded,
                title: l.unmatchAction,
                danger: true,
                showChevron: false,
                onTap: () async {
                  Navigator.of(sheet).pop();
                  final ok = await showConfirmation(context, title: l.unmatchConfirmTitle(c.title), body: l.unmatchConfirmBody, confirmLabel: l.unmatchAction, icon: Icons.link_off_rounded, destructive: true);
                  if (ok) await run(() => actions.unmatch(c.id), l.unmatchedDone);
                },
              ),
            if (c.peer != null)
              OlfaListTile(
                icon: Icons.flag_outlined,
                title: l.reportAction,
                showChevron: false,
                onTap: () {
                  Navigator.of(sheet).pop();
                  showReportSheet(context, ref, c.peer!);
                },
              ),
          ]),
        ]),
      ),
    ),
  );
}

class OfflineBar extends StatelessWidget {
  const OfflineBar({super.key, required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        color: OlfaColors.black,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(children: [
          const Icon(Icons.wifi_off_rounded, size: 16, color: OlfaColors.white),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: context.type.bodySmall.copyWith(color: OlfaColors.white))),
        ]),
      );
}

/// Instant results while typing: conversations whose name matches (searched
/// locally and on the server) and messages whose text matches (server, all
/// unlocked conversations, including archived ones).
class _SearchResults extends ConsumerWidget {
  const _SearchResults({required this.query, required this.typed, required this.index});

  /// Debounced query sent to the server.
  final String query;

  /// What is in the field right now: names are filtered locally on every key.
  final String typed;
  final ConversationIndex index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final res = ref.watch(chatSearchProvider(query));
    final byId = {for (final c in index.visible) c.id: c};
    final serverNames = res.valueOrNull?.conversationIds ?? const <String>[];
    // Arabic-aware: "احمد" finds "أحمد", "ساره" finds "سارة" (same folding as the server).
    final local = index.visible.where((c) => foldedContains(c.title, typed)).toList();
    final names = <Conversation>[
      ...local,
      ...serverNames.map((id) => byId[id]).whereType<Conversation>().where((c) => !local.contains(c)),
    ];
    final messages = res.valueOrNull?.messages ?? const <ChatMessage>[];
    final waiting = res.isLoading && !res.hasValue;
    return ListView(
      padding: EdgeInsets.only(bottom: OlfaSize.navBarClearance(context)),
      children: [
        if (res.isLoading) const LinearProgressIndicator(minHeight: 2, color: OlfaColors.primary, backgroundColor: OlfaColors.gray),
        if (names.isNotEmpty) ...[
          Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: SectionLabel(l.searchPeople, top: 8)),
          for (final c in names) ConversationTile(conversation: c),
        ],
        if (messages.isNotEmpty) ...[
          Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: SectionLabel(l.searchMessages)),
          for (final m in messages)
            InkWell(
              onTap: () => context.pushOnce(Routes.chatWith(m.conversationId)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.chat_bubble_outline_rounded, size: 20, color: OlfaColors.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text(byId[m.conversationId]?.title ?? '', style: t.bodyMedium.copyWith(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
                        Text(shortTime(context, m.sentAt), style: t.caption),
                      ]),
                      const SizedBox(height: 2),
                      _Highlighted(text: (m.fromMe ? '${l.you}: ' : '') + m.body, query: query),
                    ]),
                  ),
                ]),
              ),
            ),
        ],
        if (res.hasError && messages.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: InfoBanner(
              icon: Icons.wifi_off_rounded,
              text: failureMessage(context, res.error!),
              trailing: TextButton(onPressed: () => ref.invalidate(chatSearchProvider(query)), child: Text(l.retry)),
            ),
          ),
        if (!waiting && !res.hasError && names.isEmpty && messages.isEmpty)
          Padding(padding: const EdgeInsets.all(32), child: Text(l.noResultsFor(typed), textAlign: TextAlign.center, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted))),
      ],
    );
  }
}

/// The matching part of a message preview in bold burgundy.
class _Highlighted extends StatelessWidget {
  const _Highlighted({required this.text, required this.query});
  final String text;
  final String query;
  @override
  Widget build(BuildContext context) {
    final base = context.type.bodySmall.copyWith(color: OlfaColors.textMuted);
    final m = foldedMatch(text, query); // indexes into the original text
    if (m == null) return Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: base);
    // keep the match visible in long messages
    final start = m.start > 40 ? m.start - 30 : 0;
    final pre = (start > 0 ? '…' : '') + text.substring(start, m.start);
    return Text.rich(
      TextSpan(style: base, children: [
        TextSpan(text: pre),
        TextSpan(text: text.substring(m.start, m.end), style: const TextStyle(color: OlfaColors.primary, fontWeight: FontWeight.w700)),
        TextSpan(text: text.substring(m.end)),
      ]),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}


/// Archive / move back for a consultation chat (the 30-day rule is the same in both places).
Future<void> showConsultChatMenu(BuildContext context, WidgetRef ref, Conversation c) async {
  final l = AppLocalizations.of(context);
  final actions = ref.read(conversationActionsProvider);
  final archived = c.consultState == ConsultChatState.archived;
  await showModalBottomSheet<void>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 12), child: Text(c.title, style: sheet.type.h3)),
          TileGroup(children: [
            OlfaListTile(
              icon: archived ? Icons.unarchive_outlined : Icons.inventory_2_outlined,
              title: archived ? l.consultRestoreAction : l.consultArchiveAction,
              showChevron: false,
              onTap: () async {
                Navigator.of(sheet).pop();
                try {
                  await (archived ? actions.restore(c.id) : actions.archive(c.id));
                  if (context.mounted) showToast(context, archived ? l.restored : l.archived);
                } on Failure catch (e) {
                  if (context.mounted) showToast(context, failureMessage(context, e));
                }
              },
            ),
          ]),
          Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 0), child: Text(l.consultRetentionNote, style: sheet.type.caption)),
        ]),
      ),
    ),
  );
}
