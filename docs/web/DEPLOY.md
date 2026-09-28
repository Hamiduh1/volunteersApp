# Deployment Handoff

This folder is ready to publish as a static website section for `softsolutionstech.com`.

## Recommended Public URLs

Use these as the final direct links:

- `https://softsolutionstech.com/terms/`
- `https://softsolutionstech.com/privacy/`
- `https://softsolutionstech.com/aml-cft-guide/`
- `https://softsolutionstech.com/how-to-use/`
- `https://softsolutionstech.com/contact/`

Optional landing page:

- `https://softsolutionstech.com/compliance/`

## Option A: Existing Website

If `softsolutionstech.com` already has a homepage, do not replace it with `docs/web/index.html`.

Instead publish only these folders and files into the web root:

- `terms/`
- `privacy/`
- `aml-cft-guide/`
- `how-to-use/`
- `contact/`
- `compliance/`
- `styles.css`
- `404.html`

### Directory Behavior Needed

The web server should serve `index.html` inside each folder. That gives:

- `/terms/` -> `terms/index.html`
- `/privacy/` -> `privacy/index.html`
- `/aml-cft-guide/` -> `aml-cft-guide/index.html`
- `/how-to-use/` -> `how-to-use/index.html`
- `/contact/` -> `contact/index.html`
- `/compliance/` -> `compliance/index.html`

### Optional Redirects

These aliases are helpful for cleaner compatibility:

- `/privacy.html` -> `/privacy/`
- `/terms.html` -> `/terms/`
- `/aml-cft.html` -> `/aml-cft-guide/`
- `/how-to-use.html` -> `/how-to-use/`
- `/contact.html` -> `/contact/`
- `/support` -> `/contact/`

### Nginx Example

```nginx
location = /privacy.html { return 301 /privacy/; }
location = /terms.html { return 301 /terms/; }
location = /aml-cft.html { return 301 /aml-cft-guide/; }
location = /how-to-use.html { return 301 /how-to-use/; }
location = /contact.html { return 301 /contact/; }
location = /support { return 301 /contact/; }
```

### Apache Example

```apache
Redirect 301 /privacy.html /privacy/
Redirect 301 /terms.html /terms/
Redirect 301 /aml-cft.html /aml-cft-guide/
Redirect 301 /how-to-use.html /how-to-use/
Redirect 301 /contact.html /contact/
Redirect 301 /support /contact/
```

## Option B: Firebase Hosting

There is a sample config in:

- `docs/web/firebase.hosting.sample.json`

This is intentionally separate from the repo root `firebase.json` so it does not interfere with the app's existing hosting setup.

### If Using This Folder As A Standalone Site

From the repo root:

```bash
firebase deploy --config docs/web/firebase.hosting.sample.json --only hosting
```

If you want to attach these pages to a separate Firebase Hosting site in the same project, use Firebase Hosting multisite targeting and point that target at `docs/web`.

Official Firebase docs used for this packaging:

- Firebase Hosting overview: https://firebase.google.com/docs/hosting
- Hosting configuration: https://firebase.google.com/docs/hosting/full-config
- Multiple Hosting sites: https://firebase.google.com/docs/hosting/multisites

## Notes

- `docs/web/index.html` is optional and best used only if this content becomes the main site homepage.
- `docs/web/compliance/index.html` is the safer landing page for an existing site that already has a homepage.
- The direct compliance/support content is already cross-linked, so users can move between pages without extra navigation work.
