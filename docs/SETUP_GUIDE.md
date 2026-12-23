# EchoLink Setup & Build Guide (Windows + Mac/iOS)

## 1. Zero-Cost Firebase Setup (Spark Plan)
1. Create a free Firebase project at https://console.firebase.google.com/ (Spark plan).
   - **Cost note**: The Spark plan includes free quotas for Authentication and Cloud Firestore, which are not unlimited. Exceeding daily reads/writes or upgrading to Blaze can incur charges.
2. Enable **Authentication → Sign-in method → Email/Password**.
3. Create a **Cloud Firestore** database in production mode.
4. Deploy `firestore.rules` from this repository:
   ```powershell
   npm install -g firebase-tools
   firebase login
   firebase init firestore
   firebase deploy --only firestore:rules
   ```
5. Register your Android app (`com.echolink.app.echolink`) and iOS app (`com.echolink.app.echolink`) in Firebase, or run FlutterFire CLI from PowerShell:
   ```powershell
   dart pub global activate flutterfire_cli
   flutterfire configure
   ```
   - Place `google-services.json` in `android/app/google-services.json`.
   - Place `GoogleService-Info.plist` in `ios/Runner/GoogleService-Info.plist`.

## 2. Running on Android from Windows (PowerShell)
```powershell
cd C:\Users\manoh\.gemini\antigravity\scratch\echolink
flutter pub get
flutter analyze
flutter test
flutter run
```
To build an Android release APK:
```powershell
flutter build apk --release
```

## 3. Optional STUN / TURN Configuration
EchoLink defaults to free public Google STUN servers (`stun:stun.l.google.com:19302`). Direct peer-to-peer WebRTC connections cannot traverse all carrier NATs or strict corporate firewalls.

If you deploy your own `coturn` server or use a TURN provider, pass credentials via `--dart-define` (never commit them to git):
```powershell
flutter run `
  --dart-define=ECHOLINK_TURN_URL=turn:your-turn-host:3478 `
  --dart-define=ECHOLINK_TURN_USER=your_username `
  --dart-define=ECHOLINK_TURN_PASS=your_password
```
**Cost disclosure**: Running a TURN relay server requires bandwidth and a VM/provider, which can cost money beyond free-tier allowances.

## 4. Building for iPhone (Requires macOS + Xcode)
A Windows PC cannot compile, sign, or install an iOS `.ipa` binary. Once you have access to a Mac with Xcode installed:
1. Copy or clone this repository to the Mac.
2. Ensure `ios/Runner/GoogleService-Info.plist` is added to the Xcode `Runner` target.
3. Run:
   ```bash
   flutter pub get
   cd ios && pod install && cd ..
   open ios/Runner.xcworkspace
   ```
4. In Xcode, select your Apple ID under **Signing & Capabilities** (free personal-device signing works for local testing with periodic re-signing; App Store / TestFlight distribution requires a paid Apple Developer Program membership).
5. Build and run on your physical iPhone:
   ```bash
   flutter run --release
   ```
