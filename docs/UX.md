# Navigation, consistency and performance rules (mobile)

## Tabs (one shell for members and professionals: `AppShell` in `core/routing/app_router.dart`)

| Rule | How |
| --- | --- |
| Same bar everywhere | `OlfaNavItems.member/professional` feed both the floating bottom bar (phones) and the side rail (≥ 840 px: tablets, landscape) |
| Active tab is obvious | Burgundy icon, label and tint. Inactive tabs use the muted text colour (≥ 4.5:1), not the disabled one. Semantics mark the tab as selected |
| Each tab keeps its state | `StatefulShellRoute.indexedStack`: each tab keeps its own page stack, scroll position and loaded data |
| Re-tap the open tab | Goes back to the tab's first page and scrolls to the top (`tabReselectProvider` + `TabRoot`). The iOS status-bar tap also scrolls to the top |
| Badges are real | `memberNavBadgesProvider` / `professionalNavBadgesProvider` count new likes, new matches, chats with unread messages, and paid desk requests. 0 shows no badge; the number is capped at 99+ |
| No overlap | The bar hides while the keyboard is open. Pages leave space with `OlfaSize.navBarClearance`, which comes from `NavChrome`: the bar's height inside the shell, only the safe area on pages pushed above it or when the rail is used |

## Moving between pages

- On Android, pages fade in with a 4 % slide in the reading direction (220 ms, `OlfaPageTransitionsBuilder`). iOS keeps its native transition and swipe-back gesture. With "reduce motion" on, pages switch instantly.
- `context.pushOnce(...)` ignores a second tap on the same link within 0.7 s, and ignores a push of the page already on screen. It is used for profiles, counselors, chats, booking and tickets.
- Opening a profile from Discover, Likes, Matches or a chat shows the card's data and cached photo at once. The full profile replaces it in place, with no spinner. The full-size photo loads over the cached card-size photo.
- Discover downloads the next 3 cards' photos in advance.

## Loading

- `AsyncView` keeps the current data on screen while new data loads (refresh, or a filter changed), with a thin progress line. The skeleton appears only on first load.
- `ref.cacheFor(...)` keeps lists for 3 minutes and details for 5 minutes after leaving a page, so going back is instant. Pull-to-refresh still fetches fresh data. The counselor directory caches one result per filter combination.

## Consistency

- Colours, fonts and radii come only from the theme. A test checks that the palette is exactly the 4 identity colours.
- There is one count badge (`CountBadge`) for the tabs, unread chats, compliments left and voice notes left.
- Numbers always use `context.type.number(...)` (Montserrat).
- Counselor labels (type, services, languages) and money formatting ("AED 300.00") are the same in the app, the admin dashboard and the preview.

## Wide screens

- `AdaptivePage` keeps every page at most 720 px wide, centred, on tablets and in landscape. Phones are unchanged.

## Round 2 (sign-up, profiles, search, likes and matches, messages, my profile, professionals)

- **Sign-up never loses answers:**
  - Answers are kept encrypted on the device (same storage as the login tokens) until the profile is submitted, then deleted. Signing out also deletes them.
  - When the app restores answers, the "About you" form shows them with a short notice.
  - "About you" is split into three labelled groups. "Continue" with missing fields scrolls to the first one and says so.
  - Every step uses `pushOnce`, so a double tap opens a step only once.
- **Partner preferences have their own page** (My profile → Partner preferences):
  - It loads the saved preferences (`GET /v1/me/preferences`), saves on its own (no new review) and asks before discarding unsaved changes.
  - Fields the page doesn't edit are sent back unchanged.
  - Before this, the tile opened the sign-up step with default values and "Continue" led into the sign-up flow.
- **Profile page:**
  - It opens instantly from the tapped card. The sections not loaded yet show placeholders, not half-filled data.
  - The bottom actions depend on where you came from:
    - Discover: pass / like.
    - Likes: pass / like back.
    - Matches: open or start the chat (one shared function, `openMatchChat`).
    - Your own profile ("see it as others do"): no actions, no report.
- **Discover:**
  - The next page of profiles loads when 4 cards are left, one request at a time.
  - An empty queue while more profiles are loading shows a loading card, not "no more profiles".
  - The filter button shows how many filters are active.
- **Search & filters:**
  - Height and weight (free on every plan) moved to the basic filters.
  - "Show results" shows the number of active filters.
- **Likes:**
  - The badge and count refresh after liking back or passing.
  - A filter with no results says so and offers "All".
- **Matches:**
  - Each row shows its state: New, Chatting or Taking a break.
  - Tapping a row opens the chat, or the profile when there's no chat yet.
  - The start-chat button now has a 44 px touch area.
- **Messages:**
  - The inbox, archive and unmatched lists build only the visible rows.
  - Consultation and member chats are labelled when both exist.
  - Archive and unmatched support pull-to-refresh.
  - A chat's header shows at once from the inbox row.
- **My profile:**
  - Sections: My profile, Subscription, Consultations, Account.
  - "See your profile as others do".
  - Tapping the completeness card opens the editor.
- **Professionals:**
  - The Profile tab (`ProfessionalProfileScreen`) was imported by the router but the file didn't exist, so the app couldn't build. It now exists. It shows:
    - the public counselor card and review status;
    - prices, hours and reviews;
    - wallet, payout methods and withdrawals;
    - the professional policy and account settings.
  - The desk and wallet lists now leave room for the floating bar.
  - In My consultations, the actions wrap instead of overflowing, and the held / disputed / refunded fee state is shown.

## Round 3 — one verification mark, public preview
- **Verification mark:** one check next to a member's name, never two.
  - Burgundy: the live selfie **and** the ID document are both verified.
  - Grey: only one of them is verified. Long-press says which one.
  - Nothing: neither is verified. The routine photo review every live profile passes does not count.
  - Code: `VerificationLevel` (`shared/models/models.dart`), `UserProfile.verificationLevel`, `VerificationMark` (`shared/components/verification_ticks.dart`), `OlfaColors.markGray`. The two-tick widget and its `tickPhoto` / `tickIdentity` strings were removed because the mark replaces them.
  - The Likes "Verified" filter now means "has a mark" (selfie or ID).
  - Counselors keep their burgundy licence mark.
- **Bidi:** phone numbers inside Arabic chat messages keep their digit order (`isolateNumbers`, display only). Names read "سارة، 27" with the Arabic comma (`nameAge`).
- **Chat composer (preview):** the voice button was clipped at the screen edge and the input sat on the home indicator; both fixed.
- **Public preview:** nothing addressed to the team shows on the screens. State switches and simulators (verification states, OTP hint, failed selfie, closed-account type, offline / incoming-message simulators, store state, "Approve (demo)", admin "try it" notes, "demo" labels) only appear with `#team` in the preview URL (for example `#lang=ar&s=verify&team`). The ad card shows a realistic native ad instead of a layout note.

