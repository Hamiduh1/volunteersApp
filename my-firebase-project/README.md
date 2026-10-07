# Firebase backend

The Firebase backend for both apps lives in the Android repo:
[github.com/Hamiduh1/volunteersApp](https://github.com/Hamiduh1/volunteersApp), branch
`otp-mobilemoney-clean`. That includes the Cloud Functions
(`my-firebase-project/my-firebase-functions`), the Firestore, Storage and Realtime Database
rules and indexes (`my-firebase-project/`) and the website (`public/`).

Nothing backend is deployed from this repo; its `firebase.json` only configures the local emulators.

Read the backend from here without a separate checkout:

```bash
git fetch android
git show android/otp-mobilemoney-clean:my-firebase-project/my-firebase-functions/src/index.ts
```

Deploy from the Android repo root, by name for functions, on a machine that has its `.env` files
in `my-firebase-project/my-firebase-functions/`.
