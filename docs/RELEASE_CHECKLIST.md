# Release checklist

## Every release

- [ ] `swift test` passes in `Packages/MarkVaultCore`; the app builds with zero warnings
- [ ] Manual test plan run (docs/TEST_PLAN.md)
- [ ] `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` bumped
- [ ] New UI strings translated (fa, ar, he) in `mdmanager/Localizable.xcstrings`; no untranslated entries
- [ ] `scripts/release.sh --check`: signature valid, hardened runtime on, sandbox on, icon present

## Direct distribution (Developer ID + notarization)

- [x] Bundle identifier `com.foadshariat.MarkVault`, team `KD57X3R48N`
- [ ] "Developer ID Application" certificate installed
- [ ] `xcrun notarytool store-credentials markvault --apple-id … --team-id …` done once
- [ ] `TEAM_ID=… BUNDLE_ID=… scripts/release.sh` — archives, exports, notarizes, staples, zips
- [ ] `spctl --assess --type execute` accepts the stapled app on a clean Mac
- [ ] Optional: Sparkle or another updater (not included)

## Mac App Store

- [ ] App Store Connect record for `com.foadshariat.MarkVault` (register the App ID first)
- [x] App category: Productivity (`LSApplicationCategoryType`)
- [ ] Entitlements reviewed: App Sandbox, user-selected files read/write, printing, outgoing network (used only
      for the opt-in "Show images from the web" setting; explain this in review notes)
- [ ] Privacy nutrition label: **Data Not Collected**
- [ ] `swiftlint` at the repo root reports 0 violations (rules and their reasons are in `.swiftlint.yml`)
- [x] Privacy manifest (`mdmanager/PrivacyInfo.xcprivacy`): no tracking, no data collected; UserDefaults (CA92.1),
      file timestamps (3B52.1 for user-chosen vault files, C617.1 for the app container)
- [ ] Screenshots per README checklist (light, dark, RTL, mirrored UI)
- [ ] Localized App Store description and keywords for English, Persian, Arabic, Hebrew
- [x] Export compliance: uses only Apple's encryption (CryptoKit hashing) — exempt; `ITSAppUsesNonExemptEncryption` = NO
- [ ] Review notes: how to try it (built-in Getting Started vault), quick capture shortcut, no account needed

## Licences

- [ ] Third-party licences bundled and listed in About/Acknowledgements (see ARCHITECTURE.md)
