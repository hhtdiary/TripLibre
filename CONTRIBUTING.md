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

## Additional Requirement
### Real-Device Testing Requirement

All contributions that modify the app's functionality must be tested on a physical iOS device before submitting a pull request. Simulator testing, automated tests, and AI-assisted code reviews alone are not sufficient.

Contributors should include the following information in their pull requests:

- Device model and iOS version.
- Features and scenarios tested.
- Testing duration, where applicable.
- Known limitations or unresolved issues.

Validate changes involving background location tracking, trip detection, data storage, permissions, or battery consumption under relevant real-world conditions.

AI-assisted development is welcome. However, contributors are responsible for understanding, reviewing, and validating the code they submit.

Documentation-only changes are exempt from this requirement.

Our App is used by the public, and Apple releases take time for review. So, we cannot allowed changed without real testing.
