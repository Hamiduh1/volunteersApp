#!/usr/bin/env bash
# Creates the GCS bucket + HMAC key for Agora Cloud Recording (volunteersapp-968b2).
# Requires: gcloud CLI authenticated to project volunteersapp-968b2.
set -euo pipefail

PROJECT_ID="${FIREBASE_PROJECT_ID:-volunteersapp-968b2}"
BUCKET="${AGORA_RECORDING_STORAGE_BUCKET:-${PROJECT_ID}-live-archives}"
LOCATION="${GCS_BUCKET_LOCATION:-US}"
PREFIX="${AGORA_RECORDING_STORAGE_FILE_NAME_PREFIX:-live_archives}"
ENV_FILE="$(cd "$(dirname "$0")/.." && pwd)/my-firebase-project/my-firebase-functions/.env.${PROJECT_ID}"

echo "== Agora live replay storage setup =="
echo "Project:  ${PROJECT_ID}"
echo "Bucket:   ${BUCKET}"
echo "Location: ${LOCATION}"
echo "Prefix:   ${PREFIX}"
echo

if ! command -v gcloud >/dev/null 2>&1; then
  echo "gcloud not found. Install Google Cloud SDK, then run:"
  echo "  gcloud auth login"
  echo "  gcloud config set project ${PROJECT_ID}"
  exit 1
fi

gcloud config set project "${PROJECT_ID}" >/dev/null

if ! gcloud storage buckets describe "gs://${BUCKET}" >/dev/null 2>&1; then
  echo "Creating bucket gs://${BUCKET} ..."
  gcloud storage buckets create "gs://${BUCKET}" \
    --location="${LOCATION}" \
    --uniform-bucket-level-access
else
  echo "Bucket gs://${BUCKET} already exists."
fi

SERVICE_ACCOUNT="${GCS_HMAC_SERVICE_ACCOUNT:-${PROJECT_ID}@appspot.gserviceaccount.com}"

echo "Creating GCS HMAC key for Agora uploads (service account: ${SERVICE_ACCOUNT}) ..."
HMAC_JSON="$(gcloud storage hmac create "${SERVICE_ACCOUNT}" --format=json)"
ACCESS_KEY="$(echo "${HMAC_JSON}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["metadata"]["accessId"])')"
SECRET_KEY="$(echo "${HMAC_JSON}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["secret"])')"

echo "Grant the service account object admin on the bucket:"
gcloud storage buckets add-iam-policy-binding "gs://${BUCKET}" \
  --member="serviceAccount:${SERVICE_ACCOUNT}" \
  --role="roles/storage.objectAdmin" \
  --condition=None 2>/dev/null || true

echo
echo "For in-app replay redirects, objects under ${PREFIX}/ must be readable via HTTPS."
echo "Option A (simplest for testing): make the prefix publicly readable:"
echo "  gcloud storage buckets add-iam-policy-binding gs://${BUCKET} \\"
echo "    --member=allUsers --role=roles/storage.objectViewer"
echo "Option B (production): front the bucket with Cloud CDN and set AGORA_RECORDING_PLAYBACK_BASE_URL to your CDN origin."
echo

PLAYBACK_BASE="https://storage.googleapis.com/${BUCKET}"

cat <<EOF

Paste these into:
  my-firebase-project/my-firebase-functions/.env
  my-firebase-project/my-firebase-functions/.env.${PROJECT_ID}

AGORA_RECORDING_ENABLED=true
AGORA_RECORDING_STORAGE_VENDOR=6
AGORA_RECORDING_STORAGE_REGION=0
AGORA_RECORDING_STORAGE_BUCKET=${BUCKET}
AGORA_RECORDING_STORAGE_ACCESS_KEY=${ACCESS_KEY}
AGORA_RECORDING_STORAGE_SECRET_KEY=${SECRET_KEY}
AGORA_RECORDING_STORAGE_FILE_NAME_PREFIX=${PREFIX}
AGORA_RECORDING_PLAYBACK_BASE_URL=${PLAYBACK_BASE}

Then deploy:
  cd $(cd "$(dirname "$0")/.." && pwd)
  firebase deploy --only functions:onLiveSessionCreatedStartArchive,functions:onLiveSessionEndedFinalizeArchive,functions:createLiveReplayAccessLink,functions:liveReplayAccess

Test: start a new live session, end it, then check Firestore live_sessions/{id}:
  archiveStatus should move STARTING -> RECORDING -> PROCESSING -> READY

EOF

if [[ -f "${ENV_FILE}" ]]; then
  echo "Updating ${ENV_FILE} bucket/playback values (not overwriting Agora REST credentials) ..."
  perl -i -pe "s/^AGORA_RECORDING_ENABLED=.*/AGORA_RECORDING_ENABLED=true/" "${ENV_FILE}"
  perl -i -pe "s/^AGORA_RECORDING_STORAGE_BUCKET=.*/AGORA_RECORDING_STORAGE_BUCKET=${BUCKET}/" "${ENV_FILE}"
  perl -i -pe "s/^AGORA_RECORDING_STORAGE_ACCESS_KEY=.*/AGORA_RECORDING_STORAGE_ACCESS_KEY=${ACCESS_KEY}/" "${ENV_FILE}"
  perl -i -pe "s/^AGORA_RECORDING_STORAGE_SECRET_KEY=.*/AGORA_RECORDING_STORAGE_SECRET_KEY=${SECRET_KEY}/" "${ENV_FILE}"
  perl -i -pe "s|^AGORA_RECORDING_PLAYBACK_BASE_URL=.*|AGORA_RECORDING_PLAYBACK_BASE_URL=${PLAYBACK_BASE}|" "${ENV_FILE}"
  echo "Updated ${ENV_FILE}"
fi
