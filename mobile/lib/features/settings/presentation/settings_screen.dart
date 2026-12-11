import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/localization/locale_provider.dart';
import '../../../core/routing/routes.dart';
import '../../../core/media/media_prefs.dart';
import '../../../core/sound/sound_service.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/services/demo_backend.dart';
import '../../../core/security/biometric_gateway.dart';
import '../../authentication/presentation/app_lock.dart';
import 'app_version.dart';
import 'change_phone_screen.dart';
import '../../authentication/application/auth_controller.dart';
import '../../authentication/data/auth_repository_impl.dart';
import '../../authentication/presentation/auth_screens.dart' show biometricName;
import '../../people_map/presentation/map_screen.dart' show mapVisibilityLabel, showMapVisibilitySheet;
import '../../people_map/data/people_map_repository.dart' show peopleMapProvider;
import '../../location/application/location_refresher.dart';
import '../../messaging/presentation/chat_settings_sheet.dart' show showChatSettings;
import '../../../app/push_service.dart';
import '../data/settings_repository.dart';
import '../../../shared/components/labels.dart';
import '../../../shared/components/language_flag.dart';
import '../../../shared/components/verification_ticks.dart';
import '../../../shared/models/models.dart';
import '../../../shared/utils/text_fold.dart';
import '../../profile/application/profile_controllers.dart';
import '../../subscriptions/application/entitlements_controller.dart';

/// Push switches, saved on the server (it decides what to send); shown at once,
/// put back if the save fails.
class NotificationPrefs extends Notifier<NotifPrefs> {
  @override
  NotifPrefs build() {
    ref.read(settingsRepositoryProvider).notificationPrefs().then((p) => state = p).catchError((_) {});
    return const NotifPrefs();
  }

  void set({bool? matches, bool? likes, bool? messages, bool? suggestions, bool? previews}) {
    final before = state;
    state = state.copyWith(matches: matches, likes: likes, messages: messages, suggestions: suggestions, previews: previews);
    ref.read(settingsRepositoryProvider).setNotificationPrefs(state).then((p) => state = p).catchError((_) {
      state = before;
    });
  }
}

final notificationPrefsProvider = NotifierProvider<NotificationPrefs, NotifPrefs>(NotificationPrefs.new);

/// Settings, in focused sections (v0.31, regrouped in v0.60 for the Map and the
/// new chats). The hub shows who you are and your plan, a search over every
/// setting, one row per section with a live summary of what is set inside it,
/// then the account actions (sign out · take a break · delete):
///   You — account · privacy & safety · map & location
///   Staying in touch — notifications · chats & media · subscription
///   More — language · help · policies
/// Each section opens its own short page; search shows the matching settings in
/// place and they work there.
enum SettingsSection { account, subscription, privacy, map, notifications, media, language, help, legal }

/// One setting: where it lives, how to find it, and its tile.
class _Entry {
  const _Entry(this.section, this.title, this.keywords, this.tile);
  final SettingsSection section;
  final String title;
  final String keywords;
  final Widget tile;
}

IconData _sectionIcon(SettingsSection s) => switch (s) {
      SettingsSection.account => Icons.person_outline_rounded,
      SettingsSection.subscription => Icons.workspace_premium_outlined,
      SettingsSection.privacy => Icons.shield_outlined,
      SettingsSection.map => Icons.map_outlined,
      SettingsSection.notifications => Icons.notifications_none_rounded,
      SettingsSection.media => Icons.chat_bubble_outline_rounded,
      SettingsSection.language => Icons.language_rounded,
      SettingsSection.help => Icons.help_outline_rounded,
      SettingsSection.legal => Icons.gavel_rounded,
    };

String _sectionTitle(AppLocalizations l, SettingsSection s) => switch (s) {
      SettingsSection.account => l.setAccount,
      SettingsSection.subscription => l.sectionSubscription,
      SettingsSection.privacy => l.setPrivacySafety,
      SettingsSection.map => l.setMapLocation,
      SettingsSection.notifications => l.setNotifSounds,
      SettingsSection.media => l.setChatsMedia,
      SettingsSection.language => l.language,
      SettingsSection.help => l.setHelpSupport,
      SettingsSection.legal => l.setLegal,
    };

