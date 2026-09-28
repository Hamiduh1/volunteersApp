#!/usr/bin/env bash
# Audits local Social Inbox push setup (calls + messages) without printing secrets.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FN_DIR="$ROOT/my-firebase-project/my-firebase-functions"
IOS_DIR="$ROOT/VolunteersAppiOS"
PROJECT_ID="volunteersapp-968b2"
EXPECTED_BUNDLE="com.softsolutionstechnologies.volunteersapp.ios"

pass() { printf "  ✓ %s\n" "$1"; }
warn() { printf "  ⚠ %s\n" "$1"; }
fail() { printf "  ✗ %s\n" "$1"; }

check_env_var() {
  local file="$1" key="$2"
  if [[ ! -f "$file" ]]; then
    warn "$key: file missing ($file)"
    return 1
  fi
  if grep -q "^${key}=" "$file" 2>/dev/null; then
    local value
    value="$(grep "^${key}=" "$file" | head -1 | cut -d= -f2- | tr -d '"' | tr -d "'")"
    if [[ -n "$value" && "$value" != *"BEGIN PRIVATE KEY"* ]]; then
      pass "$key set in $(basename "$file")"
    elif [[ "$key" == "APNS_P8" && "$value" == *"BEGIN PRIVATE KEY"* ]]; then
      pass "$key present in $(basename "$file") (PEM)"
    else
      warn "$key empty in $(basename "$file")"
      return 1
    fi
  else
    warn "$key not found in $(basename "$file")"
    return 1
  fi
}

echo "=== Social Inbox push audit ==="
echo "Project: $PROJECT_ID"
echo

echo "iOS app"
if [[ -f "$IOS_DIR/Ringtone.caf" && -f "$IOS_DIR/MessageBeep.caf" ]]; then
  pass "Bundled sounds: Ringtone.caf + MessageBeep.caf"
else
  fail "Missing Ringtone.caf or MessageBeep.caf in $IOS_DIR"
fi

if [[ -f "$IOS_DIR/Config/BackgroundModes.plist" ]]; then
  pass "BackgroundModes.plist present"
else
  fail "Missing Config/BackgroundModes.plist"
fi

if grep -q "INFOPLIST_MERGE_FILE = VolunteersAppiOS/Config/BackgroundModes.plist" "$ROOT/VolunteersAppiOS.xcodeproj/project.pbxproj"; then
  pass "Xcode merges BackgroundModes.plist"
else
  warn "INFOPLIST_MERGE_FILE not set in project.pbxproj"
fi

if [[ -f "$IOS_DIR/VolunteersAppiOS.entitlements" ]]; then
  aps="$(grep -A1 'aps-environment' "$IOS_DIR/VolunteersAppiOS.entitlements" | tail -1 | sed 's/.*<string>//;s/<\/string>.*//')"
  pass "aps-environment: ${aps:-unknown}"
fi

if [[ -f "$IOS_DIR/GoogleService-Info.plist" ]]; then
  bundle="$(grep -A1 '<key>BUNDLE_ID</key>' "$IOS_DIR/GoogleService-Info.plist" | tail -1 | sed 's/.*<string>//;s/<\/string>.*//')"
  if [[ "$bundle" == "$EXPECTED_BUNDLE" ]]; then
    pass "Bundle ID matches Firebase: $bundle"
  else
    warn "Bundle ID mismatch: $bundle (expected $EXPECTED_BUNDLE)"
  fi
fi
echo

echo "Cloud Functions env (local deploy files)"
for env_file in "$FN_DIR/.env" "$FN_DIR/.env.$PROJECT_ID"; do
  if [[ -f "$env_file" ]]; then
    echo "  $(basename "$env_file"):"
    check_env_var "$env_file" IOS_APP_BUNDLE_ID || true
    check_env_var "$env_file" APNS_TEAM_ID || true
    check_env_var "$env_file" APNS_KEY_ID || true
    check_env_var "$env_file" APNS_USE_SANDBOX || true
    check_env_var "$env_file" APNS_P8 || true
  else
    warn "Missing $env_file"
  fi
done
echo

echo "Firebase CLI"
if command -v firebase >/dev/null 2>&1; then
  pass "firebase CLI installed"
  if firebase projects:list >/dev/null 2>&1; then
    pass "firebase login active"
    if firebase functions:secrets:describe APNS_P8 --project "$PROJECT_ID" >/dev/null 2>&1; then
      pass "Secret APNS_P8 exists in project"
    else
      warn "Secret APNS_P8 not found — run: firebase functions:secrets:set APNS_P8"
    fi
  else
    warn "firebase not logged in — run: firebase login --reauth"
  fi
else
  warn "firebase CLI not installed"
fi
echo

echo "Deploy reminder"
echo "  cd $ROOT"
echo "  firebase deploy --only functions:onCallSessionCreated,functions:onCallSessionUpdated,functions:expireStaleRingingCallSessions,functions:getConversationCallAvailability,functions:onChatMessageCreatedNotifyRecipients,functions:getSocialInboxPushDiagnostics,functions:registerUserPushTokens,functions:getAgoraRtcToken"
echo
echo "Firebase Console (manual)"
echo "  Project Settings → Cloud Messaging → Apple app → upload the same APNs Auth Key (.p8)"
echo "  This is required for FCM message alerts even when VoIP direct push works."
echo
echo "Device test"
echo "  1. Physical iPhone, Xcode dev build, notifications allowed"
echo "  2. Sign in → Profile → Notifications → Check push setup"
echo "  3. Force-quit app (swipe away)"
echo "  4. From another account: send chat message + place voice call"
echo "  5. Expect: message beep notification; call shows CallKit lock-screen ring"
