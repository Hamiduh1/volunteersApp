# Android Parity - Volunteer Opportunities

This is the Android contract for the public volunteer opportunities flow now
available on iOS and the website. The backend is already the source of truth;
Android must use the same Firebase callables rather than duplicating business
rules in the client.

## Volunteer Experience

- Show separate `Events` and `Jobs` tabs from the volunteer home screen.
- Show only currently active listings returned by `getVolunteerListings`.
- The backend excludes deleted, closed, expired, and undated records. Do not
  reimplement this filter as a client-side authority.
- Display organizer/employer name, title, category, location, description,
  event time or job deadline, and the existing application state.
- A signed-out visitor can browse but must be sent to Android registration or
  sign-in before applying.
- A signed-in volunteer can apply to an event with `applyForEvent` or to a job
  with `applyForJob`.
- After success, reload the listing and render `Application sent` rather than
  another Apply button. The same application is visible in the iOS app and web
  portal because all clients use the same Firestore records.

## Callable Contract

| Callable | Authentication | Android behavior |
| --- | --- | --- |
| `getVolunteerListings` | Optional Firebase Auth, required App Check | Load active event/job tabs. Authenticated responses include the volunteer's application status. |
| `applyForEvent` | Firebase Auth and App Check | Apply only after the authenticated volunteer selects an event. Preserve its existing payment handling. |
| `applyForJob` | Firebase Auth and App Check | Apply only after the authenticated volunteer selects a job. The server writes the existing root and job-subcollection application records. |

Do not directly create event/job application documents from Android. Do not
read raw `events` or `jobs` documents for guest browsing. These callables keep
the public projection safe and enforce expired-listing protection centrally.

## Owner History

Expired events and jobs remain in organizer/employer management views for
editing, reposting, applicant review, or deletion. Android volunteer UI must
not include a past-listings tab unless a separate owner-only screen is being
built.

## Required Android Work

The `app/` folder in this workspace is only a partial source snapshot and has
no Gradle project, manifest, models, or repositories required to compile a
release. Apply this contract to the actual Android project when it is provided:

1. Add the two-tab volunteer listings screen and app navigation entry.
2. Initialize Firebase App Check before these callables, matching the existing
   Android application setup.
3. Implement loading, empty, retry, signed-out, applying, success, and error
   states.
4. Route signed-out Apply to the existing registration/sign-in flow.
5. Add the Android store URL to `public/volunteers/index.html` when available;
   replace only the `Android coming soon` placeholders, not the iOS TestFlight
   link.