/// Every setting, built once per frame from the current state.
List<_Entry> _entries(BuildContext context, WidgetRef ref) {
  final l = AppLocalizations.of(context);
  final lang = ref.watch(localeProvider).languageCode;
  final np = ref.watch(notificationPrefsProvider);
  final plan = ref.watch(entitlementsProvider).valueOrNull?.plan;
  final sounds = ref.watch(soundsEnabledProvider);
  final media = ref.watch(mediaPrefsProvider);
  final langName = ref.read(localeProvider.notifier).choice == LanguageChoice.system
      ? '${l.languageSystem} · ${kNativeLanguageNames[lang] ?? 'English'}'
      : (kNativeLanguageNames[lang] ?? 'English');
  Widget sw(bool v, ValueChanged<bool> f) => Switch(value: v, onChanged: f);
  final privacy = ref.watch(privacyProvider).valueOrNull;
  final locAuto = ref.watch(locationAutoProvider);
  return [
    // account
    _Entry(SettingsSection.account, l.editProfile, 'profile photos bio name', OlfaListTile(icon: Icons.edit_outlined, title: l.editProfile, onTap: () => context.push(Routes.editProfile))),
    _Entry(SettingsSection.account, l.prefsTitleShort, 'partner preferences age country', OlfaListTile(icon: Icons.people_alt_outlined, title: l.prefsTitleShort, onTap: () => context.push(Routes.partnerPreferences))),
    _Entry(SettingsSection.account, l.accountManagement, 'family guardian manager', OlfaListTile(icon: Icons.family_restroom_rounded, title: l.accountManagement, onTap: () => context.push(Routes.accountManagement))),
    _Entry(SettingsSection.account, l.mobileNumberLabel, 'phone mobile number change', const _PhoneTile()),
    _Entry(SettingsSection.account, l.setSignIn, 'face id fingerprint biometric sign in', const _BiometricTile()),
    _Entry(SettingsSection.account, l.setSignIn, 'app lock face id fingerprint open', const AppLockTile()),
    // subscription
    _Entry(
        SettingsSection.subscription,
        l.currentPlan,
        'plan plus premium upgrade',
        OlfaListTile(
          icon: Icons.workspace_premium_outlined,
          title: l.currentPlan,
          subtitle: plan == null ? null : l.planLabel(plan),
          accent: true,
          onTap: () => context.push(Routes.plans),
        )),
    _Entry(SettingsSection.subscription, l.screenPayments, 'payments receipts invoices', OlfaListTile(icon: Icons.receipt_long_outlined, title: l.screenPayments, onTap: () => context.push(Routes.payments))),
    // privacy & safety
    _Entry(SettingsSection.privacy, l.screenPrivacy, 'visibility photos hide', OlfaListTile(icon: Icons.visibility_outlined, title: l.screenPrivacy, subtitle: l.setPrivacySub, onTap: () => context.push(Routes.privacy))),
    _Entry(SettingsSection.privacy, l.blockedUsers, 'block blocked', OlfaListTile(icon: Icons.block_rounded, title: l.blockedUsers, onTap: () => context.push(Routes.blockedUsers))),
    _Entry(SettingsSection.privacy, l.signedInDevices, 'devices sessions', OlfaListTile(icon: Icons.devices_rounded, title: l.signedInDevices, subtitle: l.signedInDevicesSub, onTap: () => context.push(Routes.devices))),
    // map & location
    _Entry(SettingsSection.map, l.mapPrivacyRow, 'map nearby location visibility hidden', OlfaListTile(icon: Icons.map_outlined, title: l.mapPrivacyRow, subtitle: mapVisibilityLabel(l, privacy?.mapVisibility ?? MapVisibility.nearby), onTap: () => showMapVisibilitySheet(context, ref))),
    _Entry(SettingsSection.map, l.locUpdateNow, 'location update gps area', OlfaListTile(icon: Icons.my_location_rounded, title: l.locUpdateNow, subtitle: l.locUpdateNowSub, onTap: () => _updateArea(context, ref))),
    _Entry(SettingsSection.map, l.locAuto, 'location automatic current area',
        OlfaListTile(icon: Icons.near_me_outlined, title: l.locAuto, subtitle: l.locAutoSub, onTap: () => ref.read(locationAutoProvider.notifier).set(!locAuto), trailing: sw(locAuto, (v) => ref.read(locationAutoProvider.notifier).set(v)))),
    _Entry(SettingsSection.map, l.showCity, 'city profile show',
        OlfaListTile(icon: Icons.location_city_outlined, title: l.showCity, onTap: privacy == null ? null : () => ref.read(privacyProvider.notifier).change(privacy.copyWith(showCity: !privacy.showCity)), trailing: sw(privacy?.showCity ?? true, privacy == null ? (_) {} : (v) => ref.read(privacyProvider.notifier).change(privacy.copyWith(showCity: v))))),
    // notifications & sounds
    _Entry(SettingsSection.notifications, l.notifMatches, 'push matches mutual',
        OlfaListTile(icon: Icons.chat_bubble_outline_rounded, title: l.notifMatches, subtitle: l.notifMatchesSub, onTap: () => ref.read(notificationPrefsProvider.notifier).set(matches: !np.matches), trailing: sw(np.matches, (v) => ref.read(notificationPrefsProvider.notifier).set(matches: v)))),
    _Entry(SettingsSection.notifications, l.notifLikes, 'push likes',
        OlfaListTile(icon: Icons.favorite_border_rounded, title: l.notifLikes, onTap: () => ref.read(notificationPrefsProvider.notifier).set(likes: !np.likes), trailing: sw(np.likes, (v) => ref.read(notificationPrefsProvider.notifier).set(likes: v)))),
    _Entry(SettingsSection.notifications, l.notifMessages, 'push messages chat',
        OlfaListTile(icon: Icons.mark_chat_unread_outlined, title: l.notifMessages, subtitle: l.notifMessagesSub, onTap: () => ref.read(notificationPrefsProvider.notifier).set(messages: !np.messages), trailing: sw(np.messages, (v) => ref.read(notificationPrefsProvider.notifier).set(messages: v)))),
    _Entry(SettingsSection.notifications, l.notifPreviews, 'push preview name text lock screen',
        OlfaListTile(icon: Icons.short_text_rounded, title: l.notifPreviews, subtitle: l.notifPreviewsSub, onTap: () => ref.read(notificationPrefsProvider.notifier).set(previews: !np.previews), trailing: sw(np.previews, (v) => ref.read(notificationPrefsProvider.notifier).set(previews: v)))),
    _Entry(SettingsSection.notifications, l.notifSuggestions, 'push picks suggestions new members',
        OlfaListTile(icon: Icons.auto_awesome_outlined, title: l.notifSuggestions, subtitle: l.notifSuggestionsSub, onTap: () => ref.read(notificationPrefsProvider.notifier).set(suggestions: !np.suggestions), trailing: sw(np.suggestions, (v) => ref.read(notificationPrefsProvider.notifier).set(suggestions: v)))),
    _Entry(
        SettingsSection.notifications,
        l.inAppSounds,
        'sound sounds tone',
        OlfaListTile(
          icon: Icons.music_note_outlined,
          title: l.inAppSounds,
          subtitle: l.inAppSoundsSub,
          onTap: () => ref.read(soundsEnabledProvider.notifier).set(!sounds),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: l.previewSound, icon: const Icon(Icons.play_circle_outline_rounded), onPressed: () => ref.read(soundServiceProvider).play(OlfaSound.notification)),
            sw(sounds, (v) => ref.read(soundsEnabledProvider.notifier).set(v)),
          ]),
        )),
    // chats & media
    _Entry(SettingsSection.media, l.chatSettingsTitle, 'chat enter send text size previews sounds',
        OlfaListTile(icon: Icons.tune_rounded, title: l.chatSettingsTitle, subtitle: l.chatSettingsRowSub, onTap: () => showChatSettings(context))),
    _Entry(SettingsSection.media, l.readReceipts, 'read receipts seen',
        OlfaListTile(icon: Icons.done_all_rounded, title: l.readReceipts, subtitle: l.readReceiptsSub, onTap: privacy == null ? null : () => ref.read(privacyProvider.notifier).change(privacy.copyWith(readReceipts: !privacy.readReceipts)), trailing: sw(privacy?.readReceipts ?? true, privacy == null ? (_) {} : (v) => ref.read(privacyProvider.notifier).change(privacy.copyWith(readReceipts: v))))),
    _Entry(SettingsSection.media, l.autoplayVideos, 'video autoplay play',
        OlfaListTile(icon: Icons.play_circle_outline_rounded, title: l.autoplayVideos, subtitle: l.autoplayVideosSub, onTap: () => ref.read(mediaPrefsProvider.notifier).setAutoplay(!media.autoplay), trailing: sw(media.autoplay, (v) => ref.read(mediaPrefsProvider.notifier).setAutoplay(v)))),
    _Entry(SettingsSection.media, l.dataSaver, 'data saver mobile data video quality',
        OlfaListTile(icon: Icons.data_saver_on_rounded, title: l.dataSaver, subtitle: l.dataSaverSub, onTap: () => ref.read(mediaPrefsProvider.notifier).setDataSaver(!media.dataSaver), trailing: sw(media.dataSaver, (v) => ref.read(mediaPrefsProvider.notifier).setDataSaver(v)))),
    // language
    _Entry(SettingsSection.language, l.language, 'language arabic english french', OlfaListTile(icon: Icons.translate_rounded, title: l.language, subtitle: langName, onTap: () => context.push(Routes.languageSettings))),
    // help
    _Entry(SettingsSection.help, l.screenHelp, 'help faq questions', OlfaListTile(icon: Icons.help_outline_rounded, title: l.screenHelp, onTap: () => context.push(Routes.help))),
    _Entry(SettingsSection.help, l.contactSupport, 'support ticket contact', OlfaListTile(icon: Icons.support_agent_rounded, title: l.contactSupport, onTap: () => context.push(Routes.newTicket))),
    // legal
    _Entry(SettingsSection.legal, l.terms, 'terms conditions', OlfaListTile(icon: Icons.description_outlined, title: l.terms, onTap: () => context.push(Routes.terms))),
    _Entry(SettingsSection.legal, l.privacyPolicy, 'privacy policy data', OlfaListTile(icon: Icons.shield_outlined, title: l.privacyPolicy, onTap: () => context.push(Routes.privacyPolicy))),
    _Entry(SettingsSection.legal, l.communityPolicy, 'community guidelines', OlfaListTile(icon: Icons.groups_outlined, title: l.communityPolicy, onTap: () => context.push(Routes.communityGuidelines))),
    _Entry(SettingsSection.legal, l.childSafetyStandards, 'child safety', OlfaListTile(icon: Icons.child_care_outlined, title: l.childSafetyStandards, onTap: () => context.push(Routes.childSafety))),
    _Entry(SettingsSection.legal, l.deleteHowTitle, 'delete account data', OlfaListTile(icon: Icons.info_outline_rounded, title: l.deleteHowTitle, onTap: () => context.push(Routes.deleteAccountInfo))),
  ];
}

