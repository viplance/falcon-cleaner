# App icon review — 2026-11-03

## Falcon Cleaner

The previous icon included a macOS-like wallpaper and a Dock containing Apple
application icons. Replaced all ten PNG renditions in
`FalconCleaner/Assets.xcassets/AppIcon.appiconset`; the 1024px master is
`icon_512x512@2x.png`. Asset names and the catalog manifest are unchanged.
The new artwork contains only a falcon/brush emblem on navy. The display name
and bundle identifier `enotix.FalconCleaner` are unchanged.

Created using the built-in imagegen tool. Generation prompt:

> Use case: logo-brand. Create a production app icon for Falcon Cleaner, a disk cleanup app. Square 1024x1024 opaque canvas. A distinctive bold blue and cyan falcon head in profile, its sweeping neck subtly ending in a small cleaning brush, on a uniform deep navy background. Refined simplified sculptural illustration, clear silhouette readable at small sizes, restrained shading, generous 15% safe margins. Only this single original falcon/brush emblem. No text, no letters, no screen, no computer, no desktop, no dock, no tiny app icons, no Apple logos, no Apple product imagery, no macOS wallpaper, no multicolored waves, no rounded white tile, no frames. Full bleed navy background.

All catalog sizes were exported from the generated image using `sips`.
Verified all ten PNG dimensions against the catalog; the 1024px image has no
alpha channel. Release compilation with `APPSTORE` and signing disabled passed
using Xcode. `git diff --check` passed. This was a verification build, not a
signed distribution archive.

## Related local projects

- `../twivvy/ios/hamsterlab`: inspected the 1024px app icon (illustrated hamster
  in a glass tube) and `AppStore/metadata.json` (English and Russian). No desktop,
  Dock, or recognizable Apple app icons found. No corresponding change needed.
- `../time-machine/packages/ios`: inspected the 1024px app icon, its SVG source,
  `APP_STORE_METADATA.md`, and app display-name references. The product is
  **Forecast Machine**, not **Time Machine**. The icon is a green forecast line
  with a faint dial, without an Apple logo or the circular return arrow of
  Apple's Time Machine icon. No clear equivalent of the reported issue found.
  Keep Forecast Machine as the public name; the repository directory name is
  not App Store metadata.

This is a review of local assets and copy, not the live App Store Connect
listings or uploaded screenshots. The sibling projects were not modified.

## Resubmission

1. Version updated to **1.2.5 (9)** in both Xcode configurations and
   `package.json` for the corrected icon release.
2. Build with `npm run build:appstore`, upload, and select the new build in
   App Store Connect. Verify that its processed icon shows the new artwork.
3. Check every live localization, screenshot, and promotional asset. Replace
   any old icon artwork or decorative desktop/Dock imagery still used there.
4. Use the 5.2.5 paragraph in `APP_REVIEW_NOTES.md` for the review response
   after selecting the corrected build.

Upload status for 1.2.5 (9) is recorded below. Live listing text and screenshots
are not changed by uploading a binary. App Review makes the final acceptance decision.

## Release upload — 2026-11-03

- Signed archive and App Store package export succeeded.
- Inspected archive Info.plist: version `1.2.5`, build `9`, bundle identifier
  `enotix.FalconCleaner`.
- Uploaded through the saved Xcode account with automatic build renumbering
  disabled. Xcode reported `Upload succeeded.` and `EXPORT SUCCEEDED`.
- Apple ContentDelivery reported `UPLOAD SUCCEEDED with no errors` and
  `Upload State: PROCESSING` at 13:53 Istanbul time.
- Package: `dist/FalconCleaner.pkg`. Select the build for review after Apple's
  processing completes; uploading does not submit the app for review.

References:
- https://developer.apple.com/app-store/review/guidelines/#intellectual-property
- https://www.apple.com/legal/intellectual-property/guidelinesfor3rdparties.html
