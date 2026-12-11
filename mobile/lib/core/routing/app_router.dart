import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/authentication/presentation/auth_screens.dart';
import '../../features/profile/presentation/account_for_screen.dart';
import '../../features/profile/presentation/account_management_screen.dart';
import '../../features/discovery/presentation/daily_picks_screen.dart';
import '../../features/discovery/presentation/discover_screen.dart';
import '../../features/discovery/presentation/search_filters_screen.dart';
import '../../features/legal/legal_content.dart';
import '../../features/profile/presentation/profile_sections.dart';
import '../../features/legal/legal_screens.dart';
import '../../features/likes/presentation/heart_screen.dart';
import '../../features/location/presentation/location_screen.dart';
import '../../features/messaging/presentation/chat_screen.dart';
import '../../features/messaging/presentation/conversations_screen.dart';
import '../../features/notifications/presentation/notifications_screen.dart';
import '../../features/onboarding/presentation/onboarding_screens.dart';
import '../../features/people_map/presentation/map_screen.dart';
import '../../features/payments/presentation/payment_history_screen.dart';
import '../../features/profile/presentation/edit_profile_screen.dart';
import '../../features/profile/presentation/my_profile_screen.dart';
import '../../features/profile/presentation/profile_details_screen.dart';
import '../../features/profile/presentation/setup_screens.dart';
import '../../features/settings/presentation/privacy_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/subscriptions/presentation/plans_screen.dart';
import '../../features/support/presentation/help_screen.dart';
import '../../features/support/presentation/support_thread_screen.dart';
import '../../features/account/closed_account_screen.dart';
import '../security/account_restriction.dart';
import '../../features/verification/presentation/selfie_screen.dart';
import '../theme/olfa_spacing.dart';
import '../widgets/floating_nav_bar.dart';
import '../widgets/layout.dart';
import '../widgets/olfa_logo.dart';
import 'nav_badges.dart';
import 'navigation.dart';
import '../../shared/models/models.dart';
import '../localization/generated/app_localizations.dart';
import 'routes.dart';
import '../../features/settings/presentation/change_phone_screen.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

/// A full-screen page above the tabs (readable width on tablets).
GoRoute _root(String path, Widget Function(GoRouterState s) build) =>
    GoRoute(parentNavigatorKey: rootNavigatorKey, path: path, builder: (_, s) => AdaptivePage(child: build(s)));