## Round 4 — chats, counselor inbox, public profile, payment sheet, managed accounts, compatibility
- **Chat composer:** send / mic sit on the right of the text field in every language (Arabic included), attachments on the left; the field keeps its reading direction; the send arrow points up so it reads the same both ways. Opening a chat from the list reuses the list just loaded (no second download).
- **Counselor messages** (`CounselorInboxScreen`): search by name or message (Arabic spelling folded), Active · Ended · Archive tabs with counts, a session-status filter, lazy rows, and on ended/archived chats a "Deleted in N days" tag. Members see the same countdown on their ended consultation chats; archived ones move to Archive.
- **Consultation chat retention:** 30 days after the session ends or the last message, then deleted for both (server). The chat shows the date and the days left; a new message restarts the count on screen at once.
- **Compatibility questions in the chat:** an icon in the chat header and a one-line strip (start / my progress / the other person's progress) open a sheet over the conversation. Questions are grouped by area; each answer is saved as it is chosen. The result appears only when both finish, as its own card in the middle of the thread (score, five areas, agreed answers, topics to talk about) — the conversation is never reloaded and messages continue before and after it. Managed from the dashboard (questions, audience, weights, scoring, on/off, totals).
- **Public profile:** tap the left/right of the photo (or swipe) to move between photos, a photo counter, the next photos fetched ahead; header with the single mark, place, online, compatibility and plans; a pinned jump bar (Photos · About · Basics · Background · Marriage · Interests · Trust); details in labelled cards; "Managed by: Father" where it applies.
- **Payment:** one bottom sheet over the booking page (what, when, price, method, total, pay). Processing can't be dismissed; success, declined and cancelled each have their own state. A failed or cancelled payment keeps the booking and its time; "Try again" pays the same booking. Bookings waiting for payment have "Complete payment" in My consultations.
- **Managed accounts:** at sign-up a member chooses "For me" or "For a family member"; the manager gives their name, relation, whose phone signs in, and confirms the owner's agreement. Settings → Account management to change or end it. Profiles show the relation only.

## Bottom bar: dark glass capsule + round button
- **Shape (members, phones):** two floating pieces above the home indicator — a fully rounded capsule with four tabs and, 10 px beside it at the far end, a separate round button (far left in Arabic, far right in English/French).
- **Placement:** capsule, Arabic right → left: استكشاف first (Explore → discover, the landing tab), الزواج (Marriage → matches), دردشة (Chat → messages), القائمة (Menu → profile page). Round button: الإعجابات (likes), icon only at 30 px; its name stays for screen readers. Every item keeps its page, icon and badge; only the labels and positions changed (`OlfaNavItems.memberLayout`). Professionals keep their four tabs in the capsule. Tablets keep the side rail.
- **Glass:** both pieces are semi-transparent brand black (#1A1A1A at 70 %) over a light blur of the page (σ 18 + a little saturation), with a thin translucent white border, a faint light rim on top and a soft shadow. Solid colours only, no gradients.
- **Active tab:** a fully rounded lighter glass capsule (white 15 %, radius = half its height, concentric with the bar) behind the active item, with a soft border and a light shadow. It glides to the next tab in 340 ms (a slight stretch on the way, no long bounce). When the round button is active it fills with the same lighter glass and the capsule's marker fades out; coming back, the marker fades in under the new tab. Icon and label turn white and the icon lifts to 108 %; a press squeezes it to 88 %.
- **New items:** a small burgundy dot (10 px, ringed in the bar's black) on the icon's top corner — no numbers; the count stays in the spoken label. Dots never take taps. The tablet rail keeps counts.
- **Drag to switch:** slide along the capsule; the marker follows with a light tick on each tab, and the tab opens on release.
- **Accessibility:** high contrast → opaque black; reduce motion → no glide. Tap targets ≥ 54 px tall; labels capped at 1.2× text scale.


## Counselor account: its own bottom bar and pages
- **Same bar, counselor pages:** the dark glass capsule and the round button, same motion, dots and drag. Capsule, Arabic right → left: الطلبات (Requests — the desk, landing tab), المحادثات (client chats), المحفظة (wallet), ملفي (profile). Round button (far left in Arabic): الأداء (Performance), icon only. Dots: new paid requests, unread chats (`OlfaNavItems.professionalLayout`).
- **Never for counselors:** Discovery, likes, matches, member search, member plans, booking — the router sends them to Requests. A counselor can still open their own public card from their profile.
- **Performance:** a black card with the counselor plan and how the profile is placed in the directory ("top", "ahead of standard profiles", "by rating"), with Plans / Manage plan. Then the last 30 days on Plus/Premium (profile views, unique visitors, paid requests, request rate), or a locked card on Free explaining what the plans unlock. Then what helps clients choose you (profile & prices, hours, quick confirmations) and a privacy note (who visited is never shown). Numbers in Latin digits like prices.
- **Counselor plans:** the plans screen in counselor mode (same store flow, restore, manage, legal lines). Intro: counselor accounts never show ads (a fact for every counselor, not sold as a benefit). Free: standard placement by rating + the full workspace. Plus: priority placement + insights. Premium: top placement + «مستشار مميّز» badge + insights. Also reachable from the counselor profile.
- **Members see:** a «مستشار مميّز» tag on Premium counselors' cards and profiles, and those counselors first in the list.

## Upgrade sheet at a usage limit (paywall)
- **When:** a member runs out of daily likes, conversation starters or undos, or monthly compliments (the server answers the action with the quota error). Counselors never see it.
- **What it says:** why it opened, with the real numbers ("You've used your 10 daily likes on Free. They renew at 12:00 AM, or get more now"); undo on Free says it isn't part of the plan. On the top plan there's nothing to sell: it says when the limits renew.
- **Options:** only the plans above the current one (Free → Plus and Premium; Plus → Premium), each with price / period (the store's localized price, or the dashboard reference price if the store can't load), the dashboard tagline and "most popular" badge, and the benefit that answers the limit first, in bold.
- **Buying:** Subscribe opens the store; the button shows "Confirming payment…" and the sheet can't be closed mid-payment. Success → "Plus is on" + Continue. Pending (Ask to Buy) → explained, not shown as done. Cancel → "nothing was charged", back to the options. Failure → the reason + try again. Restore, terms, privacy and the auto-renew line are always there.
- **State kept:** the card under the sheet, the chat draft and the compliment text stay as they were; plans and usage are re-read every time the sheet opens.

## Member bar v2: Consultations in the bar, one heart page
- **Capsule** (Arabic, right → left): استكشاف (Explore, landing), الاستشارات (Consultations — every member can find a counselor by name, type, service, language or length and request a session), دردشة (Chat), القائمة (Menu). **Round button:** the heart.
- **The heart page** (one page, three tabs): أعجبوا بك (who liked you, compliments first), التوافقات (matches), سجلي (my own last 30 likes and passes, newest first: liked / passed / match, filter all · liked · passed; tap opens the profile; only I see it). A dot on a tab = something new there; the heart's dot covers likes and new matches. Links to matches (e.g. a "new match" notification) open the heart page on the Matches tab.
- **Explore card, photo first:** the photo fills the whole card; name and age (white, 28), verification mark (with a thin white ring), place · job, two lines of bio, three interests and completeness sit on the photo over a dark fade at the bottom (#1A1A1A from transparent to 90 %) — the one deliberate gradient in the app, asked for so the card blends into the page. Compatibility sits at the top start.
- **Swipe feedback:** dragging right grows a burgundy heart in a white disc in the middle of the photo with a light burgundy wash; dragging left grows a black broken heart with a dark wash. Releasing past the threshold (or tapping the buttons) sends the card off with the mark at full size.
- **Buttons on the photo:** a vertical column on the reading-start side — right in Arabic, left in English/French — top to bottom: undo (44), compliment (48), pass (56), heart (62, lowest, nearest the thumb). The details leave room for it (70 px on that side). With the old button row gone, the card is wider (8 px side margins) and taller.
- **Bar labels:** «الاستشارات» / Advice / Conseils (short enough for the capsule on the smallest phones).
- **Limits:** out of likes or undos opens the upgrade sheet (no toast), and the card stays where it was.

## v0.22 — «استشارة» tab, consultations page rebuilt, decisions above the name
- **Bar label:** «استشارة» (singular; was «الاستشارات»). English/French stay Advice / Conseils.
- **Consultations page, top to bottom:** your next session (black card: counselor, day · time, length; tap → my consultations) when a paid or confirmed session is ahead · search by name + counselor type chips + filters button with a count — pinned while scrolling · «ما الذي تحتاج المساعدة فيه؟» six service tiles (icon + name; tap filters by that service, tap again clears) · removable chips for active filters · result count + sort (الأنسب / الأعلى تقييمًا / الأكثر خبرة) · counselor cards · "are you a professional?" note. Skeleton cards while loading; the empty state tells "nothing matches" apart and offers to clear (search text and sort are kept).
- **No intro banner** on the page. The emergency line («الاستشارات لا تغني عن خدمات الطوارئ…») now sits on the booking step, right before payment. The Menu row shows «اختصاصي نفسي · مستشار أسري» instead of the slogan.
- **Explore card:** the bio is gone from the card (it stays on the profile page). The decision buttons are a centered row on the photo, right above the name, in the same order in every language (left → right): undo (44) · pass (56) · heart (60, filled burgundy) · compliment (44). Replaces the v0.21 side column; the details use the full card width again. Tapping a button never counts as a drag or an "open profile" tap.
- **Opposite gender only:** a man's account sees only women and a woman's only men — in Explore (server SQL), on any profile page (`404` for the same gender), and in likes/passes (DB trigger, `P0079`).

## v0.23 — buttons back in a column, glass capsules
- **Explore buttons:** back to the vertical column on the photo (v0.21): right side in Arabic, left in English/French; top to bottom undo (44) · compliment (48) · pass (56) · heart (62). The details leave 70 px on that side. The bio stays off the card.
- **Capsules under the name:** nationality (feminine form for women in Arabic/French) · religion (only when shared; never "prefer not to say") · marital status — instead of interests. They are frosted glass like the bottom bar: blurred photo behind, #1A1A1A at 70 %, a faint white rim, white text (`_GlassTag`). Interests stay on the profile page.

## v0.24 — "Viewed you" (Premium), full religion/sect list, ethnicity, flags, filters
- **Heart page, 4 tabs:** أعجبوا بك · التوافقات · **زاروا ملفك** · سجلي (tabs scroll on small phones). "Viewed you" lists the last 30 members who opened my profile, newest first (name, age, city · when; tap opens the profile). Free and Plus see how many, with hidden rows and an upgrade card; Premium sees the people. A visit made in incognito is never recorded. The plan card lists «معرفة من زار ملفك (آخر 30)» under Premium.
- **Explore capsule:** the nationality capsule starts with the country flag (decorative; the text says the nationality).
- **Profile (about you):** religion → sect from the full list (13 religions, 37 sects: Sunni, Shia Twelver, Ismaili, Zaydi, Ibadi, Alawite, Sufi, "just Muslim"; Coptic/Greek/Syriac/Armenian/Ethiopian/Eritrean/Russian Orthodox, Assyrian Church of the East, Latin/Maronite/Melkite/Coptic/Syriac/Armenian/Chaldean Catholic, Protestant churches; Judaism's branches; Druze, Hinduism, Sikhism, Buddhism, Yazidism, Mandaeism, Zoroastrianism, Baháʼí, other, prefer not to say). Then an optional **ethnicity**: 70 origins in 8 regions (searchable, grouped), with its own explicit consent; "prefer not to say" needs none. Ethnicity is never part of the compatibility score.
- **Search & filters:** religion → sects and ethnicity (multi, grouped sheet) are free for every plan; members who didn't share theirs are left out only while one is chosen. The profile page shows nationality (with flag), religion, sect and ethnicity when shared.
- **Prices:** the paywall and plans always show the price the buyer's own store (App Store / Google Play) returns, in that store's currency; the server's per-storefront copy is only a fallback label.

## v0.25 — Boosts and fair exposure
- **Bolt button** at the top of Explore (before notifications): a badge shows how many boosts you hold; burgundy while a boost runs. It opens the boost sheet.
- **Earning boosts** (plan feature `boost_interval_hours`, editable): Free 1 every 48 h, Plus 1 every 24 h, Premium 1 every 12 h. Each boost lives 3 days from when it's earned (`boost.expiryHours` = 72) and unused ones add up until then — at most Free 2, Plus 3, Premium 6 held. Using one always spends the boost that expires first. The first visit grants one right away; after a long absence nothing piles up beyond what is still alive. Upgrading brings the next boost closer.
- **A boost** (`boost.durationMinutes` = 30): the profile joins the candidate pool of every matching viewer (same filters, mutual preferences, blocks, opposite gender), even beyond the nearest-first reach, and leads their Explore page (at most `boost.maxPerPage` = 3 boosted profiles per page). Each viewer still sees it once (shown cooldown). Not available in incognito or before the profile is approved.
- **Fair exposure** (plan feature `daily_exposure`: Free 50, Plus 75, Premium 100 views per rolling 24 h): in the order the viewer chose (nearest / best match), profiles are placed boosted → within their daily share → over it. Nobody disappears; popular profiles simply stop taking all the attention once they've had their share.
- **Boost sheet:** the running boost (countdown, progress, shown/likes so far) or the boosts held (slots filled out of the maximum, time left on each, next one in…), the "boost now (30 min)" button, today's exposure against the daily share with a plain explanation, how each plan earns boosts (values from the dashboard, current plan marked), and the last boost's result.

## v0.26 — Flags, intro, "about you", archive search, activity, location map
- **Language page:** each language with a round flag (Arabic 🇦🇪 — Meetedia's home market, English 🇬🇧, French 🇫🇷) and a check circle; the settings language list shows the same flags. The preview draws the three flags as SVG so they look the same on every system.
- **Intro slides:** a white trust badge floats on each illustration (built for marriage · mutual compatibility · verified identity · licensed professionals), a "01 / 04" step above the title, and the proof points as an icon list instead of chips.
- **About you:** a short line under the title (what is shown, the phone never is) and four sections with an icon and a one-line purpose: the basics · background · faith & origin (religion, sect, ethnicity — with consent) · intentions.
- **Archive (and Unmatched):** search by name (instant, Arabic-aware) and message text (server search, limited to this section), filter chips with counts — all · unread · deleting soon — the retention note only when not searching, and a clear "no results / no conversations with this filter" state.
- **Activity capsule on Explore photos:** "active today / a day ago / this week / this month / this year" in a glass capsule (burgundy dot for today). The server sends only this bucket (never a time), under the same reciprocal rule as online status: hidden if either person hides their activity; nothing after a year.
- **Location:** step 1 explains with a drawn map and three promises (nearest first · approximate only · you're in control). Step 2 shows a real map: the pin stays in the centre, the shaded circle is the ~1 km precision actually stored; move the map to correct the place (city/country update when it settles), zoom in/out, back to my position. Nothing is saved until "Confirm this location". Tiles come from `--dart-define=MAP_TILE_URL` (+ `MAP_ATTRIBUTION`); the OpenStreetMap default is for development only — production needs a tile provider (no key in the code).

## v0.27 — Sign in vs sign up, the full policy set, roles, Explore order
- **Two entry pages, one mobile code.** *Create your Meetedia account* (`/auth/phone`) — title, purpose ("sign up with your mobile number… then set up your profile step by step"), three promises (code by SMS, number never shown, one account per number) and the terms checkbox. *Sign in* (`/auth/sign-in`) — "enter the number on your account, we'll text a one-time code", no checkbox (a line confirms the terms), "Send sign-in code". Each links to the other without losing the typed number. The intro slides offer "Already have an account? Sign in"; after a sign-out (or on a device that has signed in before) the app opens on Sign in. A sign-in with an unknown number continues to sign-up with a short notice; a sign-up with a known number signs straight in.
- **Policies, one source.** `web/content/legal.json` is the only text: the website renders it and `web/tools/gen-legal-dart.py` generates the app's `legal_content.dart` (CI-checkable with `--check`). Six documents in ar/en/fr: Terms, Privacy (now covering ethnicity with consent, selfie checks on device, profile visits, activity status, boosts and exposure, chat media, family-managed accounts, AdMob on the Free plan with consent, map tiles), Professional policy, **Community guidelines**, **Child safety standards** (Google Play requirement for dating apps; contact safety@meetedia.com) and **Delete your account** (web page for people without the app). Website footer and app settings link them; the closed-account screen opens the community guidelines; the delete sheet links "how deletion works".
- **Store wording.** Every paywall states: charged to your App Store / Google Play account on confirmation, renews at the same price unless cancelled 24 h before the end, manage or cancel in store settings; Restore, Terms and Privacy sit next to it. Boosts are earned, never sold; consultations stay a person-to-person service paid by card.
- **Explore order** (Search & filters, free for every plan): *Nearest first* (default) or *Best match first*; counts as a filter when changed. Applying unchanged filters no longer reloads Explore. A failed "next page" shows a retry instead of "no more profiles"; late answers from an older search are dropped; the next cards' photos are decoded at card size before they appear.
- **Dashboard team** (Team & permissions): members, their roles, effective permissions, two-factor state, last sign-in; add a member (one-time password shown once, changed at first sign-in), edit roles, switch off, reset access; a read-only role × permission matrix. **Audit log** page. Release/refund of a disputed consultation needs the refund permission (finance); support can read disputes. See docs/ROLES.md.

## v0.28 — Profile in sections, professional search, full reference data, Face ID
- **No intro slides.** A new install opens on the language page (Create a new account / Already have an account? Sign in); a device that signed in before opens on Sign in.
- **Face ID / fingerprint sign-in.** After an SMS sign-in the app offers "Use Face ID next time?"; the Sign-in page then shows "Sign in with Face ID" above the number (the SMS code stays as the alternative); Settings has an on/off switch for this device. The OS does the check; only a rotating device secret is used, and it lapses after 90 idle days.
- **Profile in six sections** — Basics & location · Marital status & family · Education & work · Faith & origin · Appearance & lifestyle · About you & intentions. Sign-up shows them in order with icon headings; **Edit profile** is a hub: profile strength ring (%), photos, and one card per section with its progress (n/m) opening its own page that saves on its own (leaving without saving restores it). The public profile shows the same sections with icons and lists only what was shared.
- **New data:** region (emirate / province / state of the residence country), languages spoken (up to 8), religious practice (with the religion, same consent), has/wants children, smoking, open to moving.
- **Search & filters in collapsible groups** with a count per group and "Clear this section": Place (range, country, region, city) · Age & appearance · Faith & origin (religion/sect, practice, origin, nationality) · Education & work (education, field of work, occupation, languages) · Status & interests · Compatibility. Explore order stays on top. Region, languages and practice are free; field of work is Plus/Premium.
- **Reference data:** every country (244) with first-level regions (3,400+); 22 religions and 67 sects; 294 occupations in 26 fields; 79 languages; 70 ethnicities — one source (`shared/reference`) for the app, server, database and preview.

## v0.29 — Profile actions, flags, code autofill, boost sheet, account owner step
- **Inside a profile** the same actions as Explore — pass · heart · compliment — sit in one centred row at the bottom (heart 68 in the middle, pass and compliment 56, a short label under each; the compliment badge shows what is left). Explore keeps its vertical column on the card. From the Likes tab the row is pass · like back; after a match it is "Open chat".
- **Language flags** are vector artwork, not emoji, in a 3:2 rounded frame: Arabic — the flag of the League of Arab States (the language of 22 countries, not one), English — the United Kingdom, French — France. Same on the language page and in Settings.
- **The code fills itself in.** Android reads it with the SMS User Consent API (one tap, no SMS permission); iOS offers it above the keyboard (`oneTimeCode`, plus a domain-bound last line `@meetedia.com #code` in the SMS). The page shows "Waiting for the text…" then "Code filled in automatically" and checks it at once. Centred layout with an icon; the demo hint only in demo builds.
- **Boost sheet** slides up short: an animated bolt (two soft rings; a countdown ring while live) in the middle, one title, one line, the boosts held as dots, one button, and a quiet "More boosts with Plus/Premium". Exposure tables and plan rules moved out of the sheet.
- **Who is this account for?** is its own page after choosing "Looking for marriage" (professionals skip it); the manager's details appear only after choosing "For a family member".

## v0.30 — Search by country and language group, occupations by sector, phone language, ads as profile cards
- **Where to search** (Search › Place): Near me · In my country · **Countries I choose** (Plus / Premium). The picker offers three whole groups — Arabic-speaking (the 22 Arab League states + Chad), English-speaking (85) and French-speaking (46) — and every country by name in Arabic, English or French; up to 60 single countries. A country inside a chosen group shows "In the chosen group". Regions appear only when exactly one country is searched. Free members see the option with the Plus label and get the upgrade sheet; the server refuses any other country for them (`searchOutsideCountry`), never widening silently.
- The search narrows saved partner preferences; it never widens them. Height, weight, ethnicity, several religions/sects, practice, languages and regions stay free filters for every plan; members who left a value empty are left out only when that filter is set.
- **One religion on the profile** (a single dropdown); **several religions in the search**.
- **Occupations**: 517 in 27 sectors — education, sports & fitness, industry & manufacturing (new), engineering & architecture, business & management, commerce & trade, law & judiciary, government & public service, security & armed forces, health, technology, energy, finance, real estate, religious services, science, media, arts, aviation, maritime, transport, hospitality, beauty, skilled trades, agriculture, social work, other. Existing keys are kept.
- **The app opens in the phone's language** (Arabic, English or French; anything else → English). On the language page that language is pre-selected, listed first and marked "Phone language". A choice made there is remembered.
- **Ads in Explore look like a profile card**: same frame, radius and shadow; the ad's media full-bleed; the "Ad" capsule where "Active today" sits; icon + headline where the name is; advertiser and text under it; the call-to-action in burgundy. The action column shows "Remove ads" (small) and "Continue" (large) where pass / like are. Native layout `olfaProfileCard` (platform_assets: Kotlin + Swift factories).

## v0.31 — Floating profile actions, Settings in sections
- **Inside a profile** pass · heart · compliment float straight over the profile — no bar or white strip behind them — and stay in place while the profile scrolls up or down. Round buttons only (heart 68, pass and compliment 56, each with its own shadow); their names are tooltips and screen-reader labels. The profile ends with room so nothing hides under them.
- **Settings** is a calm hub: who you are (photo, name, verification, plan) → a search over every setting → seven sections, each a single row with a live summary of what is set inside it (e.g. "2 of 3 on", "Your plan: Plus", the current language):
  Account (edit profile, partner preferences, account management, biometric sign-in) · Subscription & payments · Privacy & safety (visibility, blocked people, signed-in devices) · Notifications & sounds (switches, tones) · Language (phone language marked) · Help & support (FAQ, contact) · Policies & terms (incl. how deletion works).
  Then account actions (sign out · take a break · delete) and the version. Each section opens its own short page with a one-line note where it helps; search shows the matching settings under their section name, and they work right there. Professionals don't see partner preferences or family management, and their plan row opens professional plans.

## v0.32 — Chats like a messenger, safety, activity, sign-in codes in the dashboard
- **Reply** to any message: swipe it toward the middle or long-press → Reply. The composer shows the quoted message (× cancels); the sent message carries it as a quote (who wrote it + one or two lines; "Deleted message" if it was removed). The server accepts only a message of the same conversation (API check + database trigger).
- **Read receipts**: ✓ sent · ✓✓ delivered (dim) · ✓✓ read (lit, with a short animation). Under my newest read message: "Seen 9:41". Long-press my message → **Message info**: sent, delivered and read times (read only when both keep read receipts on).
- **Every conversation opens with a safety card**: a burgundy shield with a smile, "Your chat is safe", messages sent encrypted (TLS), phone number hidden, no screenshots; report and block at any time.
- **No screenshots or saving in chats**: Android blocks screenshots and recordings of an open chat (FLAG_SECURE); iOS cannot block screenshots, so the chat is covered while the screen is recorded or mirrored and a screenshot brings a reminder that chats are private. Chat photos have no save/share option and no long-press menu.
- **Composer**: grows to 6 lines; the field follows what is typed (Arabic right-to-left, Latin left-to-right) with Rubik / Montserrat; every message bubble also reads in its own direction.
- **Blocking** ends every link between two people, whatever path created it (block, report, admin): Explore both ways, likes, profile, viewers, the active match AND an unmatched chat, and a pending re-match is declined; unblocking reopens nothing.
- **My activity** on the member's profile: likes left today, chat starters left, compliments left this month, boosts held (or "Live"), views in 24 h, likes received, matches, times shown in Explore — each tile opens its place.
- **Consultations**: reminders 24 h and 1 h before the session, to client and counselor, sent once each.
- **Dashboard**: Sign-in codes (OTP) page — validity, resend wait, wrong tries, per-number and per-network limits, autofill domain (safe ranges, checked on the server), and the last 24 h (sent, verified, locked, expired). Members: filter by country, language group and gender; the member page shows region, nationality, languages, sector, height/weight, completeness and activity & safety (likes in 24 h, matches, boosts, blocks made/received, devices).
- Settings are the same hub for members and counselors (counselors simply don't see partner preferences or family management).

## v0.33 — The plan ladder
| | Free | Plus | Premium |
|---|---|---|---|
| Likes a day | 25 | 100 | 500 |
| New chats a day | 3 | 10 | 40 |
| Compliments a month | 5 | 15 | 40 |
| Undos a day | 1 | 5 | 50 |
| Boost | every 48 h | every 24 h | every 8 h |
| Daily exposure share | 60 | 90 | 150 |
| Conversations kept | 10 | 30 | unlimited |
| Voice notes per chat | 15 | 50 | unlimited |
| Filters | basic (+ height, weight, ethnicity, religions, regions, languages) | advanced | every filter |
| Other countries / language groups | — | ✓ | ✓ |
| See who liked you | count only | ✓ | ✓ |
| See who viewed you | — | — | ✓ |
| Incognito · priority visibility | — | — | ✓ |
| Ads | yes | none | none |
- **Welcome period** (new Free member accounts): for the first 14 days the daily limits rise to 50 likes, 5 new chats, 3 undos and 8 compliments (never below the plan). Dashboard → Subscription management → Features & limits → Welcome period (0 days = off). The app shows "Welcome perks until …" on My activity.
- Values live in the database (admin-editable); defaults in `backend/src/domain/plan-tiers.ts` (unit-tested: every number climbs Free < Plus < Premium, Premium ≥ 4× Plus likes, Plus ≥ 4× Free).
- Plan cards and the paywall list the same features (one builder), best-selling first; Premium carries a "Best" tag, Plus "Most popular".
- **My activity** shows one number per tile: what is left (no "7/10").
- **Dashboard**: every member feature the app reads is editable (added compliments, conversations kept, voice notes, other countries, incognito); -1 (unlimited) only where the app understands it, checked on the server too. Overview adds plans (Free / Plus / Premium / in welcome) and the last 24 h (likes, matches, messages, boosts, blocks, sign-in codes).

## v0.34 — Verification first, flags everywhere, appointments
- **Phone number**: every country's calling code (244) with its flag. Flags are bundled images (`mobile/assets/flags/cc/*.png`, from Noto Emoji, Apache 2.0) so they look the same on Android, iOS, Windows and Linux — emoji flags don't render on Windows. The picker searches by name (Arabic, English, French), by code (`971`, `+44`) or ISO letters; the chosen country and the phone's region come first, then A–Z. `CountryFlag` replaces emoji flags in every picker, the nationality capsule, money currency menus.
- **Selfie**: three clear rules, each with an icon — *your face, clearly* · *only you* · *the gesture, right now*. Every automatic check still runs; each belongs to one rule, and the result screen marks the rule that failed. The team reviews by hand.
- **Hidden until verified**: a new account is not shown to anyone until the team approves it (`olfa_candidate_ok` requires status ACTIVE + profile review; before, pending accounts appeared marked "under review"). Meanwhile Explore is browse-only: the server ignores a pending account's filters, and any action (like, pass, compliment, undo, filters, opening a profile, boost) slides up the **verification status sheet** — profile sent · selfie sent · team review · shown to members, with the one next step (take the selfie, see why and fix, or verification details).
- **Profile**: the first part reads like the Explore card — name and age, verification mark, city · occupation and nationality / religion / marital status capsules on the photo.
- **My profile**: completeness is a ring around the photo (the percent sits on the ring; tap to complete).
- **Members can't become counselors**: no "register as a counselor" entry in member screens (the account type is fixed at sign-up; DB trigger `users_account_type_guard`).
- **My appointments**: Upcoming / Past; the next session first with a calendar date, the time in the member's own time zone, a countdown and its steps (booked · paid · confirmed · session); each booking keeps its actions (pay, cancel, chat, rate). Bookings waiting for a rating come first in Past.
- **Rating a consultation**: four short steps with a progress bar (did it happen → ratings with a word for each star value → next steps → safety and a comment); back goes to the previous step; the answers and rules are unchanged.
- **Counselor plans**: the platform commission falls as the plan rises — Free 15 % · Plus 12 % · Premium 10 % (feature `commission_percent`, 0–30, editable per plan in the dashboard, also on Free). The PAID trigger takes the counselor's plan at payment time (`olfa_counselor_commission`); wallet and plan cards show the same number.

## v0.35 — Messages audit
- **List**: my last message shows its ticks (sent ✓ · delivered ✓✓ · read ✓✓ in burgundy, read only when both keep receipts on — the server sends `lastMessage.status`), and updates live from delivery/read events; "typing…" replaces the preview while the other person types (clears after 8 s or when their message arrives). The time turns burgundy and bold with unread messages; the count caps at 99+. Voice, photo and compatibility previews use icons, not emoji; multi-line previews stay on one line in their own direction.
- **Swipe** a row toward the start to archive (or restore) with Undo; long-press still opens the full menu.
- **Header badges** show only what needs attention: unread archived chats, re-match requests waiting for an answer (before: the total in each folder).
- **Thread**: day separators read Today / Yesterday / the weekday / the date; messages from the same person within 5 minutes are grouped (tight spacing, one rounded top); a "New messages" line marks where unread messages began on opening (gone once I reply); the jump-to-latest button counts messages that arrived while scrolled up; the header says how recently they were active when not online (coarse buckets, privacy rules unchanged); each bubble is read aloud as one line (sender, text, time); the composer scrolls to the new message at once (optimistic) and its character counter follows the reading direction.
- Unmatched rows are no longer faded with opacity (contrast): the name is muted instead.

## v0.38 — Arabic font: Rubik
- Arabic text everywhere is set in **Rubik** (SIL OFL): the app, the dashboard, the website, the live preview, the logo wordmark and the native ad cards. It replaces Tajawal. Latin text stays Montserrat, and figures are always Montserrat.
- App: static weights 400 / 500 / 600 / 700 / 800 are cut from the upstream variable font by `mobile/scripts/fetch_fonts.sh`, which also checks that the file has Arabic glyphs. Rubik's Arabic is drawn larger than Tajawal's, so the Arabic type steps are now only half a point above the English ones, with a little more line height.
- Web, dashboard and preview load Rubik from Google Fonts. The dashboard's Arabic base size is 15.5 px and the website's 17 px (both were 1 px larger with Tajawal).

## v0.39 — "About you" as a guided journey
- Sign-up step 3 is now **six short chapters**, one per screen. The edit page still lists every chapter on one page.
- The chapters, in order:
  1. The basics: name, where you live, nationality.
  2. Family: marital status, children.
  3. Studies and work, with languages.
  4. Faith and values.
  5. Lifestyle (optional): height and weight, smoking, relocating.
  6. About you: marriage timeline, bio, interests.
- Each chapter shows:
  - a big icon, "part n of 6", a time estimate or "optional", a question-like title and why it matters;
  - its fields;
  - one useful tip (privacy, editing later, how faith data is used, how to write a bio).
- **Only the chapter's own required answers** are checked when moving on. The missing fields are highlighted, and the page scrolls to the first one.
- A strip of chapter icons shows done (✓), current and coming chapters. Finished chapters can be reopened directly. The main sign-up bar moves forward inside step 3 (`SetupProgress.partial`).
- A **completion ring** in the top bar fills as the person types.
- Encouragement between chapters ("Nice! 4 parts left", "Last part — almost there!"). The optional chapter offers "Skip for now".
- Slide transitions follow the reading direction (and back goes the other way), and are reduced with Reduce Motion. A light haptic on each step.
- Back (button, gesture or system back) goes to the previous chapter before leaving the page.
- A **last look**: a big completion ring, each chapter with a one-line summary of its answers, a ✓ or a warning, and Edit. Continue moves on to partner preferences, or jumps back to the first chapter still missing something.
- Answers are saved on the device as they are typed, so the journey **resumes at the first unfinished chapter**.
- Height and weight are now asked once, in Lifestyle (they were also on the gender page).

## v0.40 — Glass action bars, matches row, chat settings, composer

- **Action bars** (Continue · Save · Send · Book · Subscribe …) float in the same dark frosted glass as the tab bar: `OlfaGlass` (σ 18 blur + 1.4 saturation, brand black 70 %, 14 % border, top light rim, soft shadow; opaque black with "increase contrast") is now shared by `FloatingNavBar` and `GlassActionBar`. `GlassActionLayout` measures the bar and pads the scroll view by exactly that height, so the bar never moves with the content and never hides the last field; it sits above the home indicator and rises with the keyboard. Used by `FormPage` (all form/setup pages), the "About you" journey, the counselor book bar and the plans page. Text and outlined buttons turn light on the glass; the primary button stays burgundy.
- **Matches row** above the chats: new matches (no chat yet) first with a burgundy ring and a dot, then matches with unread messages (burgundy ring), then the rest (light ring); fixed 64-pt columns, one-line first names, 20-pt inset like the list, "See all" → Matches. A tap opens the chat or starts it with the usual confirmation and daily credit (`openMatchChat`). Hidden when there are no matches. Preview: fixed the old row whose avatars inherited the 132-px completeness ring.
- **Chat settings** (gear on the Messages header): *What others see* — online status and read receipts (the same server-enforced, reciprocal privacy settings); *On this phone* — Enter to send, message previews in the list (off → "New message"), in-app sounds, chat text size (small / normal / large with a live sample). Device preferences are stored in secure storage (`chatPrefsProvider`), never sent to the server.
- **Composer**: grows line by line up to five lines, then keeps that height and scrolls inside with a thin scrollbar (`ScrollController` + `Scrollbar`, clamping physics); the return key adds a line unless *Enter to send* is on. Preview: same cap (134 px), thin thumb, the conversation stays pinned to the newest message while the field grows, and the draft, its height, caret and focus survive re-renders (typing indicator etc.); Ctrl/⌘+Enter sends.
- Fixed: the preview's "0/500" counters under limited text areas now update while typing.

## v0.41 — Room for chats, match → chat, stay signed in, app lock, phone plans, versions

- **Messages** no longer show a matches row: the conversations get the whole screen (matches stay in Likes › Matches).
- **Match → chat at once**: "Send a message" / "Start chat" on a match (Likes › Matches, the "It's a match" card, the profile) opens the chat immediately — no extra confirmation — with the Messages tab underneath, so the new conversation is already first in the list and Back lands there. Starting still uses one daily credit; with none left the member is told and nothing opens.
- **Stay signed in**: the app signs out only when the member does (or the server ends the session: signed out elsewhere, account closed). Offline/timeouts never sign out; refresh is retried quietly; a lost refresh reply is recovered (60-second reuse window). No OTP is spent on reopening the app.
- **App lock**: reopening asks only for Face ID / fingerprint (whatever the phone has), on a cold start and after a minute away; "Not your account? Sign out". On by default where biometrics exist; Settings › Sign-in.
- **Phone numbers per country**: the number field shows a real example of the chosen country, accepts spaces / a leading 0 / the pasted country code, and explains a wrong number in words (how many digits a mobile has there, or what one looks like). Same rules on the server.
- **Change mobile number** (Settings › Account › Mobile number): current number masked → new number → code sent to the new number → confirmed; other devices are signed out.
- **Version & updates** (Settings, bottom): installed version and build, last update date, "Check for updates". Android installs updates in the app through Google Play (immediate when required, in the background otherwise); iOS opens the App Store (Apple doesn't allow apps to install updates themselves). A build below the minimum set in the admin panel is covered by "Update to continue".
- **Admin sidebar**: main sections (Home · Members · Safety & reports · Consultations · Revenue · Support · App · System) with their pages indented under them; a section opens by itself when one of its pages is open and remembers being folded. New page: **Versions & updates** (per store: version, build, oldest allowed build, release date, what's new).

## v0.42 — Action buttons in their place

- The glass action bar is always pinned to the **bottom of the screen**, also on short pages (it used to sit right under the content on "Rate a consultation" and "Edit profile › Basics").
- Nothing shows **below or beside** the bar any more: that band is solid white down to the screen edge (content only passes behind the glass itself, as under the tab bar). App: `GlassActionLayout` paints the band around the capsule; preview: the same band via the bar's shadow.
- Preview on phones: the preview controls fit in one row that scrolls sideways and the phone is placed below them (it used to slide under a four-row toolbar, hiding the top of each screen).

## v0.43 — A calmer action button that appears when it's wanted; a lighter "About you"

- **The main action is part of the glass**, like the tab bar: no burgundy fill. White label on the dark frosted glass, and the icon in the brand colour — a burgundy disc with a white glyph (a burgundy glyph alone would not be legible on the dark glass). Disabled: dimmed label, grey disc. App: `PrimaryButton` switches to this look inside `GlassActionBar` (`OnGlass`); preview: same.
- **It appears when it's wanted.** On a page that scrolls, the bar is hidden at the top, slides in while scrolling down, stays at the end of the page, and steps aside when scrolling back up. It is always shown when the page fits the screen, once what's needed is filled in (`ready`, e.g. a valid number + accepted terms, a 6-digit code, a complete "About you" part), with the keyboard open, when focus is in it, and for screen-reader / switch users. Reduced motion: fades only.
- **One action on the glass.** Quieter second choices ("Have an account? Sign in", "Change number", "Resend code", "Later") are links at the end of the page (`FormPage.secondary`), not a second button on the bar.
- **"About you" without the clutter**: the completion ring, the sign-up progress bar, the icon strip, the chapter header card (icon tile, "Part 1 of 6", time chip), the tips and the "N parts left" line are gone. What's left: the title bar, one thin six-segment progress line with "1/6 · Basics & location" (and "Optional" when it is), the question, one line of why, and the fields.

## v0.44 — Labels inside fields, a quieter Messages page, reviews as notifications

- **Field names sit inside the field** (small, at the top; the example shows under them): text fields, pickers, drop-downs, date of birth and the phone number (the country button is exactly as tall as the field; the error line goes under the whole row). Theme: `floatingLabelBehavior: always`. A link that lived in a label ("Use my location") is now under its field. Choice chips keep their heading above them (they are not fields).
- **Messages**: no "3/5 conversations" counter above the chats.
- **"How was your session?"** is a notification (Notifications › Consultations) that opens the review directly (`/consultations/mine?rate=<id>`); the banner on top of My consultations / Consultations is gone. The server already sends `REVIEW_REQUIRED`.
- **Second choices** ("Later", "Have an account? Sign in", "Change number", "Resend code", "Forgot…") are a plain word **under** the glass button, on the white band — never above it, never a button.
- **Profile actions** (pass · like · compliment) are pinned at the bottom in the same glass capsule as the tab bar (`PinnedGlassBar`): white icons on the glass, the heart a brand-colour disc; the band around it is white, so nothing shows beside or under it.
- **Fonts**: every style names Montserrat first and Rubik as its fallback, in all three languages — Arabic letters are Rubik, Latin words and all figures inside them are Montserrat (app `fontFamilyFallback`, preview / website / admin font stacks). Montserrat 800 is loaded in the preview.

## v0.45 — "All pages" matches the single-page view

- In the preview's **All pages** gallery each phone is a picture, not a scroll view: the glass action bar (and the profile's pass · like · compliment bar) now sits at the bottom of every phone screen, with the second choice as a word under it, the brand-colour icon on the button and the field names inside the fields — exactly as in the single-page view. (Before, the gallery skipped those touches and the bar could land in the middle of the screen.)

## v0.46 — Activity dot colours

- The activity dot (on profile photos/avatars, the Discover card tag, the profile under the place line, the chat header) is coloured by how recently the person was active: **green** — online now or active in the last 24 hours · **orange** — more than a day ago, up to a week · **red** — more than a week ago. These three status hues (#1FA463, #F08C00, #D92D20) are the only colours outside the brand palette, as signals.
- Nothing is shown when the person (or the viewer) doesn't share activity — reciprocal, as before — or for closed conversations and consultations.
- Server: a new `older` bucket (more than a year) so a long-inactive member still shows red instead of nothing; still coarse buckets, never a precise time.

## v0.47 — Short videos in the six slots; browse Discover up and down

- **A slot can hold a video.** Tapping an empty slot asks: photo, video from the gallery, or record a video (front camera). Up to **15 seconds**, and it must show the member. A filled video slot shows a play mark and "15s"; a cross removes it like a photo.
- **Trimmed and re-encoded on the server**, whatever the phone sent (MP4, MOV/HEVC, WebM, 3GP — checked by magic bytes, ≤ 150 MB): the first 15 s are kept (`-t 15`), auto-rotated, scaled without upscaling to an **HD** rendition (long side 1920 px, CRF 20) and an **SD** one (720 px, CRF 23, used in Discover to spare mobile data), H.264 High · yuv420p · 30 fps · AAC 128 kb/s · MP4 with the index first (`+faststart`) — it plays at once on every iPhone, Android phone and browser. All metadata (location, device, chapters) is removed. A poster frame becomes the usual image variants (and the blurred copy while photos are hidden until a match — the clip itself is never sent then). Clips under 2 s, smaller than 360 px or unreadable are refused with a reason.
- **It must be you.** Like photos, a video is private until a reviewer approves it. The reviewer sees it next to the verification selfie (muted loop in the review page). When a face service is configured (Rekognition `CompareFaces`), three frames are compared with the selfie and the best similarity is shown to the reviewer; without one the page says "compare the face with the selfie yourself". The automatic score never approves on its own.
- **Main video plays by itself** in Discover: muted, looping, only on the card on top and only while the app is in front (paused under the next card, off screen, or in the background); it never interrupts the member's music. A "0:12"-style tag sits under the activity tag. On the profile page it plays in HD while its page is shown.
- **Photos are sharper**: the app sends up to 3072 px at JPEG 92 %; the server keeps 2048 px (WebP q90), 1080 px card (q86) and 320 px thumb (q78), sizes up to 20 MB.
- **Discover scrolls up and down.** Swipe **up** for the next profile, **down** to go back to the one you scrolled past — free on every plan (Free, Plus, Premium): nothing is sent, no like, pass or undo is spent, and a profile skipped this way stays undecided. Left / right (like / pass) and the action buttons are unchanged; the first clear move decides which it is. Screen readers get "Next profile" / "Previous profile" actions; the preview also takes the mouse wheel.

## v0.48 — Faster page-style browsing; a clearer profile page; Media & data settings

- **Browsing up and down moves like pages.** While the finger moves, the next profile comes up from below (or the previous one down from above) at full size and follows it; letting go finishes in ~200 ms. A light flick is enough (≥ 0.5 px/ms), or a pull of 12 % of the card. With nothing in that direction the card springs back. Still free on every plan.
- **Buttons are unaffected.** Like / pass / compliment / undo work right after browsing (the gesture direction resets for the buttons). Undo only reverses a decision (like / pass), so it stays disabled after a browse, as before; after an undo, profiles scrolled past beyond the restored one are forgotten. Opening a profile and going back returns to the same card.
- Preview fix: a mouse moving without a pressed button is never a drag, and the starting point is kept even if the card is redrawn while pressed.
- **Profile page, reorganised:** a taller photo (3:4); an "at a glance" strip under the name — match %, marriage timeline, status, education — each with its icon; every section with its heading (icon tile + title) above a white card; answers as rows (question in grey on the reading side, answer in bold on the other) instead of grey tiles. The section chips pin below the status bar.
- **Actions where they are in Discover:** compliment · pass · heart in a column on the reading-start side (right in Arabic), the heart lowest and largest; the list leaves room so the end of the profile is never hidden. A profile you're matched with keeps its single "open chat" button pinned at the bottom.
- **Settings › Media & data (new):** *Autoplay videos* (on by default; off = the video waits on its first frame with a play button, a tap plays it) and *Data saver* (720p video everywhere, only the next card's photo fetched ahead). Remembered on the device.

## v0.49 — Automation: matching, daily picks, mutual interest, account rules, notifications

1. **Automatic matching** (already in place, unchanged): Discover ranks people by age, location, preferences, interests and the required traits, both ways (mutual hard filters + compatibility score).
2. **Smart scheduling — Today's picks.** Each member gets a fixed set of picks (default 7) per **local** day, prepared at 09:00 in their own time zone (or on first open). Rotation: nobody is picked again within 30 days; people never shown before come first; in a small community the ones picked longest ago fill the set. Picks don't count as "shown" in Discover and cost nothing. One alert per day ("Today's picks are ready"). App: ✦ button in the Discover header → a grid with "New" marks and "new picks in …". Rules: `matching.picks` `{count, rotationDays, hour}`.
3. **Mutual interest.** When the second like lands the server opens the conversation for both at once (`conversations.auto_opened`), emits it live to both inboxes and sends each one alert ("your chat is open"), never twice per match. The daily "start a chat" credit is spent by whoever sends the first message, so plans are unchanged. Accepting a re-match request now tells the person who asked. Setting `matching.autoOpenChat`.
4. **Automated account management** — built on what the database already did (reports → immediate hold, banned phones/devices refused at sign-in):
   - no activity for 60 days → hidden from Discover until the next visit (`users.dormant_at`, cleared automatically on return), one alert;
   - signed in on a banned account's device, or a photo identical to one on another, older account → **on hold** (hidden, no new likes, chats continue) + a flag;
   - more accounts on one device than allowed → flag only.
   Nothing is banned or deleted automatically; every action is in the audit log. Dashboard › Safety › **Automation & rules**: the rules in force, what ran in the last day, and the flags — *Dismiss* lifts a hold these rules placed, *Confirm* keeps it. Rules: `automation.accounts`.
5. **Dynamic notifications without repeats.** New: "Someone new for you" (when a new member is approved, the active members they mutually fit hear it, each at most once a day), "Today's picks". Repeats are dropped atomically per member and kind (`notification_throttle`): one alert per chat per 60 s, one like alert per 30 min, one match alert per match. Push switches are now saved on the server — Matches · Likes · Messages · Picks & new members — and the server respects them (the in-app list keeps everything). Settings: `notifications.messageGapSeconds`, `likeGapMinutes`, `suggestionGapHours`, `newMemberAlerts`, `newMemberAudience`.

Jobs (worker, queue `automation`, hourly, idempotent): picks :05 · new-member alerts :20 · account rules :35.

## v0.50 — Operations: nightly maintenance, complaints triage, system health

See `docs/OPERATIONS.md`. In the app: a simple support question gets a ready answer at once, marked "Automatic answer" with "Didn't solve it? Reply and a member of our team will take over." Dashboard: **Complaints center** (Support) and **System health** (System).

## v0.51 — Compatibility questions: weighted rounds, a shared report, new packs over time

1. **Dynamic questions in the chat.** The bank covers money & expenses, future goals, family roles, lifestyle and marriage expectations. Both people get the same topics (a man's and a woman's version where wording differs), grouped by area. A question marked **Core** shows the tag in the questionnaire.
2. **Independent answers.** Each person answers alone; the other side only ever sees progress ("answering", "finished"), never an answer. The database refuses a result, and the server refuses a report, until both finished the round.
3. **Weighted compatibility.** Per topic, agreement = 1 − |a − b| / range. Each question has a weight (1–10) and a tier: **Core** — money contribution, children, work, faith, big decisions, home with in-laws, marriage timeline (more in later packs) — and **Secondary** for everyday preferences. Core and secondary are averaged apart; the total is **70 % core + 30 % secondary**. Every card shows both numbers and the five areas.
4. **Shared report** (button "View report" on the result card, or from the round history). Same for both, with both answers side by side:
   - **Worth talking about** — far apart (< 50 %), or any core topic not in agreement;
   - **Differences** — 50–74 % on a secondary topic;
   - **Where you agree** — ≥ 75 %.
   Core topics come first. A note says the answers are shown because both finished.
5. **Continuous assessment.** Questions come in **packs** with a release date (pack 1 "The essentials", pack 2 "Everyday life and family" from 9 Dec 2026, pack 3 "The future together" from 23 Dec 2026). After a result, the next round opens from the next released pack with topics this chat has not answered — **no topic is ever asked twice in the same chat** (enforced in the database) — once `compat.roundGapDays` (default 7) have passed and at least `compat.minTopicsPerRound` (4) new topics exist. Both get one alert when it opens; the chat shows a one-line "New questions available · Start round 2". Every result is kept: the sheet shows each round, the change since the previous one (+/−), and all rounds together.
6. **Dashboard › Compatibility questions:** tier and pack per question, **Question packs** (title, release date, core/secondary counts, rounds started), rounds finished per round, average score per round and the average change between consecutive rounds. Still totals only — no one's answers.

The preview opens the next pack right after a result so the flow can be tried; the server waits for the gap and the release date.

## v0.52 — Compatibility, calmer and simpler

- **Intro:** one icon, one sentence, three facts (about 3 minutes · N questions · your answers show only in the shared report), the five areas as small tags, one button.
- **One question at a time** instead of a long list: a thin progress line, the area and "2 / 15" above, the question large, the answers as full-width rows with a round check. Tapping an answer saves it and moves to the next unanswered question after a short pause (~220 ms, no motion with reduced-motion on). Back / Next stay at the bottom with the other person's status between them.
- **Done:** a check, "You're done", the waiting line and the other person's status; "Review my answers" walks through them again.
- **Result card in the chat:** one big number, core and secondary as two thin bars, "N topics worth talking about", and one "View report" row — the five areas moved into the report.
- **One report** (the sheet turns into it as soon as the result arrives): round chips when there are several (with each score), the ring with core/secondary and the change since last round, three tabs — **To discuss · Different · Agree** with counts (opens on the first non-empty, To discuss first) — each topic with both answers, "By area" folded away, then the next round (button, or its date). The separate overview with history rows is gone; the round chips replace it.

## v0.53 — Website optimisation, VPN / proxy / Tor blocking, location checks, monitoring

- **Website:** audited every page at 320 / 390 / 768 / 1280 px (no overflow, no broken links, one h1, descriptions present). Fixed: the section menu disappeared on phones (now a scrollable row under the header), no skip link, anchors hidden under the sticky header, the FAQ "+" used `float: inline-end` (ignored before Chrome 118), small language links. Faster repeat visits: CSS and the site script get a content hash and are cached a year; HTML always revalidated; Brotli / gzip; a content security policy; `/en` → `/en/`. Every internal link and asset is checked at build time.
- **VPN blocked (app):** a full screen over the app — "Turn off your VPN to continue" (or Tor / proxy / server / too many requests), three steps, "I turned it off — try again", and why we ask. It checks again by itself when the person returns from Settings. Nothing underneath is lost. The **site** shows the same message over its landing pages; the policies stay readable.
- **Dashboard › Safety › Network security:** policy (block / record only / off, kinds, team exemption, members allowed from anywhere, burst limit), refusals by kind and country, the address lists and when they were refreshed, test an address, the team's ranges (allow list first), location flags, recent refusals.
- **Dashboard › System › Monitoring:** outside checks with a 24-hour strip per target, certificate days, API error rate and p95, page speed p75 (good / needs work / poor), server and app errors, the reports, "Send report now".

See `docs/OPERATIONS.md` §4–5 for what is detected, what is stored, and the steps before switching to block in production.

## v0.54 — Design and UX consistency pass

Checked every app screen (64) in Arabic and English, phone size, and all 25 dashboard sections at 1440 and 1024 px, by script and by eye. Fixed:
- **Profile page:** the floating decision column covered the details while reading (labels like "Nationality" hidden behind the buttons). Over the photo it stays a column on the reading-start side, as in Discover; once the photo has scrolled away it docks into one bar at the bottom, heart first on the same side. The status bar area turns white at the same moment, so no text runs under the clock; the pinned section chips cover it too.
- **Identity colours only:** the few stray greys (#555, #6b6b6b, #777, #8a8a8a, #F3F3F3) are now shades of the brand black or the brand grey.
- **Readable small text:** activity stats 10.5 → 11.5 px, message times 10.5 → 11 px.
- **Tap targets:** the links under the main buttons ("Already have an account? Sign in", "Change number", "Later"…) are 44 px tall, not 34.
- **Screen readers:** every switch says what it switches (its row's text) and its state; icon-only buttons (chat options, edit photo, send…) have names.
- **Languages in the language of the screen:** a counselor's languages and the booking summary showed "العربية" in English; now "Arabic" (and "الإنجليزية" in Arabic). The booking summary keeps its parts in order whatever the script.
- **Counselor desk:** "Confirm & schedule" wrapped onto two lines → "Confirm time" (تأكيد الموعد).
- Field labels start with a capital in English and French.

## v0.55 — The app is called Meetedia (ميتيديا)

- **Splash:** the name is written as a signature — "Meetedia" in a script face (Great Vibes, SIL OFL) appears left to right as if the pen were moving, then one swash is drawn beneath it (~2 s; the splash now stays 2.4 s so it can finish). Always the Latin name, in every language. With reduced motion it simply appears. In the preview the writing starts only once the script face has loaded, so the pen never writes in a fallback font.
- **Renamed everywhere people see it:** app name (store name, home-screen label `CFBundleDisplayName` in ar/en/fr, permission prompts), every app string (ar/en/fr), policies (website and app, one source), website titles and pages, dashboard, push and SMS texts, payment sheet merchant name, authenticator label of the admin 2FA, API docs title, monitoring reports, preview, documentation. Arabic: «ميتيديا».
- **Addresses:** policy links and contacts now use the site's own domain — `sukna.online/...`, `privacy@sukna.online`, `safety@sukna.online` (all moved to `meetedia.com` in v0.56). The sign-in SMS's last line (`@domain #code`, for code autofill) now uses `sukna.online`; a migration moves existing installs that still had the old default.
- **Kept on purpose (never shown to anyone):** code names and prefixes (`olfa_*` database functions, `Olfa*` classes, `package:olfa`, `OLFA_API_BASE`, `X-Olfa-Net`, Redis keys, notification channel ids), the stored answer value `'OLFA'` of consultation reviews, store product ids (`olfa.plus.monthly` …) and the Android package / iOS bundle id — renaming those would break stored data, running jobs and products already registered in the stores.

## v0.56 — meetedia.com, ready before the purchase

- Everything that names an address now uses **meetedia.com**: policy links, the website's canonical links / sitemap / robots, the default SMS domain for code autofill (a migration moves existing installs), dashboard help texts, configuration examples. The website still runs on `sukna.online` until the purchase: `SITE_ORIGIN=https://sukna.online npm run build` keeps its links correct meanwhile.
- **Role mailboxes:** `support@` (site footer, Terms, store support email), `privacy@` (Privacy Policy, account deletion without the app), `safety@` (community and child-safety contact), `pro@` (Professional policy, counselors), plus `legal@`, `admin@` (store and service accounts) and `noreply@` — all `@meetedia.com`.
- The website build writes `/.well-known/apple-app-site-association` when `APPLE_APP_ID` is set (iOS code autofill from the SMS).
- `docs/DOMAIN.md`: the switch-over list for the day the domain is bought (website, SSL, redirect from sukna.online, API on `api.meetedia.com`, DNS with SPF / DKIM / DMARC, mailboxes, app build flags, store URLs, Search Console).

## v0.57 — Monochrome identity; the name is the logo

- **The logo is the name itself:** "Meetedia" written in Great Vibes, spelled M·e·e·t·e·d·i·a, in black on light surfaces and white on dark ones. The heart / partners symbol is gone everywhere: app (`OlfaLogo` now draws the wordmark), splash, language page, match screen, side navigation, app lock and version pages, website header and footer, admin panel, favicon (a hand-drawn white "M" on black), and the brand files (`mobile/assets/brand/README.md` lists what was removed and why).
- **Splash:** white background, the black signature written left to right as before, the tagline in muted grey under it — nothing above the name.
- **Colours (Threads-style monochrome):** black `#000000` is the only accent and the text colour, white `#FFFFFF` the background, grey `#EFEFEF` for fills and dividers; tints are black at low opacity. The names stay (`OlfaColors.primary` is now black), so every component followed without changes to structure or features. Activity dots (green / orange / red) are the only hues left, as before.
- **Kept readable on dark cards:** tags and chips that used the accent on black surfaces (Plus "most popular", featured counselor, live session chip, wallet "held" bar, "who saw you" tile) are now white or white-tinted. The floating action bar and tab bar glass are darker (88 %) so they read as black, not grey.
- Older entries above that say "burgundy" describe the accent colour, which is now black.

## v0.58 — Review pass: black splash, a better wordmark, English first

- **Splash:** black, with the name written in white in the middle (white status-bar icons; the native launch screen is black too, so there is no flash).
- **Wordmark font:** the name is now set in **Instrument Serif Italic** (Google Fonts, SIL OFL), a modern display serif that stays crisp from the 22 px header to the splash, instead of the Great Vibes script, which was hard to read at small sizes. Same font in the app (`OlfaLogo`, `SignatureWordmark`), the website, the admin panel and the brand files; the left-to-right "writing" reveal and the swash on the splash stay.
- **English is the main language:** the source strings and the fallback were already English; the language list now starts with English after the phone's own language, and the **website moved English to the root** (`/`), with Arabic under `/ar/` and French under `/fr/`. Old `/en/...` addresses redirect there. On a first visit a browser set to Arabic or French goes to that language; a language picked in the header is remembered in the browser (no cookie). The app keeps following the phone's language (Arabic, English or French; anything else → English).
- **Contrast review after the colour change:** every screen was checked for text or icons that disappear on their background. Fixed: empty rating stars (now visible grey), and the profile's decision buttons — on tall phones the photo doesn't reach the bottom of the screen, so the floating column sat on the text; it now docks into the bottom bar whenever the photo doesn't reach the bottom.

## v0.59 — The Map replaces consultations

- **Consultations are gone, everywhere:** the Advice tab, the counselor directory, booking, my consultations, the post-session questionnaire, professional (psychologist / family counselor) sign-up and accounts, the counselor desk, wallet, payouts, counselor plans and the professional policy. In the admin: counselors, consultations, integrity cases, withdrawals, counselor plans and commission. The database migration `20261211100000_remove_consultations` drops their tables and types (pre-launch; no real data). Every account is a member account.
- **The Map tab** (where Advice was): a full-screen monochrome map of members near you who chose to appear, within 50 km. Top: "Near you · Within 50 km" with a black **visibility pill** (opens the choice), and a one-line status under it. Bottom: a "my area" button and the nearest people as cards (tap a pin to bring its card forward, tap a card to open the profile). Before a location is set, the map is greyed and asks for an approximate location.
- **How people near you see you** — one choice, on the map itself and in Privacy & security:
  - **Hidden:** not on the map, not among the nearest, and no distance on your profile.
  - **Nearby only** (default): a rounded distance among the nearest — never a point.
  - **On the map:** a point in an approximate area of about 2 km, placed by the server with a keyed offset (`MAP_HMAC_SECRET`) — never the real spot. Existing members who had hidden their city start as Hidden.
- Policies (terms, privacy, community, account deletion) were updated in Arabic, English and French: consultation, professional, wallet and payout terms removed; how the map uses an approximate location added. `/professional/` redirects to the terms.

## v0.60 — Chats, live updates, settings

- **Consultations:** a last sweep removed the remaining mentions (payments footnote, an old navigation test, the Stripe dependency, documentation).
- **Settings regrouped:** *You* — account · privacy & safety · **map & location** (visibility on the map, update my location, keep my area current, show my city) · *Staying in touch* — notifications (with **message previews**) · **chats & media** (chat settings, read receipts, video) · subscription · *More* — language · help · policies.
- **Map:** precise location fix first (then coarse, then last known), still rounded to ~1 km on the phone; the area updates by itself after a move (when allowed); the open map refreshes every minute without flicker (same `version` = nothing redrawn) and at once when someone around changes how they appear; map tiles cached on the phone.
- **Live everywhere:** the server's `sync` events refresh likes, matches, notifications, plan, profile, map and the chat list the moment they change; returning to the app reconnects the chat at once.
- **Messages:** sent over the open socket (no new HTTPS request), uploads in parallel, push alerts sent without delaying the sender, high-priority alerts that arrive with the app closed (see docs/PUSH.md).
- **Attachments:** up to **4 photos at their original size** (only EXIF/GPS removed; a light preview for the bubble, the original full screen) or up to **4 documents** (PDF, Word, Excel, PowerPoint, text; ≤ 25 MB; checked by their bytes; macros refused; always downloaded, never opened inside the app).
- **Writing:** the field and every bubble follow the language typed — Arabic right-to-left, Latin left-to-right — whatever the app language; **1,500 characters** per message, the count appears from 1,300.
- **Disappearing messages** per chat: off · 1 min · 2 min · 5 min · 1 h · 1 day · 1 week, from the chat menu or the strip under the header; either person can change it, both see a notice; each message gets its deadline from the server clock, leaves both screens at that second and is deleted with its files within a minute.

## v0.61 — One plan (Premium), "interested in", Spanish

- **Premium is the only paid plan.** Plus is gone everywhere (app, server, database, dashboard, policies, site, preview); existing Plus subscriptions became Premium (migration `20261211130000_premium_only`). Free vs Premium:

| | Free | Premium |
|---|---|---|
| Likes a day | 25 | 300 |
| New chats a day | 3 | 50 |
| Undos a day | 1 | 30 |
| Compliments a month | 5 | 30 |
| Boost | every 48 h | every 24 h |
| Daily exposure share | 60 | 150 |
| Conversations kept · voice notes | 10 · 15 per chat | unlimited |
| Filters, other countries, who liked / viewed you, incognito, no ads | basic | all |

- **Three lengths:** 1 month · 3 months · 1 year (store products `olfa.premium.monthly / quarterly / yearly`, `olfa_premium / _quarterly / _yearly`). The plans screen and the paywall show a length picker with the store's own localized price, the price per month and "Save n %"; a year is pre-selected. Changing the length takes effect at the next renewal. Recommended prices per storefront (about USD 15 a month in the Gulf, Europe and North America, regional prices elsewhere, ~22 % off for 3 months and ~50 % off for a year): `shared/pricing/premium_prices.tsv` → `docs/PRICING.md`. The stores remain the source of truth for what members pay.
- **"Interested in": women · men · both.** Asked right under gender at sign-up, and editable at the top of Partner preferences. Members of any gender can now meet (marriage, a relationship or friendship). Explore reads one pool per gender and mixes every page: women → about 75 % women and 25 % men, men → the other way round, both → a random mix (`backend/src/domain/gender-mix.ts`, same rule in the app's demo `shared/utils/gender_mix.dart`). The opposite-gender trigger on likes/passes, the same-gender `404` on profiles and the opposite-gender filter of the Map were removed (migration `20261211140000_interested_in`); existing members were set to the other gender (man → women, woman → men). Policies, site and help say so.
- **Spanish, the fourth language** (app, push, SMS, help, compatibility questions, policies, website `/es/`, live preview). The app follows the phone (iOS Settings › Meetedia › Language and Android 13+ per-app language list Spanish too). Reference data in Spanish: countries and languages from CLDR, nationalities (masculine/feminine), 517 occupations, 27 fields, religions and sects, ethnicities, and a new "Spanish-speaking countries" search group (21 countries). The team's dashboard stays in Arabic, English and French; FAQ entries the team adds later without Spanish are shown in English to Spanish-speaking members (migration `20261211150000_spanish`).

## v0.62 — Open to everyone, one owner per account, a cleaner sign-up

- **Unlimited for everyone (Free and Premium):** voice notes, conversations (no locked chats) and undo. Premium likes: **150 a day** (was 300). Migration `20261211160000_unlimited_for_all` (-1 = unlimited, still editable in the dashboard); the welcome period never limits undo.
- **Every account is its owner's.** "Who is this account for?", family-managed accounts, the "Managed by …" notice, Settings › Account management and the dashboard panel are removed for good (app, server endpoints `/me/manager`, table `account_managers` dropped by migration `20261211170000_no_managed_accounts`, policies, preview). Sign-up: gender → about you → partner → location → photos → selfie (6 steps).
- **Create your account:** no notes under the number, no name inside the number field (only an example number; screen readers still hear "Mobile number"), and two separate agreements, each with its own check and a "Read" link: Terms of Use, Privacy Policy. Both are required.
- The minimum age stays 18 (law, App Store / Google Play rules for dating apps).

## v0.63 — Centred age page, lighter sign-in and profile pages, heart boxes, map controls

- **Confirm your age:** icon, title, text and the date field are centred, like the code page.
- **Sign in:** the two notes under the number ("the code arrives in seconds…", "no password…") are removed (keys `signInPointCode`, `signInPointNoPassword` deleted).
- **About you › basics:** no city field — country and region/emirate only. The region is required when the country has regions. Cards and profiles show the region name (`placeLabel`). The server's `city` is now optional in `POST /me/profile` (missing = the region code, else the country), so older apps keep working; the column is unchanged.
- **Gender page:** "Who would you like to meet?" is its own section (divider, title, three tiles with icons and a one-line mix); the support note is a small lock caption.
- **Verification selfie:** the copy says only that the selfie **will be verified** — no mention of a team, manual review or who looks at it. The "a woman from the team reviews my selfie" switch is removed from the app (the server field `preferFemaleReviewer` stays, sent as `false`). The privacy policy keeps its legal disclosure of how verification works.
- **Add your photos:** the four tip lines become one short paragraph.
- **Heart page:** Liked you · Matches · Viewed you · My activity are four boxes with icons and counts.
- **Privacy & security:** no banner at the top; the settings start right away (the Privacy section note in Settings is removed too). "Show my city" reads "Show my region".
- **Map:** the camera glides (instant with reduced motion); zoom +/− buttons; "show everyone" fits all points; refresh with a spinner; my area. Tapping a point selects it and centres the map, tapping it again opens the profile. The preview supports drag, wheel and double-click zoom.

## v0.64 — A chat that feels like Meetedia

- **Wallpaper:** chats sit on white with a very light grey pattern of Meetedia's own signs — two linked rings, hearts, a speech bubble, sparkles and dots — in a staggered tile (`chat_wallpaper.dart`, drawn once and cached; the preview uses the same tile as an SVG background).
- **Bubbles:** mine stay black; theirs become white cards with a hairline border, and every bubble has a soft shadow so it lifts off the pattern. Day pills, the typing bubble, replies and documents follow (inner quote/document boxes are light grey on white bubbles).
- **Send button:** a paper plane in a black circle (pointing the way the text runs: right in English, left in Arabic), it grows in from the mic the moment there is something to send, presses in under the finger and gives a light haptic.
- **Sounds (Meetedia's own, generated by `tools/make_sounds.py`):** `sent.wav` — a soft rising pop when my message or voice note leaves; `received.wav` — a light droplet when a message arrives in the chat that is open (other chats keep the two-note message tone). Both are quieter than alerts and follow the in-app sounds switch and the phone's silent mode.

## v0.65 — A place for calls (not active)

- Member chats show a **call button** in the top bar (next to compatibility). Nothing is placed or connected: there is no calling code, SDK, permission, endpoint or table.
- Tapping it opens a sheet: "Calls aren't available in your region yet". Voice call and video call are listed as not available, with "We'll let you know as soon as they are" and a pointer to messages and voice notes. The wording says only that calls are unavailable where the member is. It does not claim a legal or regulatory reason.
- Support chats don't show the button (`calls_sheet.dart`; preview `SHEETS.calls`).

## v0.66 — Attach boxes, shared items, no compatibility bar
- **Attach menu:** a 3×2 grid of boxes, each a black rounded square with a white icon and the label underneath.
- **Sharing:** location, contact or bank details from the attach menu. Each one has its own form, is shown as a card in the bubble, and has a small grey note under it with advice and Meetedia's limit of responsibility. Details in docs/CHAT.md.
- **Compatibility:** the bar above the chat is removed; the top-bar icon opens it directly.

## v0.67 — Profiles that read like a social page

**A member's profile** (and "view as others"):
- The photo, name and the four key answers stay at the top.
- Under them, a pinned bar with three tabs, each with an icon:
  - **About:** the bio as the opening text, the interests, marriage and family (timeline, status, compatibility bar), and trust shown as compact verified badges.
  - **Photos · n:** a 3-column grid. The first photo is marked Main; tapping a photo shows it in the carousel at the top.
  - **Details:** basics, family, work, faith and lifestyle as clean question / answer lists.
- This replaces the long strip of nine jump chips. Only one kind of content shows at a time, so the page is calmer.
- Once the photo has scrolled away, the back button sits in the tab bar.

**My profile** has a social-style header:
- The photo with its completeness ring on one side, and three counts on the other: Liked you · Matches · Viewed you. Each count opens that tab of the heart page; the new route is `/viewers`.
- Then the name with its verification mark, the region and country, the bio (3 lines), and the completeness tip.
- Two equal buttons: **Edit profile** (filled) and **View as others**.
- The "Edit profile" row in the list below is removed, since the header has it.

## v0.68 — Stories, a clearer bar, no daily picks, one-hour boost
- **Create account / Sign in:** laid out like the code and age pages: an icon in a rounded square, a centred title and text, and the sign-in agreement line centred too.
- **Stories:** a photo or a video of up to 15 seconds stays on the profile for 24 hours.
  - **My profile:** under the two header buttons, a row with "Add story" first, then my stories. Each shows its views, or "Checking" until it is live.
  - **Adding:** a sheet offers a photo from the gallery, a video from the gallery, or recording a video. The pickers limit videos to 15 s, and the server trims to 15 s again.
  - **A member's profile:** one story bubble under the header, "Stories · n". The ring is black while there is something new and grey once everything is seen.
  - **Viewer:** full screen, with progress bars. Tap the sides to move (the reading-start side goes back), hold to pause, swipe down to close. A photo shows for 5 s and a video plays for its length.
  - **My own stories in the viewer:** they show the view count and a delete button.
  - **Privacy:** files are private and reached through short-lived signed links. Blocked people see nothing.
  - **Moderation:** a story goes live when an automated classifier passed it. A flagged one, or any story when no classifier is configured, waits in Admin › Stories. Approving it puts it live for 24 h from that moment.
  - **Server:** `stories` and `story_views` tables (migration `20261211200000_stories`). Endpoints: `POST /me/stories/upload-url`, `POST /me/stories/:id/complete`, `GET`/`DELETE /me/stories`, `GET /profiles/:id/stories`, `POST /stories/:id/view`. The hourly sweep removes ended stories and their files.
- **Bottom bar:** Chat comes first (far right in Arabic, far left in English), then Explore · Map · My profile. The last tab is labelled "My profile" ("ملفي"), not "Menu".
- **Daily picks removed:**
  - App: the screen, the Explore button, the route, the repository calls and the demo alert are gone.
  - Server: the `/discovery/picks` endpoints, the hourly job (its schedule is also removed from Redis on start), the push text and the admin figures are gone.
  - Data: the `daily_picks` table is no longer written or read; its rows are still cleared by the nightly maintenance.
  - Older "picks" alerts now open Explore.
- **Boost:** lasts one hour (`boost.durationMinutes` 60; migration `20261211190000_boost_one_hour` changes the default unless an admin had already set another value). The boost sheet says "one hour".
- **Explore:** the white heart on the like button is larger (38 px in the 62 px circle); the circle itself is unchanged.

## v0.69 — Nearby, message requests, anonymous chats, Stories tab
- **Bar:** Chat · Stories · Map · My profile, with **Explore** on the round button (radar icon). The heart button is gone; the lists of people who liked or viewed you open from the counts on My profile. Matches live in Messages; the activity list was dropped.
- **Explore** has a *Profiles | Nearby* switch.
- **Nearby:** opt-in presence for 15 minutes while the page is open (visible / anonymous / hidden). People within 500 m, shown in three distance bands (never coordinates); a pulsing radar; four ways to connect: *My code* (QR, renewed every 5 min), *Scan*, *Tap phones*, *Map*. "Tap phones" is a coordinated bump (accelerometer + server pairing within ±4 s and 150 m) because phone-to-phone NFC is not available on iPhone.
- **Message requests** (formerly "compliments"): sent to someone you have not matched with (a like, Nearby, a code or a bump). They wait on the *Requests* page beside the archive in Messages; replying moves the chat into Messages, declining is silent. A request from Nearby says "someone in the same place wants to talk to you".
- **Anonymous:** an anonymous sender has no name or photo for the receiver until they reveal themselves in the chat (irreversible). Requests: no links, handles or phone numbers; 10 non-like requests a day.
- **Stories tab:** my story plus stories from matches and people Explore could show me (24 h).
