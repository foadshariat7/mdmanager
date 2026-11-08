# Release checklist

## Every release

- [ ] `swift test` passes in `Packages/MarkVaultCore`; the app builds with zero warnings
- [ ] Manual test plan run (docs/TEST_PLAN.md)
- [ ] `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` bumped
- [ ] New UI strings translated (fa, ar, he) in `MyApp/Localizable.xcstrings`; no untranslated entries
- [ ] `scripts/release.sh --check`: signature valid, hardened runtime on, sandbox on, icon present

## Direct distribution (Developer ID + notarization)

- [ ] Real bundle identifier set (currently a placeholder) and Apple Developer team chosen
- [ ] "Developer ID Application" certificate installed
- [ ] `xcrun notarytool store-credentials markvault --apple-id … --team-id …` done once
- [ ] `TEAM_ID=… BUNDLE_ID=… scripts/release.sh` — archives, exports, notarizes, staples, zips
- [ ] `spctl --assess --type execute` accepts the stapled app on a clean Mac
- [ ] Optional: Sparkle or another updater (not included)

## Mac App Store

- [ ] App Store Connect record; bundle ID matches
- [ ] Entitlements reviewed: App Sandbox, user-selected files read/write, printing, outgoing network (used only
      for the opt-in "Show images from the web" setting; explain this in review notes)
- [ ] Privacy nutrition label: **Data Not Collected**
- [ ] Run SwiftLint (`brew install swiftlint`, then `swiftlint` at the repo root); not available on the build Mac
- [ ] Privacy manifest (`PrivacyInfo.xcprivacy`) declaring UserDefaults use (reason CA92.1) and file timestamp
      APIs (reason C617.1) — add before submission
- [ ] Screenshots per README checklist (light, dark, RTL, mirrored UI)
- [ ] Localized App Store description and keywords for English, Persian, Arabic, Hebrew
- [ ] Export compliance: uses only Apple's encryption (CryptoKit hashing) — exempt
- [ ] Review notes: how to try it (built-in Getting Started vault), quick capture shortcut, no account needed

## Licences

- [ ] Third-party licences bundled and listed in About/Acknowledgements (see ARCHITECTURE.md)