/// "Update my location": a fresh precise fix, rounded to ~1 km, sent now.
/// Without permission yet, the location step asks for it (with its explanation).
Future<void> _updateArea(BuildContext context, WidgetRef ref) async {
  final l = AppLocalizations.of(context);
  final sent = await ref.read(locationRefresherProvider).refresh(force: true);
  if (!context.mounted) return;
  if (sent) {
    ref.invalidate(peopleMapProvider);
    showToast(context, l.locUpdated);
  } else {
    context.push(Routes.location);
  }
}

/// The one-line summary under each section: what is set inside it.
String _summary(BuildContext context, WidgetRef ref, SettingsSection s) {
  final l = AppLocalizations.of(context);
  final np = ref.watch(notificationPrefsProvider);
  final sounds = ref.watch(soundsEnabledProvider);
  final plan = ref.watch(entitlementsProvider).valueOrNull?.plan;
  final lang = ref.watch(localeProvider).languageCode;
  return switch (s) {
    SettingsSection.account => l.setAccountSub,
    SettingsSection.subscription => plan == null ? l.setSubscriptionSub : '${l.currentPlan}: ${l.planLabel(plan)}',
    SettingsSection.privacy => l.setPrivacySafetySub,
    SettingsSection.map => mapVisibilityLabel(l, ref.watch(privacyProvider).valueOrNull?.mapVisibility ?? MapVisibility.nearby),
    SettingsSection.notifications => l.setNotifOn(np.onCount + (sounds ? 1 : 0) + (np.previews ? 1 : 0), 6),
    SettingsSection.media => l.setChatsMediaSub,
    SettingsSection.language => kNativeLanguageNames[lang] ?? 'English',
    SettingsSection.help => l.setHelpSub,
    SettingsSection.legal => l.setLegalSub,
  };
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});
  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _search = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final all = _entries(context, ref);
    final q = foldForPicker(_q.trim());
    final hits = q.isEmpty ? const <_Entry>[] : all.where((e) => foldForPicker('${e.title} ${e.keywords} ${_sectionTitle(l, e.section)}').contains(q)).toList();
    final sections = [for (final s in SettingsSection.values) if (all.any((e) => e.section == s)) s];

    return Scaffold(
      appBar: AppBar(title: Text(l.screenSettings)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        children: [
          const _AccountHeader(),
          const SizedBox(height: 14),
          TextField(
            controller: _search,
            onChanged: (v) => setState(() => _q = v),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: l.setSearch,
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _q.isEmpty
                  ? null
                  : IconButton(
                      tooltip: l.clear,
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => setState(() {
                            _search.clear();
                            _q = '';
                          })),
            ),
          ),
          if (q.isNotEmpty) ...[
            // matching settings, working in place, under their section's name
            if (hits.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Text(l.setNoMatch, textAlign: TextAlign.center, style: context.type.bodyMedium.copyWith(color: OlfaColors.textMuted)),
              ),
            for (final s in sections)
              if (hits.any((e) => e.section == s)) ...[
                SectionLabel(_sectionTitle(l, s), top: 18),
                TileGroup(children: [for (final e in hits.where((e) => e.section == s)) e.tile]),
              ],
          ] else ...[
            const SizedBox(height: 6),
            for (final group in const [
              [SettingsSection.account, SettingsSection.privacy, SettingsSection.map],
              [SettingsSection.notifications, SettingsSection.media, SettingsSection.subscription],
              [SettingsSection.language, SettingsSection.help, SettingsSection.legal],
            ]) ...[
              const SizedBox(height: 14),
              TileGroup(children: [
                for (final s in group)
                  if (sections.contains(s))
                    OlfaListTile(
                      icon: _sectionIcon(s),
                      title: _sectionTitle(l, s),
                      subtitle: _summary(context, ref, s),
                      accent: s == SettingsSection.subscription,
                      onTap: () => context.push(Routes.settingsSection(s.name)),
                    ),
              ]),
            ],
            SectionLabel(l.setAccountActions),
            TileGroup(children: [
              OlfaListTile(
                icon: Icons.logout_rounded,
                title: l.signOut,
                showChevron: false,
                onTap: () async {
                  final ok = await showConfirmation(context, title: l.signOutConfirm, body: l.signOutBody, confirmLabel: l.signOut, icon: Icons.logout_rounded);
                  if (!ok) return;
                  await ref.read(pushServiceProvider).stop(); // this phone stops receiving alerts
                  await ref.read(authRepositoryProvider).logout(); // revokes this device's session
                  if (context.mounted) context.go(Routes.splash);
                },
              ),
              OlfaListTile(icon: Icons.pause_circle_outline_rounded, title: l.freezeAccount, subtitle: l.freezeAccountSub, showChevron: false, onTap: () => _freeze(context, ref)),
              OlfaListTile(icon: Icons.delete_outline_rounded, title: l.deleteAccount, danger: true, showChevron: false, onTap: () => _delete(context, ref)),
            ]),
            const SizedBox(height: 18),
            // version, build, release date and updates (no hard-coded number)
            const AppVersionCard(),
          ],
        ],
      ),
    );
  }
  Future<void> _freeze(BuildContext context, WidgetRef ref) async {
    final l = AppLocalizations.of(context);
    final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (_) => const _FreezeSheet());
    if (ok != true || !context.mounted) return;
    try {
      await ref.read(settingsRepositoryProvider).freeze();
      if (context.mounted) {
        showToast(context, l.frozenDone);
        context.go(Routes.frozen);
      }
    } catch (e) {
      if (context.mounted) showToast(context, failureMessage(context, e));
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    // Offer a break first: everything stays, including the subscription.
    final choice = await showModalBottomSheet<String>(context: context, isScrollControlled: true, builder: (_) => const _FreezeSheet(beforeDelete: true));
    if (!context.mounted || choice == null) return;
    if (choice == 'freeze') {
      try {
        await ref.read(settingsRepositoryProvider).freeze();
        if (context.mounted) context.go(Routes.frozen);
      } catch (e) {
        if (context.mounted) showToast(context, failureMessage(context, e));
      }
      return;
    }
    final reason = await showModalBottomSheet<String?>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _DeleteSheet(),
    );
    if (reason == null || !context.mounted) return;
    try {
      await ref.read(settingsRepositoryProvider).requestDeletion(reason.isEmpty ? null : reason);
      if (!context.mounted) return;
      final l = AppLocalizations.of(context);
      ref.invalidate(demoBackendProvider);
      showToast(context, l.deletionScheduled);
      context.go(Routes.splash);
    } catch (e) {
      if (context.mounted) showToast(context, failureMessage(context, e));
    }
  }
}


