# EchoLink

Private, consent-based, two-person real-time audio streaming app built with Flutter, WebRTC, Firebase Authentication, and Cloud Firestore.

## Implemented Features
- **10 Dark-Mode Screens**: Welcome, Login, Registration, Password Recovery, Pairing Invitation, Pairing Confirmation, Person A Microphone Dashboard, Person B Listening Dashboard, Connection Status, Privacy & Permissions, and Account Settings.
- **Authentication & Two-Person Pairing**: Firebase Auth email/password accounts, 8-character expiring one-time invitation codes, atomic Firestore pairing transactions, and instant unpairing.
- **Live WebRTC Audio**: `flutter_webrtc` audio-only peer connection with DTLS-SRTP encryption, Firestore offer/answer/ICE signaling, local playback mute, ICE restart recovery, and configurable STUN/TURN via `--dart-define`.
- **Android Background Audio**: `EchoLinkForegroundService` (`foregroundServiceType="microphone"`) with a persistent ongoing notification and an immediate **Stop Sharing** action button.
- **iOS Audio Session Config**: `Info.plist` microphone/Bluetooth usage descriptions, `UIBackgroundModes: audio`, and `AppDelegate.swift` `AVAudioSession` configuration with interruption and Bluetooth route-change observers.
- **Security Rules**: Strict two-member Firestore rules in `firestore.rules`.
- **Local Preview Fallback**: Runs safely in Local Preview Mode when Firebase is not yet configured so UI & navigation can be tested immediately on Windows/Android.

## Windows Development Limitations & Pending Physical-Device Steps
- **iOS Build Requires macOS + Xcode**: This Windows environment cannot compile, sign, or install iOS builds. See [docs/SETUP_GUIDE.md](docs/SETUP_GUIDE.md) for Mac/Xcode steps.
- **Firebase Configuration**: Add your `google-services.json` (Android) and `GoogleService-Info.plist` (iOS) and deploy `firestore.rules` to activate live cross-device auth, pairing, and WebRTC.
- **TURN Relay**: Free STUN servers are configured by default; restrictive mobile/corporate networks may require a TURN server (which can incur hosting/bandwidth costs).

## Required Build `--dart-define` & Cloudflare Worker Secrets

### Flutter `--dart-define`
Pass the Cloudflare Worker `/turn-credentials` endpoint when building or running so TURN relay and quota status are enabled:
```powershell
flutter run --dart-define=ECHOLINK_TURN_CREDENTIAL_URL=https://echolink-turn-worker.manohar100323.workers.dev/turn-credentials
```
Without `ECHOLINK_TURN_CREDENTIAL_URL`, the app runs in STUN-only fallback mode.

### Cloudflare Worker Secrets (`wrangler secret put`)
Configure these encrypted secrets in `cloudflare_worker/` (never commit values):
- `TURN_KEY_ID` — Cloudflare Realtime TURN key ID
- `TURN_KEY_API_TOKEN` — Cloudflare Realtime TURN API token
- `CLOUDFLARE_ACCOUNT_ID` — Cloudflare account ID (TURN analytics)
- `CLOUDFLARE_ANALYTICS_API_TOKEN` — Cloudflare API token with TURN analytics read access
- `FIREBASE_PROJECT_ID` — Firebase project ID (`echolink-7a0c8`)
- `FIREBASE_SERVICE_ACCOUNT_JSON` — Service account JSON for Android FCM `/ping` delivery

## Quick Start (Windows PowerShell)
```powershell
cd C:\Users\manoh\.gemini\antigravity\scratch\echolink
flutter pub get
flutter analyze
flutter test
flutter run
```
