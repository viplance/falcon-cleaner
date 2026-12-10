Falcon Cleaner 1.2.8 (15) — review notes

This update remembers user-selected folder permissions across launches. If macOS
refuses to move an application to the Trash, the cleanup error offers Show in Finder
for the blocked application(s). The user can complete removal manually in Finder,
where macOS may request administrator approval. The app does not automate Finder.
If the main application bundle cannot be removed, its related files are left untouched.
Failed applications remain selected. Use Refresh after removing an app in Finder.

Guideline 5.2.5 — icon revision:

The app icon has been replaced at every resolution with a standalone falcon and
cleaning-brush illustration on a plain navy background. The previous desktop
wallpaper, Dock, and Apple application icons have been removed. The application
name and bundle identifier remain unchanged.

This build addresses the cleanup failure reported for submission
2da39642-6a36-4ef6-86d4-fce6b2ac5d59 (Guideline 2.1(a)).

To test application removal:

1. Install a disposable, user-owned application in /Applications and quit it.
2. Open Falcon Cleaner, select that application and click Clean Up, then Move to Trash.
3. In the macOS access dialog, select the Applications folder and click Allow Access.
4. Verify that the application's bundle has moved to the Trash. It can be restored from there.

To include related app data, click Include App Data… before cleaning, select your user
Library folder in the access dialog, and wait for the rescan. Without that optional
permission, cleanup includes application bundles only. Folder access is saved using security-scoped bookmarks and restored after quitting
and reopening Falcon Cleaner.

The App Store build uses the App Sandbox and native FileManager Trash operations.
It does not use Finder automation or request administrator privileges for cleanup.
Running applications must be quit first. Files that require elevated privileges cannot
be removed; the app shows an error that remains until dismissed. Canceling access leaves
the current application's files unchanged. Any earlier items in a batch that were
already moved remain in the Trash.

Processes lists foreground and background processes using public BSD and Mach APIs,
with CPU usage and resident memory where macOS permits access, search, sorting, and
automatic refresh. CPU needs two samples; restricted readings display an em dash.
Open Activity Monitor launches the macOS utility for process termination.
The Brew section lists installed formulae and casks after Allow Homebrew Access…
grants access to the installation folder. Package removal uses brew uninstall in Terminal.
Startup management is not offered in this sandboxed build.