/// Who you are and your plan, at the top of Settings.
class _AccountHeader extends ConsumerWidget {
  const _AccountHeader();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final me = ref.watch(myProfileProvider).valueOrNull;
    final plan = ref.watch(entitlementsProvider).valueOrNull?.plan;
    return Material(
      color: OlfaColors.white,
      shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(20), side: const BorderSide(color: OlfaColors.gray)),
      child: InkWell(
        borderRadius: OlfaRadius.all(20),
        onTap: () => context.go(Routes.myProfile),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            OlfaAvatar(size: 52, url: me?.mainPhoto?.thumbUrl),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(child: Text(me?.name ?? '', style: context.type.h3, overflow: TextOverflow.ellipsis)),
                  if (me != null) ...[const SizedBox(width: 6), VerificationMark(profile: me)],
                ]),
                Text(l.setViewProfile, style: context.type.caption),
              ]),
            ),
            if (plan != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: plan == PlanCode.free ? OlfaColors.gray : OlfaColors.primary, borderRadius: OlfaRadius.all(OlfaRadius.chip)),
                child: Text(l.planLabel(plan), style: context.type.caption.copyWith(fontWeight: FontWeight.w700, color: plan == PlanCode.free ? OlfaColors.black : OlfaColors.white)),
              ),
          ]),
        ),
      ),
    );
  }
}

