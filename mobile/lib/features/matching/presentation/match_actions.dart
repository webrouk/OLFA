import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/routing/routes.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/models/models.dart';
import '../../messaging/data/messaging_repository_impl.dart';
import '../../subscriptions/application/entitlements_controller.dart';
import '../data/matching_repository_impl.dart';

/// Opens the chat with a match — or starts it — straight away: the Messages
/// tab is selected underneath and the chat opens on top, so the conversation is
/// in the list (first, as the newest) and Back lands there. Starting a chat uses
/// one daily start-credit; with none left the member is told and nothing opens.
/// Used by Matches (Likes › Matches), the "It's a match" card and the profile page.
Future<void> openMatchChat(BuildContext context, WidgetRef ref, MatchItem m) async {
  if (m.conversationId != null) {
    showChatOverMessages(context, ref, m.conversationId!);
    return;
  }
  final l = AppLocalizations.of(context);
  final ent = ref.read(entitlementsProvider).valueOrNull;
  if (ent != null && ent.messagesLeft <= 0) {
    showToast(context, l.quotaMessages);
    return;
  }
  try {
    final id = await ref.read(matchingRepositoryProvider).startConversation(m.id);
    ref.invalidate(matchesProvider);
    unawaited(ref.read(entitlementsProvider.notifier).refresh());
    if (context.mounted) showChatOverMessages(context, ref, id);
  } catch (e) {
    if (context.mounted) showToast(context, failureMessage(context, e));
  }
}

/// Messages tab underneath, the chat on top; the list is refreshed so the new
/// conversation is already there when the member goes back.
void showChatOverMessages(BuildContext context, WidgetRef ref, String conversationId) {
  ref.invalidate(conversationIndexProvider);
  final router = GoRouter.of(context);
  router.go(Routes.conversations);
  WidgetsBinding.instance.addPostFrameCallback((_) => router.push(Routes.chatWith(conversationId)));
}
