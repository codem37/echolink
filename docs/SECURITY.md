# EchoLink Security & Privacy Architecture

## 1. Consent & Non-Covert Operation
- **Explicit start/stop**: Microphone capture (`getUserMedia`) runs only when Person A explicitly taps **Start Sharing**.
- **No remote mic activation**: Firestore rules and client logic prevent Person B from creating sessions, publishing offers, or triggering Person A's microphone.
- **Persistent indicators**: In-app emerald-green active state + Android ongoing foreground-service notification with an immediate **Stop Sharing** action.

## 2. Two-Person Authorization
- Every user authenticates with an individual Firebase Auth account.
- `pairInvites/{inviteCode}` enforces 15-minute expiry, non-self-acceptance, and atomic one-time `used = true` transition.
- `pairs/{pairId}` enforces `memberUids.size() == 2` and `transmitterUid != listenerUid`.
- `sessions/{sessionId}` and ICE subcollections verify `activePairExists(pairId)` on every read and write.
- Unpairing sets `status = 'revoked'`, immediately blocking further signaling reads/writes.

## 3. Media Encryption & Zero Storage
- Live audio is transported via WebRTC **DTLS-SRTP** (encrypted in transit).
- EchoLink does not record audio to local storage, Firestore, or Cloud Storage.
- No private TURN credentials or API keys are committed to source control; TURN settings are injected via `--dart-define`.