/// One section of Settings on its own page.
class SettingsSectionScreen extends ConsumerWidget {
  const SettingsSectionScreen({super.key, required this.section});
  final SettingsSection section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final items = _entries(context, ref).where((e) => e.section == section).toList();
    final note = switch (section) {
      SettingsSection.notifications => l.setNotifNote,
      SettingsSection.privacy => l.setPrivacyNote,
      SettingsSection.language => l.languageNote,
      _ => null,
    };
    return Scaffold(
      appBar: AppBar(title: Text(_sectionTitle(l, section))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          TileGroup(children: [for (final e in items) e.tile]),
          if (note != null) Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 0), child: Text(note, style: context.type.caption)),
        ],
      ),
    );
  }
}

class _DeleteSheet extends StatefulWidget {
  const _DeleteSheet();
  @override
  State<_DeleteSheet> createState() => _DeleteSheetState();
}

class _DeleteSheetState extends State<_DeleteSheet> {
  String? _why;
  bool _understood = false;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final reasons = {'found': l.leaveFound, 'no_fit': l.leaveNoFit, 'break': l.leaveBreak, 'other': l.leaveOther};
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(18)),
              child: const Icon(Icons.delete_outline_rounded, color: OlfaColors.primary, size: 26),
            ),
            const SizedBox(height: 14),
            Text(l.deleteAccount, style: t.h2),
            const SizedBox(height: 8),
            Text(l.deleteBody, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted)),
            const SizedBox(height: 16),
            Text(l.leaveReason, style: t.inputLabel),
            const SizedBox(height: 8),
            ChoiceWrap<String>(options: reasons.keys.toList(), label: (k) => reasons[k]!, isSelected: (k) => _why == k, onTap: (k) => setState(() => _why = k)),
            const SizedBox(height: 14),
            OlfaCheck(value: _understood, onChanged: (v) => setState(() => _understood = v), label: l.deleteUnderstand),
            const SizedBox(height: 16),
            PrimaryButton(label: l.deletePermanently, onPressed: _understood ? () => Navigator.of(context).pop(_why ?? '') : null),
            const SizedBox(height: 8),
            SecondaryButton(label: l.cancel, onPressed: () => Navigator.of(context).pop()),
          ],
        ),
      ),
    );
  }
}

