# Agora Live Recording Setup (`volunteersapp-968b2`)

Live streaming already works. **Replay** needs Agora Cloud Recording on the server plus a real Google Cloud Storage bucket.

## Why you saw "Replay Off"

The app shows **Replay Off** when Firestore `live_sessions.archiveStatus` is `NOT_CONFIGURED`. That happens when:

1. `AGORA_RECORDING_ENABLED=false` in deployed Cloud Functions env, or
2. Storage bucket / HMAC keys are missing or point at a non-existent bucket (`agora_recording_storage_bucket` was a placeholder).

Going live does **not** save a replay by itself — Cloud Functions must start Agora's cloud recorder when the session is created.

## What the server does

| Trigger | Function |
|--------|----------|
| Session created | `onLiveSessionCreatedStartArchive` → `archiveStatus`: STARTING → RECORDING |
| Session ended | `onLiveSessionEndedFinalizeArchive` → PROCESSING → READY |
| Watch in app | `createLiveReplayAccessLink` + `liveReplayAccess` (signed redirect) |

## Quick setup (recommended)

### 1. Agora REST credentials (already in your `.env`)

In [Agora Console](https://console.agora.io/) → your project → **RESTful API**:

- `AGORA_RECORDING_CUSTOMER_ID`
- `AGORA_RECORDING_CUSTOMER_SECRET`

You already have these filled locally.

### 2. Create GCS bucket + HMAC keys

Install [Google Cloud SDK](https://cloud.google.com/sdk/docs/install), then:

```bash
gcloud auth login
gcloud config set project volunteersapp-968b2
chmod +x tools/setup-agora-live-recording.sh
./tools/setup-agora-live-recording.sh
```

This creates bucket `volunteersapp-968b2-live-archives`, prints HMAC keys, and updates `.env.volunteersapp-968b2`.

**Manual alternative** (Google Cloud Console):

1. **Cloud Storage** → Create bucket `volunteersapp-968b2-live-archives` (location: US).
2. **Cloud Storage** → **Settings** → **Interoperability** → Create HMAC key for `volunteersapp-968b2@appspot.gserviceaccount.com`.
3. Grant that service account **Storage Object Admin** on the bucket.

### 3. Env values (both files must match)

Update:

- `my-firebase-project/my-firebase-functions/.env`
- `my-firebase-project/my-firebase-functions/.env.volunteersapp-968b2`

```env
AGORA_RECORDING_ENABLED=true
AGORA_RECORDING_CUSTOMER_ID=<from Agora Console>
AGORA_RECORDING_CUSTOMER_SECRET=<from Agora Console>
AGORA_RECORDING_STORAGE_VENDOR=6
AGORA_RECORDING_STORAGE_REGION=0
AGORA_RECORDING_STORAGE_BUCKET=volunteersapp-968b2-live-archives
AGORA_RECORDING_STORAGE_ACCESS_KEY=<GCS HMAC access id>
AGORA_RECORDING_STORAGE_SECRET_KEY=<GCS HMAC secret>
AGORA_RECORDING_STORAGE_FILE_NAME_PREFIX=live_archives
AGORA_RECORDING_PLAYBACK_BASE_URL=https://storage.googleapis.com/volunteersapp-968b2-live-archives
```

`vendor=6` and `region=0` are Agora's codes for Google Cloud Storage.

### 4. Playback access

After recording, the app opens replays via a signed Cloud Function redirect to `AGORA_RECORDING_PLAYBACK_BASE_URL/<file>`. For that URL to work, recorded objects must be readable over HTTPS.

**Testing:** grant public read on the bucket (or use Cloud CDN in production):

```bash
gcloud storage buckets add-iam-policy-binding gs://volunteersapp-968b2-live-archives \
  --member=allUsers --role=roles/storage.objectViewer
```

### 5. Deploy Cloud Functions

From the repo root:

```bash
firebase deploy --only functions:onLiveSessionCreatedStartArchive,functions:onLiveSessionEndedFinalizeArchive,functions:createLiveReplayAccessLink,functions:liveReplayAccess
```

Firebase loads `.env.volunteersapp-968b2` automatically for project `volunteersapp-968b2`.

### 6. Test with a **new** live session

Old sessions that ended with `NOT_CONFIGURED` will not get a replay retroactively.

1. Go live for 1–2 minutes (publish video/audio).
2. End the session.
3. In Firestore → `live_sessions/{sessionId}` watch:
   - `archiveStatus`: STARTING → RECORDING → (after end) PROCESSING → READY
   - `archiveError` should be empty when successful
4. In the app, Live Studio should show **Replay Ready** (not Replay Off).

## Success checklist

| Phase | `archiveStatus` |
|-------|----------------|
| Just went live | STARTING, then RECORDING |
| Just ended | PROCESSING |
| 1–5 min later | READY |

## Common failures

| `archiveError` / symptom | Fix |
|--------------------------|-----|
| `AGORA_RECORDING_ENABLED=false` | Set `true` in `.env.volunteersapp-968b2` and redeploy |
| Agora API 401 | Wrong Customer ID / Secret |
| Storage upload failed | Bucket name wrong, or HMAC key not for bucket's service account |
| READY but can't play | Set `AGORA_RECORDING_PLAYBACK_BASE_URL` and make objects readable |
| Still NOT_CONFIGURED after deploy | Functions not redeployed, or env not synced to `.env.volunteersapp-968b2` |

## Notes

- Replay is **server-side only** — no extra iOS keys needed.
- `LIVE_REPLAY_ACCESS_SECRET` is already set; replay links are signed separately from raw storage URLs.
- Do not commit `.env` files (they contain secrets).
