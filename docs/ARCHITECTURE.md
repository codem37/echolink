# EchoLink architecture plan

## Roles
- Person A: explicitly starts/stops microphone transmission.
- Person B: authenticated, paired listener; can connect/disconnect and mute local playback.

## Media plane
Use WebRTC audio only (`flutter_webrtc`). Do not persist audio. WebRTC media uses DTLS-SRTP encryption.

## Signaling plane
Use Firebase Authentication + Firestore for a first prototype:
- `pairInvites/{inviteId}`: creator UID, expiry, one-time-use state.
- `pairs/{pairId}`: exactly two member UIDs, status, createdAt.
- `sessions/{sessionId}`: pairId, initiator UID, state, expiry.
- `sessions/{sessionId}/offers/{doc}` and `answers/{doc}`: SDP.
- `sessions/{sessionId}/ice/{uid}/items/{doc}`: ICE candidates.

Security rules must verify authenticated membership in the pair, enforce invitation expiry/one-time use, and prevent third-party reads/writes. For production, prefer trusted server-side creation/validation with Cloud Functions or another backend.

## Connection sequence
1. A authenticates and creates a pair invitation.
2. B authenticates and accepts the invitation.
3. A taps Start sharing; show a clear active-microphone indicator.
4. A creates a WebRTC offer; signaling documents are exchanged.
5. Both peers exchange ICE candidates.
6. B accepts and plays the incoming audio track.
7. Either party can end the session; A's stop action immediately stops the local audio track and closes the peer connection.

## Platform work still required
- Android: runtime microphone permission, foreground service/ongoing notification for background capture, lifecycle handling, and current Android policy compliance.
- iOS: microphone usage description, audio background mode, AVAudioSession configuration, interruption handling, and real-device testing. iOS build/signing requires macOS + Xcode.
- Network: STUN may enable direct connections; some networks require TURN. A reliable TURN service is not guaranteed to be free.
- Privacy: no covert capture, no hidden recording, explicit consent, visible active status, immediate stop, revoke pairing, and short-lived sessions.
