# Firebase backend

The Cloud Functions source for both apps lives in the Android repo:
[github.com/Hamiduh1/volunteersApp](https://github.com/Hamiduh1/volunteersApp), under
`my-firebase-project/my-firebase-functions`. Do not deploy functions from this repo.

Read it from here without a separate checkout:

```bash
git fetch android
git show android/otp-mobilemoney-clean:my-firebase-project/my-firebase-functions/src/index.ts
```

Deploy functions from the Android repo, by name, on a machine that has its `.env` files.