/// "Take a break instead": freeze keeps data, matches, chats and subscription.
class _FreezeSheet extends StatelessWidget {
  const _FreezeSheet({this.beforeDelete = false});
  final bool beforeDelete;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    Widget point(IconData i, String s) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(i, size: 19, color: OlfaColors.primary), const SizedBox(width: 10), Expanded(child: Text(s, style: t.bodyMedium))]),
        );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(18)),
            child: const Icon(Icons.pause_circle_outline_rounded, color: OlfaColors.primary, size: 28),
          ),
          const SizedBox(height: 14),
          Text(beforeDelete ? l.freezeInsteadTitle : l.freezeAccount, style: t.h2),
          const SizedBox(height: 8),
          Text(l.freezeIntro, style: t.bodyMedium.copyWith(color: OlfaColors.textMuted)),
          const SizedBox(height: 16),
          point(Icons.visibility_off_outlined, l.freezePointHidden),
          point(Icons.inventory_2_outlined, l.freezePointData),
          point(Icons.workspace_premium_outlined, l.freezePointSubscription),
          point(Icons.login_rounded, l.freezePointReturn),
          const SizedBox(height: 8),
          PrimaryButton(label: l.freezeConfirm, icon: Icons.pause_rounded, onPressed: () => Navigator.of(context).pop(beforeDelete ? 'freeze' : true)),
          const SizedBox(height: 8),
          if (beforeDelete)
            SecondaryButton(label: l.continueToDelete, onPressed: () => Navigator.of(context).pop('delete'))
          else
            SecondaryButton(label: l.cancel, onPressed: () => Navigator.of(context).pop(false)),
        ]),
      ),
    );
  }
}

