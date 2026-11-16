# Firebase backend (mirror)

**Source of truth and deploy target:** Android repo
[github.com/Hamiduh1/volunteersApp](https://github.com/Hamiduh1/volunteersApp), branch
`otp-mobilemoney-clean` (`my-firebase-project/`).

This folder is a **read-only mirror** of that backend (Cloud Functions `src/`,
Firestore / Storage / Database rules, indexes) so iOS work can cross-check
callables and rules without a separate checkout. Do **not** deploy from this
Mac or this repo — the Android machine holds the live `.env`.

Synced from Android when backend Send Money / gallery / assistant changes land.
