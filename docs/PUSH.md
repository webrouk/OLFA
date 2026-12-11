# Push alerts (v0.60)

Alerts reach a phone within seconds even when Meetedia is closed: new messages
(text, photo, voice, document), matches, likes, compliments and account notices.

## How it works

1. After sign-in the app asks the OS for permission once and registers the
   device's FCM token: `PUT /v1/auth/push-token` (stored on the session, so a
   signed-out or revoked device stops receiving alerts; signing out also deletes
   the token on the phone).
2. The server stores the in-app notification and sends one **high-priority**
   alert to each signed-in device (`android.priority = high`, `apns-priority = 10`,
   `apns-push-type = alert`), grouped per chat (`tag` / `apns-collapse-id` /
   `thread-id`). A burst of messages in one chat makes one alert
   (`notifications.messageGapSeconds`, default 60 s) — the chat shows every message live.
3. The push is sent **after** the message is delivered live on the chat socket and
   never delays the sender (fire-and-forget).
4. Text of the alert: generic ("New message") by default. With *Show message
   previews* on (Settings › Notifications) it is the sender's name and the first
   120 characters — **never** for a chat with disappearing messages on.
5. While the app is open, an alert for the chat on screen is not shown; others
   appear as local notifications. Tapping an alert opens the chat.

## Setup (once, per store build)

The repository has no Firebase project files. Before a store build:

- Create the Firebase project; add the Android app (`com.meetedia.app`) and the
  iOS app; download `google-services.json` → `android/app/` and
  `GoogleService-Info.plist` → `ios/Runner/`.
- iOS: upload the APNs auth key (.p8) to Firebase; enable *Push Notifications*
  and *Background Modes › Remote notifications* in Xcode.
- Android: copy `assets/sounds/{message,match,notification}.wav` to
  `android/app/src/main/res/raw/olfa_message.wav`, `olfa_match.wav`,
  `olfa_notification.wav`; add a monochrome `ic_notification` drawable.
  Channels (`olfa_messages`, `olfa_matches`, `olfa_general`) are created by the app.
- Server: `FCM_CREDENTIALS_JSON` = the service-account JSON (secret manager).

Without these files the app still runs; alerts simply stay off.