/// Shown while the account is frozen (also after signing in to a frozen account).
class FrozenAccountScreen extends ConsumerStatefulWidget {
  const FrozenAccountScreen({super.key});
  @override
  ConsumerState<FrozenAccountScreen> createState() => _FrozenAccountScreenState();
}

class _FrozenAccountScreenState extends ConsumerState<FrozenAccountScreen> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            const Spacer(),
            Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(color: OlfaColors.primaryTint(), borderRadius: OlfaRadius.all(36)),
              child: const Icon(Icons.pause_circle_outline_rounded, size: 52, color: OlfaColors.primary),
            ),
            const SizedBox(height: 22),
            Text(l.frozenTitle, style: context.type.h1, textAlign: TextAlign.center),
            const SizedBox(height: 10),
            Text(l.frozenBody, style: context.type.bodyMedium.copyWith(color: OlfaColors.textMuted), textAlign: TextAlign.center),
            const Spacer(),
            PrimaryButton(
              label: l.reactivate,
              loading: _busy,
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      try {
                        await ref.read(settingsRepositoryProvider).unfreeze();
                        if (context.mounted) context.go(Routes.discover);
                      } catch (e) {
                        if (context.mounted) showToast(context, failureMessage(context, e));
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
            ),
            const SizedBox(height: 8),
            SecondaryButton(label: l.screenSettings, onPressed: () => context.push(Routes.settings)),
          ]),
        ),
      ),
    );
  }
}