/// The first page of a tab: kept alive by the shell, with its own scroll-to-top.
GoRoute _tab(int index, String path, Widget page) =>
    GoRoute(path: path, builder: (_, __) => TabRoot(tab: index, child: AdaptivePage(child: page)));

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: Routes.splash,
    refreshListenable: accountRestriction,
    redirect: (context, state) {
      final loc = state.matchedLocation;
      // A closed account only sees the closed-account screen (and the legal pages).
      if (accountRestriction.value != null) {
        return loc == Routes.closed || loc.startsWith('/legal/') ? null : Routes.closed;
      }
      if (loc == Routes.closed) return Routes.splash;
      return null;
    },
    routes: [
      // A — Authentication & onboarding
      _root(Routes.splash, (_) => const SplashScreen()),
      _root(Routes.language, (_) => const LanguageScreen()),
      _root(Routes.phone, (_) => const PhoneScreen()),
      _root(Routes.signIn, (_) => const PhoneScreen(signIn: true)),
      _root(Routes.otp, (_) => const OtpScreen()),
      _root(Routes.age, (_) => const AgeScreen()),
      // B — Profile setup
      _root(Routes.gender, (_) => const GenderScreen()),
      _root(Routes.accountFor, (_) => const AccountForScreen()),
      _root(Routes.profileInfo, (_) => const ProfileInfoScreen()),
      _root(Routes.preferences, (_) => const PreferencesScreen()),
      _root(Routes.photos, (_) => const PhotosScreen()),
      _root(Routes.location, (_) => const LocationScreen()),
      _root(Routes.selfie, (_) => const SelfieScreen()),
      _root(Routes.selfieRetake, (_) => const SelfieScreen(retake: true)),
      _root(Routes.verification, (_) => const VerificationScreen()),
      // Full-screen pages pushed above the tab shell
      _root(Routes.profileDetails, (s) => ProfileDetailsScreen(userId: s.pathParameters['id']!, initial: s.extra is UserProfile ? s.extra as UserProfile : null)),
      _root(Routes.search, (_) => const SearchFiltersScreen()),
      _root(Routes.archive, (_) => const ArchiveScreen()),
      _root(Routes.unmatched, (_) => const UnmatchedScreen()),
      _root(Routes.chat, (s) => ChatScreen(conversationId: s.pathParameters['conversationId']!)),
      _root(Routes.notifications, (_) => const NotificationsScreen()),
      _root(Routes.dailyPicks, (_) => const DailyPicksScreen()),
      _root(Routes.editProfile, (_) => const EditProfileScreen()),
      _root(Routes.editSectionPath, (s) => EditProfileSectionScreen(section: ProfileSection.values.asNameMap()[s.pathParameters['section']] ?? ProfileSection.basics)),
      _root(Routes.plans, (_) => const PlansScreen()),
      _root(Routes.partnerPreferences, (_) => const EditPartnerPreferencesScreen()),
      _root(Routes.accountManagement, (_) => const AccountManagementScreen()),
      _root(Routes.payments, (_) => const PaymentHistoryScreen()),
      _root(Routes.privacy, (_) => const PrivacyScreen()),
      _root(Routes.help, (_) => const HelpScreen()),
      _root(Routes.settings, (_) => const SettingsScreen()),
      _root(Routes.devices, (_) => const DevicesScreen()),
      _root(Routes.changePhone, (_) => const ChangePhoneScreen()),
      _root(Routes.blockedUsers, (_) => const BlockedUsersScreen()),
      _root(Routes.languageSettings, (_) => const LanguageSettingsScreen()),
      _root(Routes.settingsSectionPath, (s) => SettingsSectionScreen(section: SettingsSection.values.asNameMap()[s.pathParameters['section']] ?? SettingsSection.account)),
      _root(Routes.terms, (_) => const LegalScreen.terms()),
      _root(Routes.privacyPolicy, (_) => const LegalScreen.privacy()),
      _root(Routes.communityGuidelines, (_) => const LegalScreen(LegalKind.community)),
      _root(Routes.childSafety, (_) => const LegalScreen(LegalKind.childSafety)),
      _root(Routes.deleteAccountInfo, (_) => const LegalScreen(LegalKind.deleteAccount)),
      _root(Routes.frozen, (_) => const FrozenAccountScreen()),
      _root(Routes.closed, (_) => const ClosedAccountScreen()),
      _root(Routes.newTicket, (_) => const NewTicketScreen()),
      _root(Routes.supportThread, (s) => SupportThreadScreen(ticketId: s.pathParameters['id']!)),
      // C/D — Tabs with the floating navigation
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => MainShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [_tab(0, Routes.discover, const DiscoverScreen())]),
          // the heart: likes received, matches and my own activity in one page
          StatefulShellBranch(routes: [
            _tab(1, Routes.likes, const HeartScreen()),
            _tab(1, Routes.matches, const HeartScreen(initial: HeartTab.matches)),
          ]),
          // the map: people near me who chose to appear (approximate areas), full screen
          StatefulShellBranch(routes: [GoRoute(path: Routes.map, builder: (_, __) => const MapScreen())]),
          StatefulShellBranch(routes: [_tab(3, Routes.conversations, const ConversationsScreen())]),
          StatefulShellBranch(routes: [_tab(4, Routes.myProfile, const MyProfileScreen())]),
        ],
      ),
    ],
  );
});

/// Tab shell hosting the floating bottom navigation.
class MainShell extends StatelessWidget {
  const MainShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) => AppShell(shell: shell);
}

/// The navigation shell:
///  - phones: the floating bottom bar (hidden while the keyboard is open, so it
///    never covers a text field);
///  - tablets / landscape (≥ 840 px): the same tabs as a side rail;
///  - every tab keeps its own page stack and scroll position (IndexedStack);
///  - tapping the open tab returns it to its first page and scrolls to the top;
///  - badges show real counts (likes, new matches, unread chats).
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  void _onTap(WidgetRef ref, int i) {
    if (i == shell.currentIndex) {
      final prev = ref.read(tabReselectProvider);
      ref.read(tabReselectProvider.notifier).state = (tab: i, tick: (prev?.tick ?? 0) + 1);
      shell.goBranch(i, initialLocation: true);
    } else {
      shell.goBranch(i);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final items = OlfaNavItems.member(l);
    final badges = ref.watch(memberNavBadgesProvider);
    final wide = MediaQuery.sizeOf(context).width >= OlfaBreakpoints.rail;
    if (wide) {
      return Scaffold(
        body: Row(children: [
          OlfaSideNav(items: items, index: shell.currentIndex, badges: badges, onTap: (i) => _onTap(ref, i), header: const OlfaLogo(size: 40)),
          Expanded(child: NavChrome(bottomBar: false, child: shell)),
        ]),
      );
    }
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      extendBody: true,
      body: NavChrome(bottomBar: !keyboard, child: shell),
      bottomNavigationBar: keyboard ? null : FloatingNavBar(items: items, index: shell.currentIndex, badges: badges, layout: OlfaNavItems.memberLayout, onTap: (i) => _onTap(ref, i)),
    );
  }
}
