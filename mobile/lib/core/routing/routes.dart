/// Route map: the 26 core screens plus the location step, Archive /
/// Unmatched and the consultation screens (C1–C6). Paths are stable identifiers used by
/// deep links, push notifications and analytics — do not rename casually.
abstract final class Routes {
  // 1. Authentication & onboarding (6)
  static const splash = '/';
  static const language = '/language';
  static const phone = '/auth/phone'; // sign up: create an account with a mobile number
  static const signIn = '/auth/sign-in'; // sign in: existing account, one-time SMS code
  static const otp = '/auth/otp';
  static const age = '/auth/age';

  // 2. Profile setup (5)
  static const gender = '/setup/gender';
  static const accountFor = '/setup/account-for';
  static const accountType = '/setup/account-type'; // member · psychologist · family counselor
  static const professionalInfo = '/setup/professional'; // "about you" for professionals
  static const profileInfo = '/setup/info';
  static const preferences = '/setup/preferences';
  static const photos = '/setup/photos';
  static const verification = '/setup/verification';
  static const location = '/setup/location';

  // 3. Discovery (6) — tabs live inside the floating-nav shell
  static const discover = '/discover';
  static const profileDetails = '/discover/profile/:id';
  static const search = '/discover/search';
  static const likes = '/likes';
  static const matches = '/matches';
  static const myProfile = '/me';

  // 4. Communication (3)
  static const conversations = '/messages';
  static const chat = '/messages/:conversationId';
  static const archive = '/messages/archive'; // registered before [chat]
  static const unmatched = '/messages/unmatched';
  static const notifications = '/notifications';
  static const dailyPicks = '/discover/picks';

  // 5. Account & services (6)
  static const editProfile = '/me/edit';
  static const editSectionPath = '/me/edit/:section';
  static String editSection(String section) => '/me/edit/$section';
  static const plans = '/me/plans';
  static const partnerPreferences = '/me/partner-preferences'; // edit after sign-up (not a setup step)
  static const accountManagement = '/me/account-management'; // managed on the owner's behalf (members)
  static const payments = '/me/payments';
  static const privacy = '/me/privacy';
  static const help = '/me/help';
  static const settings = '/me/settings';
  static const devices = '/me/privacy/devices';
  static const changePhone = '/me/settings/phone'; // new number, confirmed with a code sent to it
  static const blockedUsers = '/me/privacy/blocked';
  static const languageSettings = '/me/settings/language';
  static const settingsSectionPath = '/me/settings/section/:section';
  static const terms = '/legal/terms';
  static const privacyPolicy = '/legal/privacy';
  static const communityGuidelines = '/legal/community';
  static const childSafety = '/legal/child-safety';
  static const deleteAccountInfo = '/legal/delete-account';
  static const frozen = '/account/frozen';
  static const closed = '/account/closed'; // banned (permanent) or suspended (until a date)
  static const selfie = '/setup/selfie'; // after the photos, first sign-up
  static const selfieRetake = '/setup/selfie/retake';
  static const supportThread = '/me/help/tickets/:id';
  static const newTicket = '/me/help/new';
  static const counselorSchedule = '/counselor/schedule';
  static const counselorReviews = '/counselor/reviews';

  // 6. Family & marital consultations
  static const consultations = '/consultations';
  static const myConsultations = '/consultations/mine';
  static const counselor = '/consultations/counselor/:id';
  static const book = '/consultations/counselor/:id/book';
  static const counselorApply = '/counselor/apply';
  static const reviewConsultationPath = '/consultations/:id/review'; // mandatory questionnaire

  // 7. Professional workspace (psychologist / family counselor accounts) — floating-nav tabs
  static const counselorDesk = '/counselor/desk';
  static const wallet = '/counselor/wallet';
  static const proMessages = '/counselor/messages';
  static const proProfile = '/counselor/profile';
  /// Counselor tab on the round button: plan, directory placement, last 30 days.
  static const proPerformance = '/counselor/performance';
  /// Counselor plans (Free / Plus / Premium for counselors).
  static const proPlans = '/counselor/plans';
  static const payoutMethods = '/counselor/wallet/payout-methods';
  static const withdrawals = '/counselor/wallet/withdrawals';
  static const professionalPolicy = '/legal/professional';

  /// Marriage-only areas a professional account never reaches (router redirect;
  /// the server refuses them too).
  static bool memberOnly(String loc) =>
      loc.startsWith('/discover') || loc.startsWith('/likes') || loc.startsWith('/matches') || loc == myProfile || loc == conversations ||
      loc.startsWith(editProfile) || loc == partnerPreferences || loc == accountManagement || loc == plans || loc == preferences || loc == profileInfo || loc == accountFor || loc == archive || loc == unmatched ||
      // a counselor may open their own public card (counselorDetails), never booking or the list
      (loc.startsWith('/consultations') && !RegExp(r'^/consultations/counselor/[^/]+$').hasMatch(loc));

  /// The professional workspace (members are sent to Discover).
  static bool professionalOnly(String loc) => loc.startsWith('/counselor/') || loc == professionalInfo;

  static String ticket(String id) => '/me/help/tickets/$id';

  static String reviewConsultation(String id) => '/consultations/$id/review';

  static String counselorDetails(String id) => '/consultations/counselor/$id';
  static String bookCounselor(String id) => '/consultations/counselor/$id/book';
  static String profile(String id) => '/discover/profile/$id';
  static String settingsSection(String section) => '/me/settings/section/$section';
  static String chatWith(String conversationId) => '/messages/$conversationId';
}
