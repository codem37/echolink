# EchoLink Testing Guide

## 1. Automated Checks (Windows PowerShell)
```powershell
cd C:\Users\manoh\.gemini\antigravity\scratch\echolink
flutter analyze
flutter test
flutter build apk --debug
```

## 2. Two-Device Physical Test Plan (Android + iPhone)
1. **Account & Pairing Security**
   - Register Account A on Android, Account B on iPhone.
   - Account A generates a one-time invite code (Person A role).
   - Account B enters the code, reviews Account A's identity, and confirms pairing.
   - Verify a third Account C cannot reuse the same code or read `pairs/{pairId}` or `sessions/{sessionId}`.
2. **Foreground Live Audio**
   - Person A grants microphone permission and taps **Start Sharing**.
   - Verify Person A sees the active emerald-green microphone indicator and waveform.
   - Person B sees Person A is sharing and taps **Listen Live**.
   - Verify real-time audio from Android reaches iPhone with low latency.
   - Test **Mute Local Playback** on iPhone and **Stop Sharing Immediately** on Android.
3. **Background Audio & Interruptions**
   - On Android, press Home while Person A is sharing; verify the ongoing notification `"EchoLink Microphone Active"` remains visible and its **Stop Sharing** action stops transmission.
   - On iPhone, lock the screen while listening (and while transmitting) and test an incoming phone call or Siri activation to verify clean interruption recovery.
4. **Unpairing**
   - Tap **Unpair & Revoke Access** on either phone and verify the active stream terminates immediately.
