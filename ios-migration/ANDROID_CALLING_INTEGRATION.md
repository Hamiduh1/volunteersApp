# Android Calling Integration

The Android call implementation now lives in `app/src/main/java/com/example/volunteersApp/calls` and `push`. It shares the production Firebase contract with iOS:

- iOS writes `call_sessions/{callId}` and the matching `chats/{chatId}/call_logs/{callId}` row.
- `onCallSessionCreated` sends a high-priority **data-only** FCM message to Android.
- Android validates `receiverId`, shows an incoming-call notification/full-screen activity, and uses the allowed Firestore state patch to accept or decline.
- Both platforms request a scoped Agora token from `getAgoraRtcToken`; Android's UID hash exactly matches iOS.

## Required Android manifest entries

Add these to the actual Android application's `AndroidManifest.xml`. The source-only Android slice in this repository does not contain that manifest.

```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.RECORD_AUDIO" />
<uses-permission android:name="android.permission.CAMERA" />
<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
<uses-permission android:name="android.permission.USE_FULL_SCREEN_INTENT" />

<application
    android:name=".VolunteersApplication"
    ...>
    <service
        android:name=".push.IncomingCallFirebaseMessagingService"
        android:exported="false">
        <intent-filter>
            <action android:name="com.google.firebase.MESSAGING_EVENT" />
        </intent-filter>
    </service>

    <receiver
        android:name=".push.IncomingCallActionReceiver"
        android:exported="false" />

    <activity
        android:name=".calls.IncomingCallActivity"
        android:exported="false"
        android:showWhenLocked="true"
        android:turnScreenOn="true" />

    <activity
        android:name=".calls.AgoraCallActivity"
        android:exported="false" />
</application>
```

Request `POST_NOTIFICATIONS`, microphone, and camera permissions from the normal signed-in app flow before testing a locked-device call. Android 14+ may require user approval for full-screen intents in device settings.

## Required dependencies and App Check

Use the Firebase BoM already selected by the Android app, then include Messaging, Functions, Firestore, Auth, coroutines Play Services support, Play Integrity App Check, and the Agora **4.x** RTC SDK. The call activity imports `io.agora.rtc2.*`, so use the same Agora 4.x release across the Android project.

```kotlin
implementation("com.google.firebase:firebase-messaging-ktx")
implementation("com.google.firebase:firebase-functions-ktx")
implementation("com.google.firebase:firebase-firestore-ktx")
implementation("com.google.firebase:firebase-auth-ktx")
implementation("com.google.firebase:firebase-appcheck-playintegrity")
debugImplementation("com.google.firebase:firebase-appcheck-debug")
implementation("org.jetbrains.kotlinx:kotlinx-coroutines-play-services:<existing-version>")
implementation("io.agora.rtc:full-sdk:<approved-4.x-version>")
```

`VolunteersApplication.kt` initializes Play Integrity before any Firebase callable. `getConversationCallAvailability` and `getAgoraRtcToken` enforce App Check, so calls intentionally fail without it. Debug builds use the Firebase Debug App Check provider rather than disabling enforcement; register its generated debug token in Firebase before testing.

## Verification matrix

1. Sign in as User A on iPhone and User B on Android, then verify Android's `registerUserPushTokens` callable returns success.
2. Start an audio call from iOS. Android should ring from the lock screen, and Answer should change `call_sessions/{id}.status` to `accepted`.
3. Confirm both clients receive Agora tokens and can hear audio. Repeat for video after granting Camera permission.
4. End from either device. The remote call screen and Android notification should close through the shared terminal state / `call_cancelled` push.
5. Repeat with Android backgrounded and after Android sign-out. The latter must not ring.
