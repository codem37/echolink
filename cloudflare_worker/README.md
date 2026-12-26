# EchoLink Cloudflare TURN Limiter & Credential Worker

Enforces an **800 GB/month** application-level TURN relay hard cap (preserving a 200 GB safety margin below Cloudflare's 1,000 GB/month free Realtime allowance) using:
- **Cloudflare TURN Analytics GraphQL API** (`callsTurnUsageAdaptiveGroups`)
- **SQLite-backed Durable Object** (`TurnQuotaCoordinator`) for atomic quota enforcement
- **5-minute Cron sync** (`*/5 * * * *`) + fail-closed staleness guard
- **Automatic credential revocation** and `relayEnabled=false` when 800 GB is reached

## Endpoints
- `GET /turn-status` (Firebase ID token required)
- `POST /turn-credentials` (Firebase ID token required)
- `POST /ping` (Firebase ID token required; sends data-only Android FCM tone)

## Encrypted Secrets Required
Set these via Wrangler (never commit them):
1. `TURN_KEY_ID` — Cloudflare Realtime TURN key ID
2. `TURN_KEY_API_TOKEN` — Cloudflare Realtime TURN key API token
3. `CLOUDFLARE_ACCOUNT_ID` — Cloudflare Account ID
4. `CLOUDFLARE_ANALYTICS_API_TOKEN` — Cloudflare API token with **Account Analytics: Read** permission
5. `FIREBASE_SERVICE_ACCOUNT_JSON` — Firebase Service Account JSON for FCM HTTP v1 (`POST /ping`)

## Deploy from Windows PowerShell
```powershell
cd C:\Users\manoh\.gemini\antigravity\scratch\echolink\cloudflare_worker
npm install
npx wrangler login
npx wrangler secret put TURN_KEY_ID
npx wrangler secret put TURN_KEY_API_TOKEN
npx wrangler secret put CLOUDFLARE_ACCOUNT_ID
npx wrangler secret put CLOUDFLARE_ANALYTICS_API_TOKEN
npx wrangler secret put FIREBASE_SERVICE_ACCOUNT_JSON
npx wrangler deploy
```

Run Worker unit tests:
```powershell
node --test test\quota.test.mjs
```
