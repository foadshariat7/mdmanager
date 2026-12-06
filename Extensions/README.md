# Quick Look and Share extensions

Xcode 27's new project format has no documented command-line way to add extension targets, so these two
extensions are kept here as ready code. Adding each takes about a minute in Xcode.

## Quick Look (preview .md files in Finder)

1. File ▸ New ▸ Target… ▸ macOS ▸ **Quick Look Preview Extension**. Name it `MarkVaultQuickLook`, embed in **mdmanager**.
2. Replace the generated `PreviewViewController.swift` with `QuickLook/PreviewViewController.swift`; delete the generated storyboard/xib.
3. In the extension target: **General ▸ Frameworks and Libraries** ▸ add `MarkVaultCore`.
4. In the extension's Info.plist, set `NSExtension ▸ NSExtensionAttributes ▸ QLSupportedContentTypes` to
   `net.daringfireball.markdown`, and remove `NSExtensionMainStoryboard` (add `NSExtensionPrincipalClass` =
   `$(PRODUCT_MODULE_NAME).PreviewViewController`).
5. Build and run MarkVault once, then select a .md file in Finder and press Space.

## Share (Share ▸ MarkVault from other apps)

1. **Signing & Capabilities ▸ + App Groups** on both the mdmanager app target and the new extension; use the same group, e.g. `TEAMID.markvault`.
2. Add `MarkVaultAppGroup` (String, the group id) to both Info.plists.
3. File ▸ New ▸ Target… ▸ macOS ▸ **Share Extension**, name it `MarkVaultShare`, embed in mdmanager.
4. Replace the generated view controller with `Share/ShareViewController.swift`, delete its xib, and set
   `NSExtensionPrincipalClass` to `$(PRODUCT_MODULE_NAME).ShareViewController`.
5. Nothing to add to the app: it already imports the queue whenever it becomes active
   (`LibraryStore.importShareQueue()` in `MacIntegration.swift`).

Shared items are added to the Inbox (Settings ▸ Quick capture decides note vs. folder).
