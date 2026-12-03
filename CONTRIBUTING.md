# Contributing to TripLibre

Thanks for helping. The full guide is on the docs site: **<https://triplibre.hhtdiary.org/docs/contributing.html>**
(source: [`docs/docs/contributing.html`](docs/docs/contributing.html)). The short version:

1. **Set up**: `brew install xcodegen swiftlint swiftformat`, then `make test` (core tests, no simulator) and
   `make sim` (the app with demo data). Docs and linters need Node: `npm ci`.
2. **Follow the ground rules**: never modify raw observations, never overwrite user corrections, keep inference
   deterministic, no new network calls or third-party dependencies in `HHTCore` without discussion.
3. **Run what CI runs** before opening a pull request against `main`: `make ci`.
4. **Report inference problems without your location history.** Never attach an export, `travel.sqlite`, GPX file or
   map screenshot to a public issue. Describe what happened and what TripLibre recorded (durations, distances, speeds,
   silences), so it can be rebuilt as a synthetic test fixture. See
   [proposing an inference test case](https://triplibre.hhtdiary.org/docs/contributing.html#proposing-an-inference-test-case).
5. **Translations** live in `App/Localizable.xcstrings` (keys are the English text) and `App/InfoPlist.xcstrings`
   (permission prompts). Text in a SwiftUI literal (`Text("…")`, `Button("…")`) is looked up automatically; text
   built as a `String` goes through `L("…")`. A new string needs all 10 translations, with the same `%@` / `%lld`
   specifiers, and plural forms for counts: `python3 scripts/check_localizations.py` (part of `make lint`) checks.
   Exports, CSV headers and stored codes stay English.
6. **Docs** are plain HTML in `docs/` (no Markdown build); label anything not built yet as
   Planned or Exploratory, and check field names against the code.

Use the [issue templates](https://github.com/hhtdiary/TripLibre/issues/new/choose) for bugs and feature requests, and
[SECURITY.md](SECURITY.md) for security problems. Everyone is expected to follow the
[Code of Conduct](CODE_OF_CONDUCT.md). Contributions are accepted under the [Apache License 2.0](LICENSE).

## Real-device testing

Every change to the app's behaviour must be tested on a physical iOS device before you open a pull request. Simulator
runs, automated tests and AI-assisted code review are not enough on their own: background location, motion and battery
behave differently on a real phone. Documentation-only changes are exempt.

In the pull request (the [template](.github/PULL_REQUEST_TEMPLATE.md) asks for this), include:

- Device model and iOS version.
- Features and scenarios tested.
- How long you tested, where it matters.
- Known limitations or unresolved issues.

Changes to background location tracking, trip detection, data storage, permissions or battery use should be validated
under the real-world conditions they affect (for example, a day of normal travel rather than a short walk).

AI-assisted development is welcome, but you are responsible for understanding, reviewing and validating the code you
submit. TripLibre is used by the public and every App Store release goes through Apple's review, so untested changes
cannot be merged.
