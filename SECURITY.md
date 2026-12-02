# Security and privacy policy

TripLibre records where you go, so privacy problems are treated as security problems. This page explains which
versions get fixes, how to report a problem, and what happens after you do.

## Supported versions

Fixes go into the next release. Only the latest release (App Store or a build from `main`) is supported; older
builds don't get backported fixes.

| Version         | Supported |
| --------------- | --------- |
| Latest release  | Yes       |
| Older releases  | No        |

## What counts

Report anything that could expose or damage a user's data, for example:

- Location, visit, trip or place data leaving the device other than as described on the
  [privacy page](https://triplibre.hhtdiary.org/docs/privacy.html) (reverse geocoding, the airport-list download and
  MapKit map tiles are the only network access).
- Exports, backups or snapshots that contain more than documented, or end up somewhere readable by other apps.
- **Erase all data** or **Delete backups…** leaving data behind.
- Crashes or corrupt databases that can be triggered by an imported file (GPX, CSV, airport list).
- Anything in the website (`docs/`) that could harm visitors.

Ordinary bugs, feature requests and questions about how inference works belong in
[GitHub issues](https://github.com/hhtdiary/TripLibre/issues/new/choose).

## Reporting a vulnerability

**Please don't open a public issue.** Use GitHub's private reporting instead:

1. Go to the [Security tab](https://github.com/hhtdiary/TripLibre/security) of this repository.
2. Choose **Report a vulnerability** (or go straight to
   [the advisory form](https://github.com/hhtdiary/TripLibre/security/advisories/new)).
3. Describe the problem, the app version and iOS version, and how to reproduce it.

Only the maintainers can see the report. **Don't attach real exports, databases or screenshots of your own
location history**; describe the steps, or use the demo data (Settings › Try a demo) or a made-up GPX file.

## What to expect

- An acknowledgement within 7 days.
- An assessment (accepted or declined, with the reason) within 14 days.
- For accepted reports, a fix in the next release, coordinated with you through the private advisory. We'll credit you
  in the advisory and `CHANGELOG.md` unless you'd rather not be named.
- Please give us a reasonable chance to ship a fix before disclosing publicly.

TripLibre is a volunteer, open-source project and has no bug bounty.