/// Language: follow the device (default, matches iOS per-app language and
/// Android 13+ app languages) or choose Arabic / English / French inside the
/// app. A device in any other language gets English.
class LanguageSettingsScreen extends ConsumerWidget {
  const LanguageSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    ref.watch(localeProvider);
    final choice = ref.read(localeProvider.notifier).choice;
    Widget opt(LanguageChoice c, String title, String? sub) => OlfaListTile(
          icon: c == LanguageChoice.system ? Icons.phone_iphone_rounded : Icons.translate_rounded,
          leading: c == LanguageChoice.system ? null : SizedBox(width: 38, child: Center(child: LanguageFlag(c.name, width: 34))),
          title: title,
          subtitle: sub,
          showChevron: false,
          trailing: Icon(choice == c ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: choice == c ? OlfaColors.primary : OlfaColors.textDisabled),
          onTap: () => ref.read(localeProvider.notifier).choose(c),
        );
    return Scaffold(
      appBar: AppBar(title: Text(l.language)),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 28), children: [
        TileGroup(children: [
          opt(LanguageChoice.system, l.languageSystem, l.languageSystemSub),
          for (final c in const [LanguageChoice.ar, LanguageChoice.en, LanguageChoice.fr, LanguageChoice.es])
            opt(c, kNativeLanguageNames[c.name]!, languageNameIn(langOf(context), c.name)),
        ]),
        const SizedBox(height: 12),
        Text(l.languageNote, style: context.type.caption),
      ]),
    );
  }
}

/// Face ID / fingerprint sign-in for this device (shown only where the device has it).
/// Mobile number (masked) → change it with a code sent to the new number.
class _PhoneTile extends ConsumerWidget {
  const _PhoneTile();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final p = ref.watch(myPhoneProvider).valueOrNull;
    return OlfaListTile(
      icon: Icons.phone_iphone_rounded,
      title: l.mobileNumberLabel,
      subtitle: p == null ? l.changePhoneTitle : maskPhone(p.e164, p.iso),
      onTap: () => context.push(Routes.changePhone),
    );
  }
}

class _BiometricTile extends ConsumerStatefulWidget {
  const _BiometricTile();
  @override
  ConsumerState<_BiometricTile> createState() => _BiometricTileState();
}

class _BiometricTileState extends ConsumerState<_BiometricTile> {
  bool _busy = false;

  Future<void> _set(bool on, String name) async {
    final l = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      if (on) {
        if (!await ref.read(biometricGatewayProvider).authenticate(l.bioReason)) return;
        await ref.read(authRepositoryProvider).enableBiometric();
        if (mounted) showToast(context, l.bioOn(name));
      } else {
        await ref.read(authRepositoryProvider).disableBiometric();
        if (mounted) showToast(context, l.bioOff(name));
      }
    } catch (e) {
      if (mounted) showToast(context, failureMessage(context, e));
    } finally {
      ref.invalidate(biometricStatusProvider);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final st = ref.watch(biometricStatusProvider).valueOrNull;
    if (st == null || st.kind == BiometricKind.none) return const SizedBox.shrink();
    final name = biometricName(l, st.kind);
    return OlfaListTile(
      icon: st.kind == BiometricKind.face ? Icons.face_retouching_natural_rounded : Icons.fingerprint_rounded,
      title: l.signInWith(name),
      subtitle: l.bioSettingSub,
      onTap: _busy ? null : () => _set(!st.enabled, name),
      trailing: Switch(value: st.enabled, onChanged: _busy ? null : (v) => _set(v, name)),
    );
  }
}
